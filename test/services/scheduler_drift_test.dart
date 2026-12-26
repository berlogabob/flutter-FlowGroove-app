import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_stopwatch.dart';

void main() {
  group('WallClockScheduler drift test', () {
    testWidgets('cumulative drift < 50ms over 30 seconds at 120 BPM', (
      tester,
    ) async {
      const interval = Duration(milliseconds: 500);
      const expectedTickCount = 60; // 30 seconds
      // The wall clock: the test clock plus the time the callbacks ate.
      final from = tester.binding.clock.now();
      var busy = 0;
      int micros() =>
          tester.binding.clock.now().difference(from).inMicroseconds + busy;
      final scheduler = WallClockScheduler(stopwatch: FakeStopwatch(micros));
      final drifts = <int>[];

      scheduler.start(interval, () {
        final position = scheduler.tickCount + scheduler.skippedTickCount;
        drifts.add(micros() ~/ 1000 - position * interval.inMilliseconds);
        // 20 ms of work in every tick: a scheduler that counted from the end
        // of the callback would be 1.2 s late after 60 ticks.
        busy += 20000;
      });
      while (micros() < 30000000) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      scheduler.stop();

      expect(
        scheduler.tickCount + scheduler.skippedTickCount,
        greaterThanOrEqualTo(expectedTickCount - 1),
      );
      expect(drifts.last.abs(), lessThan(50));
    });
  });
}
