import 'package:flowgroove/screens/practice_regions/session_clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late DateTime now;
  late SessionClock clock;
  setUp(() {
    now = DateTime(2026);
    clock = SessionClock(() => now);
  });
  void pass(int seconds) => now = now.add(Duration(seconds: seconds));

  test('counts only the time that something plays', () {
    clock.run(playing: true);
    pass(5);
    clock.run(playing: false);
    pass(60);
    clock.run(playing: true);
    pass(2);
    expect(clock.restart(), (
      startedAt: DateTime(2026),
      playedMs: 7000,
      reps: 0,
    ));
  });

  test('goes on after a restart while something plays', () {
    clock.run(playing: true);
    pass(5);
    clock.restart();
    pass(3);
    expect(clock.restart().playedMs, 3000);
    clock.run(playing: false);
    clock.restart();
    pass(3);
    expect(clock.restart(), (startedAt: null, playedMs: 0, reps: 0));
  });

  test('a pass is a jump back in a loop, not a seek', () {
    clock
      ..moveTo(9000, looping: true)
      ..moveTo(100, looping: true)
      ..moveTo(9000, looping: true)
      ..lastPosMs = 0
      ..moveTo(100, looping: true)
      ..moveTo(9000, looping: false)
      ..moveTo(100, looping: false);
    expect(clock.restart().reps, 1);
  });
}
