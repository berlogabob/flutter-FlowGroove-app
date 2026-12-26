import 'package:flowgroove/utils/clock_offset.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('pickOffset', () {
    test('picks the offset from the sample with the smallest rttMs', () {
      final samples = [
        const ClockSample(sentMs: 0, serverMs: 1000, receivedMs: 100),
        const ClockSample(sentMs: 200, serverMs: 1300, receivedMs: 220),
      ];
      expect(pickOffset(samples), 1090);
    });

    test('a single sample yields its own offset', () {
      final samples = [
        const ClockSample(sentMs: 0, serverMs: 1000, receivedMs: 100),
      ];
      expect(pickOffset(samples), 950);
    });

    test('throws when there are no samples', () {
      expect(() => pickOffset(const []), throwsArgumentError);
    });
  });

  test('steadyClock does not follow a changed wall clock', () {
    var wall = DateTime(2026, 12, 26, 20);
    final now = steadyClock(wall: () => wall);
    final start = now();
    expect(start, closeTo(wall.millisecondsSinceEpoch, 1000));
    wall = wall.add(const Duration(hours: 1));
    expect(now(), inInclusiveRange(start, start + 1000));
  });
}
