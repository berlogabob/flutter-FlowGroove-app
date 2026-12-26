import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const buds = (route: AudioRoute.bluetooth, name: 'Buds');

  test('a delay persists across instances', () async {
    final prefs = await SharedPreferences.getInstance();
    await LatencyCalibration(prefs: prefs).setDelayMs(buds, 33);
    expect(LatencyCalibration(prefs: prefs).delayMs(buds), 33);
    expect(LatencyCalibration(prefs: prefs).delayMs(phoneSpeaker), 0);
  });

  test('the old offset does not replace a delay that was measured', () async {
    SharedPreferences.setMockInitialValues({'metronome_latency_offset_ms': 90});
    final prefs = await SharedPreferences.getInstance();
    final store = LatencyCalibration(prefs: prefs);
    await store.setDelayMs(buds, 200);
    await store.moveOldOffset(buds);
    expect(store.delayMs(buds), 200);
    expect(prefs.containsKey('metronome_latency_offset_ms'), isFalse);
    await store.moveOldOffset(phoneSpeaker);
    expect(store.delayMs(phoneSpeaker), 0);
  });

  group('the delay that taps show', () {
    final clicks = [for (var i = 0; i < 30; i++) 1000 * i];
    int? measure(int Function(int i) late, {int from = 2, int to = 30}) =>
        measuredDelayMs(
          clicks: clicks,
          taps: [for (var i = from; i < to; i++) clicks[i] + late(i)],
        );

    test('is the middle one of uneven taps', () {
      expect(measure((i) => 280 + (i % 5 - 2) * 20), 280);
    });

    test('is not moved by a few wild taps', () {
      expect(measure((i) => i % 7 == 0 ? 600 : 230), 230);
    });

    test('is found when it is as long as half a beat', () {
      expect(measure((_) => 480), 480);
    });

    test('is none when a person taps ahead of the click', () {
      expect(measure((_) => -40), 0);
    });

    test('is unknown after too few taps or taps without a beat', () {
      expect(measure((_) => 200, to: 9), isNull);
      expect(measure((i) => i * 137 % 700), isNull);
      expect(measuredDelayMs(clicks: clicks, taps: const []), isNull);
    });
  });
}
