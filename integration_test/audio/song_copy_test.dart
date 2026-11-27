// On-device check of the copy of a song the app keeps (ADTS AAC-LC at
// 44.1 kHz, starting on its original's sample), made by this device's own
// encoder and read back by its own decoder:
//   flutter test integration_test/audio/song_copy_test.dart -d macos
//   flutter test integration_test/audio/song_copy_test.dart -d <simulator id>
// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/services/audio/audio_note_edit.dart';
import 'package:flowgroove/services/audio/song_encoder.dart';
import 'package:flowgroove/services/audio/song_peaks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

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
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the encoder here is late by a number the copier can measure', (
    tester,
  ) async {
    final priming = await songCopier.priming();
    print('PRIMING $priming');
    expect(priming, isNotNull);
    expect(priming, inInclusiveRange(0, 4095));
  });

  for (final (rate, channels) in [(44100, 1), (48000, 2)]) {
    testWidgets(
      'a $rate Hz file in $channels becomes a copy on its own sample',
      (tester) async {
        final source = _wav(rate, seconds: 3, channels: channels, at: 1);
        final copy = await songCopier.copyOf(source);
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
        // The copy itself, to read on another device's decoder: the same file
        // has to give the same place everywhere.
        print('COPYB64 $rate/$channels ${base64Encode(copy)}');
        // The tone starts at sample 44100 and passes 2000 on the next one
        // (2840): the copy has to be within a sample of that.
        expect(onset, closeTo(44101, 1));
        expect(pcm.length, inInclusiveRange(3 * 44100, 3 * 44100 + 1024));
      },
    );
  }

  testWidgets('a picked song is read where it already is in a file', (
    tester,
  ) async {
    // The file has its tone at one second; the bytes handed over with it have
    // theirs at two. The copy has the file's: nothing was written out again.
    final file = File('${Directory.systemTemp.path}/picked_song.wav');
    await file.writeAsBytes(_wav(48000, seconds: 3, channels: 2, at: 1));
    addTearDown(file.deleteSync);
    final copy = await songCopier.copyOf(
      _wav(48000, seconds: 3, channels: 2, at: 2),
      path: file.path,
    );
    expect(copy, isNotNull, reason: 'no copy was made');
    final pcm = await decodeSongPcm(copy!, sampleRate: 44100, durationMs: 3000);
    final onset = pcm!.indexWhere((sample) => sample.abs() > 2000);
    print('PICKED (onset: $onset)');
    expect(onset, closeTo(44101, 1));
  });

  testWidgets('a song that starts with a hit keeps the hit', (tester) async {
    final copy = await songCopier.copyOf(
      _wav(44100, seconds: 1, channels: 1, at: 0),
    );
    expect(copy, isNotNull, reason: 'no copy was made');
    final pcm = await decodeSongPcm(copy!, sampleRate: 44100, durationMs: 1000);
    var loudest = 0;
    for (var i = 0; i < 882; i++) {
      loudest = math.max(loudest, pcm![i].abs());
    }
    print('HIT (loudest in the first 20 ms: $loudest of 20000)');
    expect(loudest, greaterThan(5000));
  });

  testWidgets('five minutes of stereo at 48 kHz are copied whole', (
    tester,
  ) async {
    final watch = Stopwatch()..start();
    final copy = await songCopier.copyOf(
      _wav(48000, seconds: 300, channels: 2, at: 1),
    );
    print('LONG (seconds: ${watch.elapsed.inSeconds}, bytes: ${copy?.length})');
    expect(copy, isNotNull, reason: 'no copy was made');
    expect(
      parseAdtsFrames(copy!)!.length * 1024,
      inInclusiveRange(300 * 44100, 300 * 44100 + 1024),
    );
    expect(watch.elapsed.inSeconds, lessThan(60));
  });

  testWidgets('a file the encoder cannot read gives no copy', (tester) async {
    final junk = Uint8List.fromList([
      ...'RIFF'.codeUnits,
      ...[0, 16, 0, 0],
      ...'WAVE'.codeUnits,
      ...List.generate(4096, (i) => i * 31 % 251),
    ]);
    expect(await songCopier.copyOf(junk), isNull);
  });
}
