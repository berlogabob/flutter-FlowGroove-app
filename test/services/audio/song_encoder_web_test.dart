// Runs in a browser only:
//   flutter test --platform chrome test/services/audio/song_encoder_web_test.dart
// ignore_for_file: avoid_print
@TestOn('browser')
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/services/audio/audio_note_edit.dart';
import 'package:flowgroove/services/audio/song_copy.dart';
import 'package:flowgroove/services/audio/song_encoder_web.dart';
import 'package:flowgroove/services/audio/song_peaks_web.dart';
import 'package:flutter_test/flutter_test.dart';

/// [seconds] of 16-bit WAV at [rate] in [channels] channels: silence, then a
/// 20 ms 1 kHz tone from [at] seconds on every channel.
Uint8List _wav(
  int rate, {
  required int seconds,
  required int channels,
  required double at,
}) {
  final bytes = rate * seconds * channels * 2;
  final data = ByteData(44 + bytes);
  void tag(int offset, String text) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + bytes, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * channels * 2, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, bytes, Endian.little);
  final start = (at * rate).round();
  for (var i = 0; i < rate ~/ 50; i++) {
    final sample = (20000 * math.sin(2 * math.pi * 1000 * i / rate)).round();
    for (var channel = 0; channel < channels; channel++) {
      data.setInt16(
        44 + ((start + i) * channels + channel) * 2,
        sample,
        Endian.little,
      );
    }
  }
  return data.buffer.asUint8List();
}

void main() {
  final copier = SongCopier(const PlatformSongEncoder());

  test('the browser says whether it can encode a song', () async {
    final can = await canEncodeSongs();
    print('CAN ENCODE $can');
    // And what it says holds: a copy comes out exactly when it says it can.
    final copy = await copier.copyOf(
      _wav(44100, seconds: 1, channels: 1, at: 0.5),
    );
    expect(copy != null, can);
  });

  test('its encoder is late by a number the copier can measure', () async {
    if (!await canEncodeSongs()) {
      markTestSkipped('this browser has no AAC encoder');
      return;
    }
    final priming = await copier.priming();
    print('PRIMING $priming');
    expect(priming, isNotNull);
    expect(priming, inInclusiveRange(0, 4095));
  });

  for (final (rate, channels) in [(44100, 1), (48000, 2)]) {
    test(
      'a $rate Hz file in $channels becomes a copy on its own sample',
      () async {
        if (!await canEncodeSongs()) {
          markTestSkipped('this browser has no AAC encoder');
          return;
        }
        final source = _wav(rate, seconds: 3, channels: channels, at: 1);
        final copy = await copier.copyOf(source);
        expect(copy, isNotNull, reason: 'no copy was made');
        final config = adtsConfig(copy!)!;
        expect(config.sampleRate, 44100);
        expect(config.channels, channels);
        final pcm = await decodeSongPcm(
          copy,
          sampleRate: 44100,
          durationMs: 3000,
        );
        final onset = pcm!.indexWhere((sample) => sample.abs() > 2000);
        print('COPY $rate/$channels (onset: $onset, length: ${pcm.length})');
        // The tone passes 2000 on sample 44101 of the original.
        expect(onset, closeTo(44101, 1));
        // All of the song, and at most two frames of silence after it: the
        // browser's encoder closes with one frame more than Apple's writer.
        expect(pcm.length, inInclusiveRange(3 * 44100, 3 * 44100 + 2 * 1024));
      },
    );
  }

  test('a file the browser cannot read gives no copy', () async {
    final junk = Uint8List.fromList([
      ...'RIFF'.codeUnits,
      ...[0, 16, 0, 0],
      ...'WAVE'.codeUnits,
      ...List.generate(4096, (i) => i * 31 % 251),
    ]);
    expect(await copier.copyOf(junk), isNull);
  });
}
