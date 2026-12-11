import 'package:flowgroove/services/server_clock.dart';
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
}
