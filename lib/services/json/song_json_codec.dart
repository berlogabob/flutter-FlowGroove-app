import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../models/beat_mode.dart';
import '../../models/link.dart';
import '../../models/metronome_tempo_range.dart';
import '../../models/section.dart';
import '../../models/song.dart';
import '../../utils/user_message.dart';
import '../csv/song_csv_parser.dart' show SongParseResult;
import '../csv/song_csv_schema.dart' show SongCsvValidation;

/// FlowGroove **Song JSON v1** — the stable, documented import/export format that
/// AI prompt templates (#73) and the MCP endpoint (#74) write against.
///
/// Schema: `SONG_JSON_SCHEMA.md`, fields: `song_fields.json` (repo root). Envelope:
/// `{ "schemaVersion": 1, "songs": [ {song}, ... ] }`. [parse] also accepts a bare
/// song array or a single song object for convenience.
class SongJsonCodec {
  const SongJsonCodec();

  static const int schemaVersion = 1;
  static const _uuid = Uuid();

  static const _knownSongKeys = {
    'id',
    'title',
    'artist',
    'originalKey',
    'ourKey',
    'originalBPM',
    'ourBPM',
    'capo',
    'notes',
    'tags',
    'spotifyUrl',
    'links',
    'sections',
    'spotifyId',
    'musicbrainzId',
    'isrc',
    'album',
    'durationMs',
    'accentBeats',
    'regularBeats',
    'beatModes',
    'deezerId',
    'defaultTuningPresetId',
    'variantType',
    'variantOf',
  };

  // ---- Export ----

  String exportToString(List<Song> songs) {
    final map = {
      'schemaVersion': schemaVersion,
      'songs': songs.map(_songToMap).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  String exportSong(Song song) => exportToString([song]);

  Map<String, dynamic> _songToMap(Song s) => {
    'title': s.title,
    'artist': s.artist,
    if (s.originalKey != null) 'originalKey': s.originalKey,
    if (s.ourKey != null) 'ourKey': s.ourKey,
    if (s.originalBPM != null) 'originalBPM': s.originalBPM,
    if (s.ourBPM != null) 'ourBPM': s.ourBPM,
    if (s.capo != null) 'capo': s.capo,
    if (s.notes != null && s.notes!.isNotEmpty) 'notes': s.notes,
    if (s.tags.isNotEmpty) 'tags': s.tags,
    if (s.spotifyUrl != null) 'spotifyUrl': s.spotifyUrl,
    if (s.links.isNotEmpty) 'links': s.links.map((l) => l.toJson()).toList(),
    if (s.sections.isNotEmpty)
      'sections': s.sections.map((x) => x.toJson()).toList(),
    if (s.spotifyId != null) 'spotifyId': s.spotifyId,
    if (s.musicbrainzId != null) 'musicbrainzId': s.musicbrainzId,
    if (s.isrc != null) 'isrc': s.isrc,
    if (s.album != null) 'album': s.album,
    if (s.durationMs != null) 'durationMs': s.durationMs,
    'accentBeats': s.accentBeats,
    'regularBeats': s.regularBeats,
    if (s.beatModes.isNotEmpty) 'beatModes': beatModesToJson(s.beatModes),
    if (s.deezerId != null) 'deezerId': s.deezerId,
    if (s.defaultTuningPresetId != null)
      'defaultTuningPresetId': s.defaultTuningPresetId,
    if (s.variantType != null) 'variantType': s.variantType,
    if (s.variantOf != null) 'variantOf': s.variantOf,
  };

  // ---- Import ----

  SongParseResult parse(String jsonStr) {
    final errors = <String>[];
    final warnings = <String>[];

    dynamic decoded;
    try {
      decoded = json.decode(jsonStr);
    } catch (e, stack) {
      return SongParseResult(
        successful: const [],
        errors: [userMessage(e, what: 'Invalid JSON.', stackTrace: stack)],
      );
    }

    final List<dynamic> rawSongs;
    if (decoded is Map<String, dynamic>) {
      final v = decoded['schemaVersion'];
      if (v != null && v != schemaVersion) {
        warnings.add(
          'Unknown schemaVersion "$v" (expected $schemaVersion); '
          'attempting a best-effort import.',
        );
      }
      if (decoded['songs'] is List) {
        rawSongs = decoded['songs'] as List;
      } else if (decoded.containsKey('title')) {
        rawSongs = [decoded]; // a single bare song object
      } else {
        return SongParseResult(
          successful: const [],
          errors: ['Expected a "songs" array or a single song object.'],
          warnings: warnings,
        );
      }
    } else if (decoded is List) {
      rawSongs = decoded;
    } else {
      return SongParseResult(
        successful: const [],
        errors: ['Top-level JSON must be an object or an array.'],
      );
    }

    final songs = <Song>[];
    for (var i = 0; i < rawSongs.length; i++) {
      final raw = rawSongs[i];
      if (raw is! Map<String, dynamic>) {
        errors.add('Song #${i + 1}: expected an object.');
        continue;
      }
      final song = _songFromMap(raw, i + 1, errors, warnings);
      if (song != null) songs.add(song);
    }
    return SongParseResult(
      successful: songs,
      errors: errors,
      warnings: warnings,
    );
  }

  Song? _songFromMap(
    Map<String, dynamic> m,
    int idx,
    List<String> errors,
    List<String> warnings,
  ) {
    final rawTitle = m['title'];
    if (rawTitle != null && rawTitle is! String) {
      errors.add('Song #$idx: "title" must be text, not $rawTitle.');
      return null;
    }
    final title = (rawTitle as String?)?.trim() ?? '';
    if (title.isEmpty) {
      errors.add('Song #$idx: "title" is required.');
      return null;
    }
    void error(String message) =>
        errors.add('Song #$idx ("$title"): $message.');

    final unknown = m.keys.where((k) => !_knownSongKeys.contains(k)).toList();
    if (unknown.isNotEmpty) {
      warnings.add(
        'Song #$idx ("$title"): ignored unknown field(s): '
        '${unknown.join(', ')}.',
      );
    }

    // The value when it has the type [T]; another type is an error.
    T? read<T>(String field, String expected) {
      final v = m[field];
      if (v is T?) return v;
      error('invalid $field "$v" (expected $expected)');
      return null;
    }

    String? text(String field) => read<String>(field, 'text');
    List<dynamic>? list(String field) => read<List<dynamic>>(field, 'a list');

    int? whole(String field, int min, int max) {
      final v = m[field];
      if (v == null) return null;
      final n = _wholeNumber(v);
      if (n != null && n >= min && n <= max) return n;
      error('invalid $field "$v" (expected $min-$max)');
      return null;
    }

    int? bpm(String field) =>
        whole(field, MetronomeTempoRange.minimum, MetronomeTempoRange.maximum);

    String? key(String field) {
      final v = m[field]?.toString();
      if (SongCsvValidation.isValidKey(v)) return v;
      error('invalid $field "$v" (expected like C, G#, Am, Bbm)');
      return null;
    }

    final spotifyUrl = text('spotifyUrl');
    if (!SongCsvValidation.isValidUrl(spotifyUrl)) {
      error('invalid spotifyUrl "$spotifyUrl"');
    }
    final durationMs = _wholeNumber(m['durationMs']);
    if (m['durationMs'] != null && durationMs == null) {
      error('invalid durationMs "${m['durationMs']}" (expected a number)');
    }
    final beatModes = m['beatModes'];
    if (beatModes != null && beatModes is! Map && beatModes is! List) {
      error('invalid beatModes "$beatModes" (expected a pattern)');
    }
    final musicbrainzId = text('musicbrainzId');

    final now = DateTime.now();
    return Song(
      id: _uuid.v4(),
      title: title,
      artist: text('artist')?.trim() ?? '',
      createdAt: now,
      updatedAt: now,
      originalKey: key('originalKey'),
      ourKey: key('ourKey'),
      originalBPM: bpm('originalBPM'),
      ourBPM: bpm('ourBPM'),
      capo: capoOrNull(whole('capo', 0, maxCapoFret)),
      notes: text('notes'),
      tags: list('tags')?.whereType<String>().toList() ?? const [],
      spotifyUrl: spotifyUrl,
      links: _links(list('links'), error),
      sections: _sections(list('sections')),
      spotifyId: text('spotifyId'),
      musicbrainzId: musicbrainzId,
      isFromMusicBrainz: musicbrainzId != null,
      isrc: text('isrc'),
      album: text('album'),
      // Older songs can hold a length of 0, which means "not known".
      durationMs: (durationMs ?? 0) > 0 ? durationMs : null,
      accentBeats: whole('accentBeats', 1, maxBeatCells) ?? 4,
      regularBeats: whole('regularBeats', 1, maxBeatCells) ?? 1,
      beatModes: beatModesFromJson(beatModes),
      deezerId: text('deezerId'),
      defaultTuningPresetId: text('defaultTuningPresetId'),
      variantType: text('variantType'),
      variantOf: text('variantOf'),
    );
  }

  /// A number, also one written as text, rounded; null for anything else.
  static int? _wholeNumber(Object? v) {
    final n = v is String ? num.tryParse(v.trim()) : v;
    return n is num && n.isFinite ? n.round() : null;
  }

  static String? _textOrNull(Object? v) => v is String ? v : null;

  List<Link> _links(List<dynamic>? v, void Function(String) error) {
    final links = <Link>[];
    for (final e in v ?? const <dynamic>[]) {
      if (e is! Map<String, dynamic>) continue;
      final url = _textOrNull(e['url']) ?? '';
      if (url.isEmpty) continue;
      if (!SongCsvValidation.isValidUrl(url)) {
        error('invalid link url "$url"');
        continue;
      }
      links.add(
        Link(
          type: _textOrNull(e['type']) ?? Link.typeOther,
          url: url,
          title: _textOrNull(e['title']),
        ),
      );
    }
    return links;
  }

  List<Section> _sections(List<dynamic>? v) {
    final sections = <Section>[];
    for (final e in v ?? const <dynamic>[]) {
      if (e is! Map<String, dynamic>) continue;
      final name = _textOrNull(e['name'])?.trim() ?? '';
      sections.add(
        Section(
          id: _textOrNull(e['id']) ?? _uuid.v4(),
          name: name.isEmpty ? 'Section' : name,
          notes: _textOrNull(e['notes']) ?? '',
          duration: _wholeNumber(e['duration']) ?? 1,
          colorValue: _wholeNumber(e['colorValue']),
          chordChart: _textOrNull(e['chordChart']),
        ),
      );
    }
    return sections;
  }
}
