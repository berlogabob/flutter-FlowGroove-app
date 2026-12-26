// The app's side of song_fields.json: one full song goes through every way in
// and out of the app, and no field of the list is lost on the way.
//
// The AI connector's side runs in functions/test/mcp-song-fields.test.js.

import 'dart:convert';
import 'dart:io';

import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/metronome_tempo_range.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_delta.dart';
import 'package:flowgroove/services/csv/song_csv_parser.dart';
import 'package:flowgroove/services/csv/song_csv_serializer.dart';
import 'package:flowgroove/services/json/song_ai_prompt.dart';
import 'package:flowgroove/services/json/song_json_codec.dart';
import 'package:flowgroove/services/matching/song_merge_resolver.dart';
import 'package:flutter_test/flutter_test.dart';

final _table = jsonDecode(
  File('song_fields.json').readAsStringSync(),
) as Map<String, dynamic>;
final _kept = _table['kept'] as Map<String, dynamic>;
final _appOnly = _table['appOnly'] as Map<String, dynamic>;

Song _song(Map<String, dynamic> fields) => Song.fromJson({
  'id': 'x1',
  'createdAt': '2026-01-01T00:00:00.000',
  'updatedAt': '2026-01-01T00:00:00.000',
  ...fields,
});

/// Every kept field of [song]; sections without the id, which is new after an
/// import.
void _expectFull(Song song) {
  final json = jsonDecode(jsonEncode(song.toJson())) as Map<String, dynamic>;
  Object? plain(String field, Object? value) => field == 'sections'
      ? [
          for (final section in value! as List)
            {...section as Map<String, dynamic>}..remove('id'),
        ]
      : value;
  for (final MapEntry(key: field, value: example) in _kept.entries) {
    expect(plain(field, json[field]), plain(field, example), reason: field);
  }
  expect(song.isFromMusicBrainz, isTrue);
}

void main() {
  test('the list names every field of a song, each with a real example', () {
    final empty = _song({}).toJson();
    expect({..._kept.keys, ..._appOnly.keys}, empty.keys.toSet());
    expect(_kept.keys.toSet().intersection(_appOnly.keys.toSet()), isEmpty);
    for (final field in _kept.keys) {
      expect(_kept[field], isNot(empty[field]), reason: field);
    }
  });

  test('a full song keeps every field through JSON', () {
    const codec = SongJsonCodec();
    final result = codec.parse(codec.exportSong(_song(_kept)));
    expect(result.errors, isEmpty);
    expect(result.warnings, isEmpty);
    _expectFull(result.successful.single);
  });

  test('a full song keeps every field through CSV', () {
    final result = SongCsvParser().parse(
      SongCsvSerializer().serialize([_song(_kept)]),
    );
    expect(result.errors, isEmpty);
    expect(result.warnings, isEmpty);
    _expectFull(result.successful.single);
  });

  test('a song without a beat pattern has none after CSV either', () {
    final result = SongCsvParser().parse(
      SongCsvSerializer().serialize([
        _song({'title': 'Plain'}),
      ]),
    );
    expect(result.successful.single.beatModes, isEmpty);
  });

  test('a full song keeps every field when it is linked to the catalog', () {
    final canonical = CanonicalSong(
      id: 'c1',
      title: 'Catalog title',
      artist: 'Catalog artist',
    );
    final delta = SongDelta.compute(canonical: canonical, song: _song(_kept));
    final stored = jsonDecode(jsonEncode(delta.toJson()));
    _expectFull(
      SongDelta.fromJson(stored as Map<String, dynamic>)
          .applyTo(canonical: canonical, librarySongId: 'x1'),
    );
    expect(SongDeltaField.allowed, _kept.keys.toSet());
  });

  test('the catalog still decides the recording it knows', () {
    final canonical = CanonicalSong(
      id: 'c1',
      title: 'T',
      artist: 'A',
      album: 'Catalog album',
      durationMs: 1000,
    );
    final read = SongDelta.compute(
      canonical: canonical,
      song: _song(_kept),
    ).applyTo(canonical: canonical, librarySongId: 'x1');
    expect(read.album, 'Catalog album');
    expect(read.durationMs, 1000);
    expect(read.isrc, _kept['isrc']);
  });

  test('importing into a song that has only a title fills every field', () {
    _expectFull(
      const SongMergeResolver()
          .mergeImport(_song({'title': 'Full song'}), _song(_kept))
          .copyWith(isFromMusicBrainz: true),
    );
  });

  test('merging duplicates keeps what only a removed copy has', () {
    final keeper = _song({'title': 'Full song'});
    final copy = _song(_kept).copyWith(id: 'copy');
    final merged = const SongMergeResolver()
        .mergeCluster(
          [keeper, copy],
          keeper: keeper,
          picks: const {
            ClusterField.originalKey: 1,
            ClusterField.originalBpm: 1,
            ClusterField.ourKey: 1,
            ClusterField.ourBpm: 1,
            ClusterField.notes: 1,
            ClusterField.artist: 1,
            ClusterField.arrangement: 1,
          },
        )
        .copyWith(isFromMusicBrainz: true);
    _expectFull(merged);
  });

  test('the document and the AI prompt state the same fields and limits', () {
    final limits = _table['limits'] as Map<String, dynamic>;
    expect(limits['bpm'], [
      MetronomeTempoRange.minimum,
      MetronomeTempoRange.maximum,
    ]);
    expect(limits['beats'], [1, maxBeatCells]);
    final document = File('SONG_JSON_SCHEMA.md').readAsStringSync();
    final table = document
        .split('\n')
        .where((line) => line.startsWith('|'))
        .join('\n');
    for (final field in _kept.keys) {
      expect(table, contains('`$field`'), reason: field);
    }
    const bpm = '${MetronomeTempoRange.minimum}–${MetronomeTempoRange.maximum}';
    expect(document, contains(bpm));
    expect(document, contains('1–$maxBeatCells'));
    expect(songImportPrompt(), contains(bpm));
  });
}
