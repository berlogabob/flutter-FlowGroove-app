import 'package:flowgroove/services/csv/song_csv_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every section read from CSV has its own id', () {
    final result = SongCsvParser().parse(
      'Song Name,section_1_name,section_2_name\n'
      'Song,Verse,Chorus\n',
    );

    final ids = result.successful.single.sections.map((s) => s.id).toList();
    expect(ids, everyElement(isNotEmpty));
    expect(ids.toSet(), hasLength(2));
  });
}
