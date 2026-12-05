// Runs in a browser only:
//   flutter test --platform chrome test/services/audio/song_peaks_web_test.dart
@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/services/audio/song_peaks_web.dart';
import 'package:flutter_test/flutter_test.dart';

/// A 16-bit PCM WAV with one level per channel.
Uint8List wav(List<double> levels, {int rate = 44100, int frames = 4410}) {
  final channels = levels.length;
  final data = frames * channels * 2;
  int tag(String text) => text.codeUnits.reversed.fold(0, (v, c) => v << 8 | c);
  final bytes = ByteData(44 + data)
    ..setUint32(0, tag('RIFF'), Endian.little)
    ..setUint32(4, 36 + data, Endian.little)
    ..setUint32(8, tag('WAVE'), Endian.little)
    ..setUint32(12, tag('fmt '), Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * channels * 2, Endian.little)
    ..setUint16(32, channels * 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(36, tag('data'), Endian.little)
    ..setUint32(40, data, Endian.little);
  for (var frame = 0; frame < frames; frame++) {
    for (var channel = 0; channel < channels; channel++) {
      bytes.setInt16(
        44 + (frame * channels + channel) * 2,
        (levels[channel] * 32767).round(),
        Endian.little,
      );
    }
  }
  return bytes.buffer.asUint8List();
}

void main() {
  // A browser may scale decoded audio by a factor of its own (it does so to
  // off-line renders, against fingerprinting): levels are compared loosely.
  Matcher near(double level) => closeTo(level * 32767, 0.01 * 32767);

  test(
    'a stereo song is mixed from both channels, not the left alone',
    () async {
      final pcm = await decodeSongPcm(
        wav([0.5, -0.1]),
        sampleRate: 44100,
        durationMs: 100,
      );
      expect(pcm, hasLength(4410));
      expect(pcm![2000], near(0.2));
    },
  );

  test('what is only on the right is still heard', () async {
    final pcm = await decodeSongPcm(
      wav([0, 0.6]),
      sampleRate: 44100,
      durationMs: 100,
    );
    expect(pcm![2000], near(0.3));
  });

  test('for a stereo engine both channels are kept apart', () async {
    final pcm = await decodeSongStereo(wav([0.5, -0.1]), sampleRate: 44100);
    expect(pcm, hasLength(8820));
    expect(pcmChannels[pcm!], 2);
    expect(pcm[4000], near(0.5));
    expect(pcm[4001], near(-0.1));
  });

  test('a mono song stays mono for a stereo engine too', () async {
    final pcm = await decodeSongStereo(wav([0.5]), sampleRate: 44100);
    expect(pcm, hasLength(4410));
    expect(pcmChannels[pcm!], isNull);
    expect(pcm[2000], near(0.5));
  });

  test('a mono song keeps its level', () async {
    final pcm = await decodeSongPcm(
      wav([0.5]),
      sampleRate: 44100,
      durationMs: 100,
    );
    expect(pcm![2000], near(0.5));
  });
}
