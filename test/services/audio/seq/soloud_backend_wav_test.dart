import 'dart:convert';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/seq/soloud_backend.dart';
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
}
