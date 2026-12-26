import 'dart:typed_data';

import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/services/csv/song_csv_parser.dart';
import 'package:flowgroove/services/csv/song_csv_serializer.dart';
import 'package:flowgroove/services/csv/song_csv_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a Windows-1251 file is refused with a clear message', () {
    final bytes = Uint8List.fromList([
      ...'title\n'.codeUnits,
      0xCF, 0xE5, 0xF1, 0xED, 0xFF, 0x0A, // a Cyrillic word in 1251
    ]);
    final result = SongCsvService().importFromBytes(bytes);
    expect(result.successful, isEmpty);
    expect(result.errors.single, contains('UTF-8'));
  });

  test('a band id in the file is not copied to the imported song', () {
    final result = SongCsvParser().parse('title,bandId\nSong,some-band\n');
    expect(result.successful.single.bandId, isNull);
  });

  test('cells that look like formulas stay text and come back unchanged', () {
    const cells = ['=1+1', '+2', '-3', '@x', "'=kept", "'plain"];
    final csv = SongCsvSerializer().serialize([
      for (final cell in cells)
        Song(
          id: cell,
          title: cell,
          artist: 'a',
          notes: cell,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
    ]);
    for (final line in csv.split('\n').skip(1)) {
      expect(line, isNot(matches(r'^"?[=+\-@]')));
    }
    final back = SongCsvParser().parse(csv).successful;
    expect(back.map((s) => s.title), cells);
    expect(back.map((s) => s.notes), cells);
  });

  test('a section without a name is kept under a plain name', () {
    final result = SongCsvParser().parse(
      'title,section_1_name,section_1_chart,section_2_name,section_2_chart,'
      'section_3_name,section_3_chart\n'
      'Song,,[Am]one,Chorus,[C]two,,\n',
    );
    expect(result.errors, isEmpty);
    final sections = result.successful.single.sections;
    expect(sections.map((s) => s.name), ['Section', 'Chorus']);
    expect(sections.first.chordChart, '[Am]one');
  });
}
