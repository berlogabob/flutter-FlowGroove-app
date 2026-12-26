import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_stopwatch.dart';

WallClockScheduler fakeScheduler(WidgetTester tester, {int Function()? busy}) {
  final from = tester.binding.clock.now();
  return WallClockScheduler(
    stopwatch: FakeStopwatch(
      () =>
          tester.binding.clock.now().difference(from).inMicroseconds +
          (busy?.call() ?? 0),
    ),
  );
}

/// Moves the test clock on in small steps, so each tick reads its own time.
Future<void> elapse(WidgetTester tester, int ms) async {
  for (var i = 0; i < ms; i += 10) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  group('WallClockScheduler', () {
    testWidgets('fires callback at approximately correct intervals', (tester) async {
      final scheduler = fakeScheduler(tester);
      final firedTimes = <int>[];
      const interval = Duration(milliseconds: 100);

      scheduler.start(interval, () {
        firedTimes.add(scheduler.elapsedMilliseconds);
      });

      await elapse(tester, 550);
      scheduler.stop();

      expect(firedTimes.length, greaterThanOrEqualTo(4));
      expect(firedTimes.length, lessThanOrEqualTo(6));

      for (int i = 1; i < firedTimes.length; i++) {
        final delta = firedTimes[i] - firedTimes[i - 1];
        expect(delta, inInclusiveRange(80, 120));
      }
    });

    testWidgets('stop prevents further callbacks', (tester) async {
      final scheduler = fakeScheduler(tester);
      var callCount = 0;

      scheduler.start(const Duration(milliseconds: 50), () => callCount++);
      await elapse(tester, 120);
      scheduler.stop();
      final countAfterStop = callCount;
      await elapse(tester, 120);
      expect(callCount, countAfterStop);
    });

    testWidgets('updateInterval changes cadence without resetting the phase', (tester) async {
      final scheduler = fakeScheduler(tester);
      scheduler.start(const Duration(milliseconds: 50), () {});
      await elapse(tester, 170); // ~3 ticks
      final countBefore = scheduler.tickCount;
      expect(countBefore, greaterThanOrEqualTo(2));

      // Swapping the interval must NOT restart counting from 0 (that reset was
      // the metronome "freeze on button-tap" bug).
      scheduler.updateInterval(const Duration(milliseconds: 50));
      expect(scheduler.tickCount, countBefore);

      await elapse(tester, 120);
      scheduler.stop();
      expect(scheduler.tickCount, greaterThan(countBefore));
    });

    testWidgets('event-loop stall skips missed ticks instead of bursting', (tester) async {
      // The stall is time that passes on the wall clock while no timer runs.
      var blocked = 0;
      final scheduler = fakeScheduler(tester, busy: () => blocked);
      final fires = <({int at, int skipped})>[];
      var stalled = false;

      scheduler.start(const Duration(milliseconds: 100), () {
        fires.add((
          at: scheduler.elapsedMilliseconds,
          skipped: scheduler.lastSkippedTicks,
        ));
        if (!stalled && fires.length == 2) {
          stalled = true;
          // The event loop is blocked for 350ms (3+ intervals).
          blocked = 350000;
        }
      });

      await elapse(tester, 900);
      scheduler.stop();

      // Missed ticks were skipped, not replayed: no two callbacks fire
      // back-to-back as a burst.
      for (var i = 1; i < fires.length; i++) {
        expect(
          fires[i].at - fires[i - 1].at,
          greaterThanOrEqualTo(30),
          reason: 'burst detected between fires ${i - 1} and $i: $fires',
        );
      }
      // The stall consumed ~3 intervals; the scheduler reported them skipped.
      expect(scheduler.skippedTickCount, greaterThanOrEqualTo(2));
      // Position (fired + skipped) stays true to wall time within one tick.
      final position = scheduler.tickCount + scheduler.skippedTickCount;
      final wallTicks = fires.last.at ~/ 100;
      expect((position - wallTicks).abs(), lessThanOrEqualTo(1));
    });

    testWidgets('tickCount tracks number of ticks', (tester) async {
      final scheduler = fakeScheduler(tester);
      scheduler.start(const Duration(milliseconds: 50), () {});
      await elapse(tester, 270);
      scheduler.stop();
      expect(scheduler.tickCount, greaterThanOrEqualTo(4));
      expect(scheduler.tickCount, lessThanOrEqualTo(6));
    });

    testWidgets('a restart from inside a tick keeps one beat running', (
      tester,
    ) async {
      final from = tester.binding.clock.now();
      final scheduler = WallClockScheduler(
        stopwatch: FakeStopwatch(
          () => tester.binding.clock.now().difference(from).inMicroseconds,
        ),
      );
      const interval = Duration(milliseconds: 100);
      var ticks = 0;
      scheduler.start(interval, () => scheduler.start(interval, () => ticks++));

      await tester.pump(const Duration(milliseconds: 1150));
      expect(ticks, 10);

      // No timer of the first beat is left to tick into the next one.
      ticks = 0;
      scheduler.start(interval, () => ticks++);
      await tester.pump(const Duration(milliseconds: 90));
      expect(ticks, 0);
      await tester.pump(const Duration(milliseconds: 20));
      expect(ticks, 1);
      scheduler.stop();
    });
  });
}
