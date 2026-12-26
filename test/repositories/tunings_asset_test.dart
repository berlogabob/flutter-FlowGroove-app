import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final instruments =
      (jsonDecode(File('assets/data/tunings.json').readAsStringSync())
              as Map<String, dynamic>)['instruments']
          as List<dynamic>;

  List<String> notes(String instrument, String tuning) =>
      ((instruments.firstWhere((i) => i['id'] == instrument)['tunings'] as List)
                  .firstWhere((t) => t['id'] == tuning)['notes']
              as List)
          .cast<String>();

  // https://en.wikipedia.org/wiki/Balalaika: the prima is tuned E4-E4-A4.
  test('the prima balalaika has two E4 strings and one A4', () {
    expect(notes('balalaika', 'prima'), ['E4', 'E4', 'A4']);
  });

  test('no instrument offers the same notes under two names', () {
    for (final instrument in instruments) {
      final all = [
        for (final tuning in instrument['tunings'] as List)
          (tuning['notes'] as List).join(' '),
      ];
      expect(all.toSet(), hasLength(all.length), reason: '${instrument['id']}');
    }
  });
}
