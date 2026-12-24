import 'package:flowgroove/screens/bands/rehearsals/rehearsal_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final start = DateTime(2026, 12, 31, 21);

  test('an end after the start stays on the same day', () {
    expect(
      slotEnd(start, hour: 23, minute: 30),
      DateTime(2026, 12, 31, 23, 30),
    );
  });

  test('an end before the start is after midnight', () {
    expect(slotEnd(start, hour: 1, minute: 0), DateTime(2027, 1, 1, 1));
  });

  test('the same time means two hours', () {
    expect(slotEnd(start, hour: 21, minute: 0), DateTime(2026, 12, 31, 23));
  });
}
