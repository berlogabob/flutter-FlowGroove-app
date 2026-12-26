import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/services/csv/song_import_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Song song(String id, String title, {String? isrc}) => Song(
    id: id,
    title: title,
    artist: 'The Band',
    isrc: isrc,
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );

  test('numbered titles are imported as separate songs', () {
    final analysis = const SongImportAnalyzer().analyze(
      importedSongs: [song('csv-1', 'Blues 2'), song('csv-2', 'Jam Part 2')],
      librarySongs: [song('a', 'Blues 1'), song('b', 'Jam Part 1')],
    );

    expect(analysis.updates, isEmpty);
    expect(analysis.songsToCreate, hasLength(2));
  });

  test('a near match is added and pointed out, not merged', () {
    final analysis = const SongImportAnalyzer().analyze(
      importedSongs: [song('csv', 'Midnight Trains')],
      librarySongs: [song('a', 'Midnight Train')],
    );

    expect(analysis.updates, isEmpty);
    expect(analysis.songsToCreate, hasLength(1));
    expect(analysis.warnings.single, contains('Midnight Train'));
  });

  test('a shared recording code does not merge different numbers', () {
    final analysis = const SongImportAnalyzer().analyze(
      importedSongs: [song('csv', 'Blues 2', isrc: 'X')],
      librarySongs: [song('a', 'Blues 1', isrc: 'X')],
    );

    expect(analysis.updates, isEmpty);
    expect(analysis.songsToCreate, hasLength(1));
  });
}
