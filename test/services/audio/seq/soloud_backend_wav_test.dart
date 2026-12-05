import 'dart:convert';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/seq/soloud_backend.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('float PCM is wrapped as a 32-bit float WAV, samples untouched', () {
    final pcm = Float32List.fromList([0, 0.5, -1, 0.25, 1, -0.125]);
    final wav = floatWav(pcm, sampleRate: 44100, channels: 2);
    final header = ByteData.sublistView(wav, 0, 44);
    String text(int at) => ascii.decode(wav.sublist(at, at + 4));

    expect(text(0), 'RIFF');
    expect(header.getUint32(4, Endian.little), wav.length - 8);
    expect(text(8), 'WAVE');
    expect(text(12), 'fmt ');
    expect(header.getUint16(20, Endian.little), 3, reason: 'IEEE float');
    expect(header.getUint16(22, Endian.little), 2);
    expect(header.getUint32(24, Endian.little), 44100);
    expect(header.getUint32(28, Endian.little), 44100 * 2 * 4);
    expect(header.getUint16(32, Endian.little), 8);
    expect(header.getUint16(34, Endian.little), 32);
    expect(text(36), 'data');
    expect(header.getUint32(40, Endian.little), pcm.lengthInBytes);
    expect(Float32List.sublistView(wav, 44), pcm);
  });

  test(
    'bars that follow each other join on one frame, reading straight on',
    () {
      // 95 bpm: a bar is 111410.53 frames, so no bar line is on a frame.
      const bar = 4 * 60 / 95;
      const rate = 44100;
      ({int start, int? stop, int seek}) frames(int k) => voiceFrames(
        PlayVoice(
          k + 1,
          1,
          0.3217 + k * bar,
          offset: (7 + k) * bar,
          duration: bar,
        ),
        late: SoLoudBackend.mixerDelay,
        engineRate: rate,
        sampleRate: rate,
      );

      for (var k = 0; k < 300; k++) {
        final one = frames(k);
        final next = frames(k + 1);
        // Cut one frame after the next start: a voice comes out of the mixer
        // one frame late, so that frame is its last.
        expect(one.stop, next.start + 1, reason: 'bar $k');
        expect(next.seek - one.seek, next.start - one.start, reason: 'bar $k');
        expect(one.seek, closeTo((7 + k) * bar * rate, 1), reason: 'bar $k');
      }
    },
  );

  test('a voice with no length is not cut, and none starts before 0', () {
    final whole = voiceFrames(
      const PlayVoice(1, 1, 1.00001),
      engineRate: 44100,
      sampleRate: 22050,
    );
    expect(whole.start, 44100);
    expect(whole.stop, isNull);
    expect(whole.seek, 0);
    // A start rounded down by 0.4 frame is 0.87 frame of a 96 kHz sample.
    expect(
      voiceFrames(
        const PlayVoice(1, 1, 1 + 0.4 / 44100),
        engineRate: 44100,
        sampleRate: 96000,
      ).seek,
      0,
    );

    // The place in the sample is counted in the sample's own frames.
    final half = voiceFrames(
      const PlayVoice(1, 1, 2, offset: 1.5),
      engineRate: 44100,
      sampleRate: 22050,
    );
    expect(half.seek, 33075);
  });
}
