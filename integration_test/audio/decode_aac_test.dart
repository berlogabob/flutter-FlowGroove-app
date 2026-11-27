// On-device check of the system decoder behind `decodeSongPcm`:
//   flutter test integration_test/audio/decode_aac_test.dart -d macos
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/services/audio/song_peaks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// 0.75 s of stereo ADTS AAC (afconvert at 64 kbps, which made it 32 kHz):
/// silence, then from 0.5 s a 20 ms 1 kHz tone at 0.6 on the left channel
/// only.
final _aac = base64Decode(
  '//lUoAGgACEAA0BoHP/5VKABoAAhAANAaBz/+VSgAaAAIQADQGgc//lUoAGgACEAA0BoHP/5'
  'VKABoAAhAANAaBz/+VSgAaAAIQADQGgc//lUoAGgACEAA0BoHP/5VKABoAAhAANAaBz/+VSg'
  'AaAAIQADQGgc//lUoAGgACEAA0BoHP/5VKABoAAhAANAaBz/+VSgAaAAIQADQGgc//lUoAGg'
  'ACEAA0BoHP/5VKABoAAhAANAaBz/+VSgAaAAIQADQGgc//lUoAGgACEAA0BoHP/5VKABoAAh'
  'IANAaBz/+VSgHmAAIU0+//wAAACUD65XIGS6nOxLjlPv7auN/+P+m//fr64vrJh5l6ePMgUC'
  'DmQKBcv77/Nj0BKJBIYusTHDwIPYOattx2246sx3mPXt5170no28610Xl2s59oOlZbpWk3rk'
  'r1eNHVKvVKusXrHKwsgsA//r//4es9Z6z1sfGOdzudzuEAD/rfnIAf+9/oQAAP9F/K/p3z0A'
  'AA/wX6D9e+ygAAH17679S+ogFyFwDYFX/av3H9y/Gfxr5KAAAAB7L2PsvY+33oFQSSCQA7/7'
  'nf953/eABYDIBsAbRw+Bw+Bw+Bp6AAAAGwBCB8HwfDj/+VSgAaAAIWADQGgc//lUoAGgACEA'
  'A0BoHP/5VKABoAAhAANAaBz/+VSgAaAAIQADQGgc//lUoAGgACEAA0BoHP/5VKABoAAhAANA'
  'aBz/+VSgAaAAIQADQGgc//lUoAGgACEAA0BoHA==',
);

/// One second of 16-bit mono WAV at [rate]: silence, then a 20 ms 1 kHz tone
/// from 0.5 s.
Uint8List _wav(int rate) {
  final data = ByteData(44 + rate * 2);
  void tag(int at, String text) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(at + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, 36 + rate * 2, Endian.little);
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
  data.setUint32(40, rate * 2, Endian.little);
  for (var i = 0; i < rate ~/ 50; i++) {
    data.setInt16(
      44 + (rate ~/ 2 + i) * 2,
      (20000 * math.sin(2 * math.pi * 1000 * i / rate)).round(),
      Endian.little,
    );
  }
  return data.buffer.asUint8List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a 48 kHz song keeps its time at the rate asked for', (
    tester,
  ) async {
    // A reader that takes every n-th frame, n whole, puts this tone at
    // 0.544 s for the analysis and for the engine: the song is 8% slow.
    for (final rate in [22050, 44100]) {
      final pcm = await decodeSongPcm(
        _wav(48000),
        sampleRate: rate,
        durationMs: 1000,
      );
      expect(pcm, isNotNull, reason: 'nothing decoded at $rate');
      final onset = pcm!.indexWhere((sample) => sample.abs() > 2000);
      // ignore: avoid_print
      print('WAV 48k at $rate (length: ${pcm.length}, onset: $onset)');
      expect(pcm.length, closeTo(rate, 16));
      expect(onset, closeTo(rate / 2, 8));
    }
    final both = await decodeSongStereo(_wav(48000), sampleRate: 44100);
    expect(both, isNotNull, reason: 'a WAV plays in stereo on a Mac');
    expect(pcmChannels[both!], 2);
    expect(both.length, closeTo(88200, 32));
  });

  testWidgets('an AAC song is decoded, both channels, at the rate asked for', (
    tester,
  ) async {
    final pcm = await decodeSongPcm(_aac, sampleRate: 44100, durationMs: 750);
    expect(pcm, isNotNull, reason: 'the system decoder gave nothing');

    final onset = pcm!.indexWhere((sample) => sample.abs() > 2000);
    final peak = pcm.fold<int>(0, (top, sample) => math.max(top, sample.abs()));
    // ignore: avoid_print
    print('AAC (length: ${pcm.length}, onset: $onset, peak: $peak)');

    // The whole clip, with whatever the codec pads around it, resampled
    // from the file's 32 kHz.
    expect(pcm.length, inInclusiveRange(33075, 33075 + 6000));
    // The tone is at 0.5 s plus the encoder's priming, 2112 frames of the
    // file's own rate (66 ms), which nothing strips from ADTS: the system's
    // own converter puts it at the same place, and so does Android.
    expect(onset, closeTo(22050 + 2112 * 44100 / 32000, 64));
    // Left at 0.6 and right silent make 0.3 in the mix.
    expect(peak / 32767, closeTo(0.3, 0.06));

    final half = await decodeSongPcm(_aac, sampleRate: 22050, durationMs: 750);
    expect(half!.length, closeTo(pcm.length / 2, 16));
    final halfOnset = half.indexWhere((sample) => sample.abs() > 2000);
    expect(halfOnset, closeTo(onset / 2, 8));

    // In stereo the channels stay apart: the tone is on the left alone.
    final both = await decodeSongStereo(_aac, sampleRate: 44100);
    expect(both, isNotNull);
    expect(pcmChannels[both!], 2);
    expect(both.length, pcm.length * 2);
    var left = 0;
    var right = 0;
    for (var frame = 0; frame < pcm.length; frame++) {
      left = math.max(left, both[frame * 2].abs());
      right = math.max(right, both[frame * 2 + 1].abs());
    }
    // ignore: avoid_print
    print('AAC stereo (left: $left, right: $right)');
    expect(left / 32767, closeTo(0.6, 0.1));
    expect(right / 32767, lessThan(0.03));

    // The waveform of the Song Map comes through the same decoder.
    final peaks = await decodeSongPeaks(_aac);
    expect(peaks, isNotNull);
    expect(peaks!.any((peak) => peak > 0), isTrue);
  });
}
