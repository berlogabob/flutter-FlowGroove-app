// Apart from drum_samples_test.dart: loading the recordings fills a cache that
// stays for the whole test file.
import 'dart:typed_data';

import 'package:flowgroove/services/audio/midi/drum_map.dart';
import 'package:flowgroove/services/audio/midi/drum_samples.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('decodeWavMono16 rejects non-wav and wrong formats', () {
    expect(decodeWavMono16(Uint8List.fromList([1, 2, 3])), isNull);
    expect(decodeWavMono16(Uint8List(60)), isNull);
  });

  test('every lane plays its recorded asset', () async {
    await preloadDrumSamples();
    for (final lane in DrumLane.values) {
      final data = await rootBundle.load(
        'assets/sounds/drums/${lane.name}.wav',
      );
      final recorded = decodeWavMono16(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      expect(recorded, isNotNull, reason: '${lane.name} is not a usable WAV');
      expect(drumSample(lane), recorded, reason: lane.name);
      expect(recorded!.length, greaterThan(1000), reason: lane.name);
      final peak = recorded.fold<double>(
        0,
        (m, v) => v.abs() > m ? v.abs() : m,
      );
      expect(peak, inInclusiveRange(0.5, 1.0), reason: lane.name);
    }
  });
}
