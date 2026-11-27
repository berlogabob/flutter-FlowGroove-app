import 'dart:math';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/audio_note_edit.dart';
import 'package:flowgroove/services/audio/song_copy.dart';
import 'package:flutter_test/flutter_test.dart';

/// An ADTS stream of frames carrying [payloads] bytes each: AAC-LC, 44.1 kHz,
/// one channel, 7-byte headers.
Uint8List adts(List<int> payloads) {
  final out = BytesBuilder();
  for (final payload in payloads) {
    final length = 7 + payload;
    out
      ..add([
        0xFF,
        0xF1,
        0x50,
        0x40 | (length >> 11),
        (length >> 3) & 0xFF,
        ((length & 7) << 5) | 0x1F,
        0xFC,
      ])
      ..add(List.filled(payload, payload & 0xFF));
  }
  return out.toBytes();
}

/// [seconds] of 16-bit mono WAV at [rate], silent but for a 20 ms 1 kHz burst
/// that starts at sample [at].
Uint8List burstWav({required int rate, required int at, int seconds = 1}) {
  final frames = rate * seconds;
  final data = ByteData(44 + frames * 2);
  void tag(int offset, String text) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + frames * 2, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, frames * 2, Endian.little);
  for (var i = 0; i < rate ~/ 50 && at + i < frames; i++) {
    data.setInt16(
      44 + (at + i) * 2,
      (20000 * sin(2 * pi * 1000 * i / rate)).round(),
      Endian.little,
    );
  }
  return data.buffer.asUint8List();
}

/// Where a burst starts: the first sample above a fifth of the loudest.
int onsetOf(Int16List pcm) {
  var peak = 0;
  for (final sample in pcm) {
    peak = max(peak, sample.abs());
  }
  return pcm.indexWhere((sample) => sample.abs() * 5 > peak);
}

/// An encoder that keeps the samples as they are, so that only the places
/// are under test: a frame's payload is 1024 samples of 16-bit PCM. It
/// starts [late] samples late, as a real AAC encoder does, and its
/// resampler, used for anything not at 44.1 kHz, is [resampleLate] late.
/// In stereo it is [stereoLate] later still. Its first [failures] calls give
/// nothing, and it writes only the first [keeps] of a song.
class FakeEncoder implements SongEncoder {
  FakeEncoder({
    required this.late,
    this.resampleLate = 0,
    this.stereoLate = 0,
    this.fails = false,
    this.failures = 0,
    this.keeps = 1,
  });

  final int late;
  final int resampleLate;
  final int stereoLate;
  final bool fails;
  int failures;
  final double keeps;

  /// Where each source it was given already is in a file, as it was told.
  final paths = <String?>[];

  @override
  Future<Uint8List?> encode(
    Uint8List source, {
    required int padFrames,
    String? path,
  }) async {
    paths.add(path);
    if (failures > 0) {
      failures--;
      return null;
    }
    final wav = parseWav(source);
    if (fails || wav == null) return null;
    final input = ByteData.sublistView(source, wav.offset);
    // The left channel is all that is kept.
    final step = 2 * wav.channels;
    final count = wav.length ~/ step;
    final same = wav.sampleRate == songCopyRate;
    final lead =
        late +
        padFrames +
        (same ? 0 : resampleLate) +
        (wav.channels == 2 ? stereoLate : 0);
    final frames = (count * songCopyRate ~/ wav.sampleRate * keeps).toInt();
    final pcm = Int16List(((lead + frames) / aacFrame).ceil() * aacFrame);
    for (var n = 0; n < frames; n++) {
      final from = (n * wav.sampleRate / songCopyRate).round();
      if (from < count) {
        pcm[lead + n] = input.getInt16(from * step, Endian.little);
      }
    }
    final out = BytesBuilder();
    for (var frame = 0; frame < pcm.length ~/ aacFrame; frame++) {
      const length = 7 + aacFrame * 2;
      out
        ..add([
          0xFF,
          0xF1,
          0x50,
          0x40 | (length >> 11),
          (length >> 3) & 0xFF,
          ((length & 7) << 5) | 0x1F,
          0xFC,
        ])
        ..add(
          Uint8List.sublistView(pcm, frame * aacFrame, (frame + 1) * aacFrame),
        );
    }
    return out.toBytes();
  }

  @override
  Future<Int16List?> decode(Uint8List adts) async {
    final frames = parseAdtsFrames(adts);
    if (frames == null) return null;
    final out = BytesBuilder();
    for (final frame in frames) {
      out.add(
        Uint8List.sublistView(
          adts,
          frame.offset + frame.headerLength,
          frame.offset + frame.length,
        ),
      );
    }
    final bytes = out.toBytes();
    return Int16List.view(bytes.buffer, 0, bytes.length ~/ 2);
  }
}

void main() {
  test('the lead-in is measured, not assumed', () async {
    expect(await SongCopier(FakeEncoder(late: 2112)).priming(), 2112);
    expect(await SongCopier(FakeEncoder(late: 2048)).priming(), 2048);
    // More than four frames late is no encoder's lead-in: not trusted.
    expect(await SongCopier(FakeEncoder(late: 5000)).priming(), isNull);
  });

  for (final late in [2112, 2048, 1024, 1500]) {
    test(
      'a copy starts on the sample its original starts on ($late late)',
      () async {
        final copier = SongCopier(FakeEncoder(late: late));
        final source = burstWav(rate: 44100, at: 30000);
        final copy = (await copier.copyOf(source))!;
        final pcm = (await copier.encoder.decode(copy))!;
        expect(onsetOf(pcm), closeTo(30000, 2));
        // Not one sample of difference where nothing was resampled.
        final before = (await FakeEncoder(late: 0)
            .encode(source, padFrames: 0))!;
        expect(onsetOf(pcm), onsetOf((await copier.encoder.decode(before))!));
      },
    );
  }

  test('a 48 kHz original lands on its own time at 44.1 kHz', () async {
    final copier = SongCopier(FakeEncoder(late: 2112));
    final copy = (await copier.copyOf(
      burstWav(rate: 48000, at: 48000, seconds: 2),
    ))!;
    final pcm = (await copier.encoder.decode(copy))!;
    expect(onsetOf(pcm), closeTo(44100, 2));
  });

  test('the copy is as long as the original, to a frame', () async {
    final copier = SongCopier(FakeEncoder(late: 2112));
    final copy = (await copier.copyOf(
      burstWav(rate: 44100, at: 30000, seconds: 3),
    ))!;
    final samples = parseAdtsFrames(copy)!.length * aacFrame;
    expect(samples, inInclusiveRange(3 * 44100, 3 * 44100 + aacFrame));
  });

  test('an encoder that cannot keep the place makes no copies', () async {
    // Its resampler is 300 samples late: found on a 48 kHz probe, and then
    // nothing is copied, not even a file that needs no resampling.
    final copier = SongCopier(FakeEncoder(late: 2112, resampleLate: 300));
    expect(await copier.copyOf(burstWav(rate: 44100, at: 30000)), isNull);
  });

  test('an encoder late in stereo only makes no copies', () async {
    // Most songs are stereo: a lead-in measured in mono proves nothing.
    final copier = SongCopier(FakeEncoder(late: 2112, stereoLate: 300));
    expect(await copier.copyOf(burstWav(rate: 44100, at: 30000)), isNull);
  });

  test('an encoder that could not run is asked again next time', () async {
    // No room for the test sound, say: that is no verdict on the encoder.
    final copier = SongCopier(FakeEncoder(late: 2112, failures: 1));
    final source = burstWav(rate: 44100, at: 30000);
    expect(await copier.copyOf(source), isNull);
    final copy = (await copier.copyOf(source))!;
    expect(onsetOf((await copier.encoder.decode(copy))!), closeTo(30000, 2));
  });

  test('a copy that stops short of its song is no copy', () async {
    // The test sounds fit in what it writes; the last fifth of a song is lost.
    final copier = SongCopier(FakeEncoder(late: 2112, keeps: 0.95));
    expect(
      await copier.copyOf(burstWav(rate: 44100, at: 30000, seconds: 3)),
      isNull,
    );
  });

  test('the encoder is told where the song already is in a file', () async {
    final encoder = FakeEncoder(late: 2112);
    final source = burstWav(rate: 44100, at: 30000);
    await SongCopier(encoder).copyOf(source, path: '/picked/song.wav');
    // The test sounds are no file; the song is the last thing encoded.
    expect(encoder.paths.last, '/picked/song.wav');
    expect(
      encoder.paths.sublist(0, encoder.paths.length - 1),
      everyElement(isNull),
    );
  });

  test(
    'an encoder that fails gives no copy; an AAC file is left alone',
    () async {
      final failing = SongCopier(FakeEncoder(late: 2112, fails: true));
      expect(await failing.copyOf(burstWav(rate: 44100, at: 30000)), isNull);
      final aac = adts([10, 20]);
      expect(await SongCopier(FakeEncoder(late: 2112)).copyOf(aac), same(aac));
    },
  );

  group('what import keeps of a picked file', () {
    final copier = SongCopier(FakeEncoder(late: 2112));

    test('the copy, as an AAC file with its own length', () async {
      final wav = burstWav(rate: 48000, at: 48000, seconds: 3);
      final kept = await songImportOf(wav, 'wav', copyOf: copier.copyOf);
      expect(kept.ext, 'aac');
      expect(isSongCopy(kept.bytes), isTrue);
      // Three seconds, to the frame the copy ends on.
      expect(kept.durationMs, inInclusiveRange(3000, 3024));
    });

    test('the file itself when no copy can be made', () async {
      final wav = burstWav(rate: 44100, at: 30000);
      final kept = await songImportOf(wav, 'wav', copyOf: (_) async => null);
      expect(kept.bytes, same(wav));
      expect(kept.ext, 'wav');
      expect(kept.durationMs, isNull);
    });

    test('an AAC file as it is, and nobody is asked for a copy', () async {
      final aac = adts([10, 20]);
      final kept = await songImportOf(
        aac,
        'aac',
        copyOf: (_) => fail('an AAC file is already in the format'),
      );
      expect(kept.bytes, same(aac));
      expect(kept.ext, 'aac');
    });

    test('an AAC file under another name, as the AAC file it is', () async {
      final aac = adts([10, 20]);
      final kept = await songImportOf(
        aac,
        'm4a',
        copyOf: (_) => fail('an AAC file is already in the format'),
      );
      expect(kept.bytes, same(aac));
      expect(kept.ext, 'aac');
    });

    test('the file itself when the copier throws', () async {
      final wav = burstWav(rate: 44100, at: 30000);
      final kept = await songImportOf(
        wav,
        'wav',
        copyOf: (_) => throw StateError('encoder gone'),
      );
      expect(kept.bytes, same(wav));
      expect(kept.ext, 'wav');
    });
  });

  test('the pad makes the lead-in whole frames', () {
    expect(leadPad(2112), 960); // Apple's encoder: three frames
    expect(leadPad(2048), 0); // Android's: two
    expect(leadPad(1024), 0);
    expect(leadPad(0), 0);
    expect(leadPad(1), 1023);
  });

  test('lead frames are dropped whole, and the rest is untouched', () {
    final stream = adts([10, 20, 30, 40]);
    final cut = dropLeadFrames(stream, 3)!;
    expect(parseAdtsFrames(cut)!.length, 1);
    expect(cut, stream.sublist(stream.length - 47));
    expect(dropLeadFrames(stream, 0), stream);
    // Nothing would be left, or it is no AAC at all.
    expect(dropLeadFrames(stream, 4), isNull);
    expect(dropLeadFrames(Uint8List.fromList([1, 2, 3]), 1), isNull);
  });

  test('only ADTS AAC counts as a copy', () {
    expect(isSongCopy(adts([10])), isTrue);
    expect(isSongCopy(Uint8List.fromList('RIFF....WAVE'.codeUnits)), isFalse);
    expect(isSongCopy(Uint8List(0)), isFalse);
  });

  test('a copy is made at the rate the engine mixes at', () {
    expect(songCopyRate, 44100);
    expect(aacFrame, 1024);
  });
}
