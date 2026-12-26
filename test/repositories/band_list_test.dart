import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/repositories/firestore_band_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_firestore.dart';
import '../helpers/two_phones.dart';

void main() {
  test('one damaged band does not hide the others', () async {
    Map<String, dynamic> band(String id) => Band(
      id: id,
      name: 'Band $id',
      createdBy: 'u1',
      createdAt: DateTime(2026),
    ).toJson();
    final db = FakeFirestore()
      ..docs['bands/a'] = band('a')
      ..docs['bands/bad'] = {...band('bad'), 'members': 'not a list'}
      ..docs['bands/c'] = band('c');

    final bands = await FirestoreBandRepository(
      firestore: db,
      auth: signedIn(),
    ).watchBands('u1').first;

    expect(bands.map((b) => b.id), ['a', 'c']);
  });
}
