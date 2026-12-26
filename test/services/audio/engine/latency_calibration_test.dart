import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('effective offset combines user offset and per-route default', () async {
    final prefs = await SharedPreferences.getInstance();
    final cal = LatencyCalibration(prefs: prefs);
    cal.setUserOffsetMs(10);
    expect(cal.effectiveOffsetMs(AudioRoute.speaker), 10);
    expect(cal.effectiveOffsetMs(AudioRoute.bluetooth), 160);
  });

  test('user offset persists across instances', () async {
    final prefs = await SharedPreferences.getInstance();
    LatencyCalibration(prefs: prefs).setUserOffsetMs(33);
    expect(LatencyCalibration(prefs: prefs).userOffsetMs, 33);
  });

  test('effectiveOffsetFrames converts ms to frames at sample rate', () async {
    final prefs = await SharedPreferences.getInstance();
    final cal = LatencyCalibration(prefs: prefs);
    expect(cal.effectiveOffsetFrames(AudioRoute.speaker, 48000), 0);
    expect(cal.effectiveOffsetFrames(AudioRoute.wired, 48000), 960); // 20ms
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
