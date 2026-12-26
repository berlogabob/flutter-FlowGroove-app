import 'package:flowgroove/models/song.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stored sections without an id get one each, the same every time', () {
    final stored = {
      'id': 's',
      'title': 'Song',
      'artist': 'Band',
      'createdAt': '2026-01-01T00:00:00.000',
      'updatedAt': '2026-01-01T00:00:00.000',
      'sections': [
        {'id': '', 'name': 'Verse'},
        {'id': 'keep', 'name': 'Chorus'},
        {'id': '', 'name': 'Verse'},
      ],
    };

    List<String> ids() =>
        Song.fromJson(stored).sections.map((s) => s.id).toList();
    expect(ids(), ['section-0', 'keep', 'section-2']);
    expect(ids(), ids());
  });
}
