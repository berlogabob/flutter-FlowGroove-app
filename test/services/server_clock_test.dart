import 'package:flowgroove/services/server_clock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a failed clock sample is retried, not kept', () async {
    var fail = true;
    var calls = 0;
    final clock = ServerClock(
      fetchServerMs: () async {
        calls++;
        if (fail) throw StateError('offline');
        return 1500;
      },
      now: () => 1000,
    );

    await expectLater(clock.offsetMs(), throwsStateError);
    fail = false;
    expect(await clock.offsetMs(), 500);
    final sampled = calls;
    // A good offset is kept.
    expect(await clock.offsetMs(), 500);
    expect(calls, sampled);
  });

  test('eight samples: the first is dropped, the shortest trip wins', () async {
    var now = 0;
    var calls = 0;
    // The first is the fastest here, but it includes waking the server up.
    const trips = [2, 100, 90, 80, 20, 70, 60, 50];
    const wrongBy = [900, 7, 7, 7, 0, 7, 7, 7];
    final clock = ServerClock(
      now: () => now,
      fetchServerMs: () async {
        final i = calls++;
        now += trips[i] ~/ 2;
        final server = now + 5000 + wrongBy[i];
        now += trips[i] ~/ 2;
        return server;
      },
    );
    expect(clock.offset, isNull);
    expect(await clock.offsetMs(), 5000);
    expect(calls, 8);
    expect(clock.offset, 5000);
    // It cannot be wrong by more than half the round trip.
    expect(clock.errorMs, 10);
  });

  test('a lost answer costs its sample, not the measurement', () async {
    var calls = 0;
    final clock = ServerClock(
      now: () => 1000,
      fetchServerMs: () async {
        if (++calls == 4) throw StateError('offline');
        return 1500;
      },
    );
    expect(await clock.offsetMs(), 500);
    expect(clock.failed, isFalse);
  });

  group('while someone listens', () {
    late int now;
    late int ahead;
    late int calls;
    late bool offline;
    late ServerClock clock;
    late int told;
    void listener() => told++;

    setUp(() {
      now = 1000;
      ahead = 500;
      calls = 0;
      told = 0;
      offline = false;
      clock = ServerClock(
        now: () => now,
        fetchServerMs: () async {
          calls++;
          if (offline) throw StateError('offline');
          return now + ahead;
        },
      );
    });

    testWidgets('it measures at once and again every 60 seconds', (
      tester,
    ) async {
      clock.addListener(listener);
      await tester.pump();
      expect(clock.offset, 500);
      expect(told, 1);

      ahead = 520;
      await tester.pump(const Duration(seconds: 59));
      expect(clock.offset, 500);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(clock.offset, 520);
      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(calls, 24);

      // Nobody listens: no more questions, and no timer is left behind.
      clock.removeListener(listener);
      await tester.pump(const Duration(minutes: 5));
      expect(calls, 24);
    });

    testWidgets('it measures again when the app comes back', (tester) async {
      clock.addListener(listener);
      await tester.pump();
      ahead = 90500;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(clock.offset, 90500);
      clock.removeListener(listener);
    });

    testWidgets('a failure is told, never an offset of 0', (tester) async {
      offline = true;
      clock.addListener(listener);
      await tester.pump();
      expect(clock.offset, isNull);
      expect(clock.errorMs, isNull);
      expect(clock.failed, isTrue);
      expect(told, 1);

      // It does not wait a whole minute for the next try.
      offline = false;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(clock.offset, 500);
      expect(clock.failed, isFalse);

      // A later failure keeps the last good offset and says so.
      offline = true;
      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(clock.offset, 500);
      expect(clock.failed, isTrue);
      clock.removeListener(listener);
    });

    testWidgets('a new listener does not get an offset from long ago', (
      tester,
    ) async {
      clock.addListener(listener);
      await tester.pump();
      clock.removeListener(listener);
      ahead = 700;
      clock.addListener(listener);
      expect(await clock.offsetMs(), 700);
      clock.removeListener(listener);
    });
  });
}
