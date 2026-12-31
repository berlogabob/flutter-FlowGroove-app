import 'package:equatable/equatable.dart';

import 'beat_mode.dart';
import 'canonical_song.dart';
import 'link.dart';
import 'section.dart';
import 'song.dart';

/// Allowed owner-specific fields for linked song customizations.
class SongDeltaField {
  static const ourKey = 'ourKey';
  static const ourBPM = 'ourBPM';
  static const capo = 'capo';
  static const notes = 'notes';
  static const tags = 'tags';
  static const links = 'links';
  static const sections = 'sections';
  static const accentBeats = 'accentBeats';
  static const regularBeats = 'regularBeats';
  static const beatModes = 'beatModes';
  static const defaultTuningPresetId = 'defaultTuningPresetId';
  static const title = 'title';
  static const artist = 'artist';
  static const originalKey = 'originalKey';
  static const originalBPM = 'originalBPM';
  static const spotifyUrl = 'spotifyUrl';
  static const deezerId = 'deezerId';
  static const variantType = 'variantType';
  static const variantOf = 'variantOf';
  static const album = 'album';
  static const durationMs = 'durationMs';
  static const isrc = 'isrc';
  static const spotifyId = 'spotifyId';
  static const musicbrainzId = 'musicbrainzId';

  static const allowed = {
    title,
    artist,
    originalKey,
    originalBPM,
    spotifyUrl,
    deezerId,
    variantType,
    variantOf,
    ourKey,
    ourBPM,
    capo,
    notes,
    tags,
    links,
    sections,
    accentBeats,
    regularBeats,
    beatModes,
    defaultTuningPresetId,
    album,
    durationMs,
    isrc,
    spotifyId,
    musicbrainzId,
  };
}

/// Typed domain delta for user/band-specific song changes.
///
/// This is intentionally not a generic JSON Patch. It only permits fields the
/// app knows how to merge into a [Song] read model.
class SongDelta extends Equatable {
  SongDelta({Map<String, dynamic> values = const {}})
    : values = Map.unmodifiable(_sanitize(values));

  factory SongDelta.fromJson(Map<String, dynamic>? json) {
    return SongDelta(values: json ?? const {});
  }

  /// Builds a delta by comparing the editable song fields against canonical
  /// defaults.
  factory SongDelta.compute({
    required CanonicalSong canonical,
    required Song song,
  }) {
    final values = <String, dynamic>{};

    // A song read from a linked copy showed the catalog's value where the user
    // had none, so an empty one there means the user cleared it. On a song that
    // is only now being linked it means "not filled in": keep the catalog's.
    final wasLinked = song.libraryBaseRevision != null;
    void own(String field, Object? value, Object? catalogValue) {
      if (value == catalogValue) return;
      if ((value == null || value == '') && !wasLinked) return;
      values[field] = value;
    }

    own(SongDeltaField.title, song.title, canonical.title);
    own(SongDeltaField.artist, song.artist, canonical.artist);
    own(SongDeltaField.originalKey, song.originalKey, canonical.baseKey);
    own(SongDeltaField.originalBPM, song.originalBPM, canonical.baseBpm);
    // The catalog has no value for these.
    own(SongDeltaField.capo, song.capo, null);
    own(SongDeltaField.spotifyUrl, song.spotifyUrl, null);
    own(SongDeltaField.deezerId, song.deezerId, null);
    own(SongDeltaField.variantType, song.variantType, null);
    own(SongDeltaField.variantOf, song.variantOf, null);

    // Facts about the recording: the catalog decides them. What the song knows
    // and the catalog does not is kept with the song.
    void fill(String field, Object? value, Object? catalogValue) {
      if (catalogValue == null && value != null) values[field] = value;
    }

    fill(SongDeltaField.album, song.album, canonical.album);
    fill(SongDeltaField.durationMs, song.durationMs, canonical.durationMs);
    fill(SongDeltaField.isrc, song.isrc, canonical.isrc);
    fill(SongDeltaField.spotifyId, song.spotifyId, canonical.spotifyId);
    fill(
      SongDeltaField.musicbrainzId,
      song.musicbrainzId,
      canonical.musicBrainzId,
    );

    if (song.ourKey != canonical.baseKey) {
      values[SongDeltaField.ourKey] = song.ourKey;
    }
    if (song.ourBPM != canonical.baseBpm) {
      values[SongDeltaField.ourBPM] = song.ourBPM;
    }
    if ((song.notes ?? '').isNotEmpty) {
      values[SongDeltaField.notes] = song.notes;
    }
    if (song.tags.isNotEmpty) {
      values[SongDeltaField.tags] = song.tags;
    }
    if (!_jsonListEquals(
      _linksToJson(song.links),
      _linksToJson(canonical.baseLinks),
    )) {
      values[SongDeltaField.links] = song.links;
    }
    if (!_jsonListEquals(
      _sectionsToJson(song.sections),
      _sectionsToJson(canonical.baseSections),
    )) {
      values[SongDeltaField.sections] = song.sections;
    }
    if (song.accentBeats != canonical.baseAccentBeats) {
      values[SongDeltaField.accentBeats] = song.accentBeats;
    }
    if (song.regularBeats != canonical.baseRegularBeats) {
      values[SongDeltaField.regularBeats] = song.regularBeats;
    }
    if (!_jsonMapEquals(
      beatModesToJson(song.beatModes),
      beatModesToJson(canonical.baseBeatModes),
    )) {
      values[SongDeltaField.beatModes] = song.beatModes;
    }
    if ((song.defaultTuningPresetId ?? '').isNotEmpty) {
      values[SongDeltaField.defaultTuningPresetId] = song.defaultTuningPresetId;
    }

    return SongDelta(values: values);
  }
  final Map<String, dynamic> values;

  Map<String, dynamic> toJson() {
    return values.map((key, value) => MapEntry(key, _toJsonValue(value)));
  }

  bool has(String field) => values.containsKey(field);

  String? get ourKey => values[SongDeltaField.ourKey] as String?;
  int? get ourBPM => values[SongDeltaField.ourBPM] as int?;
  int? get capo => capoOrNull(values[SongDeltaField.capo] as num?);
  String? get notes => values[SongDeltaField.notes] as String?;

  List<String>? get tags {
    final raw = values[SongDeltaField.tags];
    if (raw == null) return null;
    return List<String>.from(raw as List);
  }

  List<Link>? get links {
    final raw = values[SongDeltaField.links];
    if (raw == null) return null;
    return List<Link>.from(raw as List);
  }

  List<Section>? get sections {
    final raw = values[SongDeltaField.sections];
    if (raw == null) return null;
    return List<Section>.from(raw as List);
  }

  int? get accentBeats => values[SongDeltaField.accentBeats] as int?;
  int? get regularBeats => values[SongDeltaField.regularBeats] as int?;

  List<List<BeatMode>>? get beatModes {
    final raw = values[SongDeltaField.beatModes];
    if (raw == null) return null;
    return (raw as List)
        .map((row) => List<BeatMode>.from(row as List))
        .toList();
  }

  String? get defaultTuningPresetId =>
      values[SongDeltaField.defaultTuningPresetId] as String?;
  String? get title => values[SongDeltaField.title] as String?;
  String? get artist => values[SongDeltaField.artist] as String?;
  String? get originalKey => values[SongDeltaField.originalKey] as String?;
  int? get originalBPM => (values[SongDeltaField.originalBPM] as num?)?.toInt();
  String? get spotifyUrl => values[SongDeltaField.spotifyUrl] as String?;
  String? get deezerId => values[SongDeltaField.deezerId] as String?;
  String? get variantType => values[SongDeltaField.variantType] as String?;
  String? get variantOf => values[SongDeltaField.variantOf] as String?;

  String? get album => values[SongDeltaField.album] as String?;
  int? get durationMs => (values[SongDeltaField.durationMs] as num?)?.toInt();
  String? get isrc => values[SongDeltaField.isrc] as String?;
  String? get spotifyId => values[SongDeltaField.spotifyId] as String?;
  String? get musicbrainzId => values[SongDeltaField.musicbrainzId] as String?;

  bool get isEmpty => values.isEmpty;
  bool get isNotEmpty => values.isNotEmpty;

  /// Applies this delta to a canonical song and returns the existing app read
  /// model. The library document id remains the user-facing song id.
  Song applyTo({
    required CanonicalSong canonical,
    required String librarySongId,
    String? bandId,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? originalOwnerId,
    String? originalSongId,
    String? contributedBy,
    bool isCopy = false,
    DateTime? contributedAt,
  }) {
    return Song(
      id: librarySongId,
      title: title ?? canonical.title,
      artist: artist ?? canonical.artist,
      originalKey: has(SongDeltaField.originalKey)
          ? originalKey
          : canonical.baseKey,
      originalBPM: has(SongDeltaField.originalBPM)
          ? originalBPM
          : canonical.baseBpm,
      spotifyUrl: spotifyUrl,
      deezerId: deezerId,
      variantType: variantType,
      variantOf: variantOf,
      ourKey: has(SongDeltaField.ourKey) ? ourKey : canonical.baseKey,
      ourBPM: has(SongDeltaField.ourBPM) ? ourBPM : canonical.baseBpm,
      capo: capo,
      links: links ?? canonical.baseLinks,
      notes: has(SongDeltaField.notes) ? notes : null,
      defaultTuningPresetId: has(SongDeltaField.defaultTuningPresetId)
          ? defaultTuningPresetId
          : null,
      tags: tags ?? const [],
      bandId: bandId,
      createdAt: createdAt ?? canonical.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
      originalOwnerId: originalOwnerId,
      originalSongId: originalSongId,
      contributedBy: contributedBy,
      isCopy: isCopy,
      contributedAt: contributedAt,
      accentBeats: accentBeats ?? canonical.baseAccentBeats,
      regularBeats: regularBeats ?? canonical.baseRegularBeats,
      beatModes: beatModes ?? canonical.baseBeatModes,
      sections: sections ?? canonical.baseSections,
      spotifyId: canonical.spotifyId ?? spotifyId,
      musicbrainzId: canonical.musicBrainzId ?? musicbrainzId,
      isrc: canonical.isrc ?? isrc,
      normalizedTitle: canonical.normalizedTitle,
      normalizedArtist: canonical.normalizedArtist,
      durationMs: canonical.durationMs ?? durationMs,
      album: canonical.album ?? album,
      canonicalSongId: canonical.id,
      isFromMusicBrainz: canonical.hasMusicBrainzData || musicbrainzId != null,
    );
  }

  @override
  List<Object?> get props => [values];
}

Map<String, dynamic> _sanitize(Map<String, dynamic> input) {
  final result = <String, dynamic>{};
  for (final entry in input.entries) {
    if (!SongDeltaField.allowed.contains(entry.key)) continue;
    result[entry.key] = _normalizeValue(entry.key, entry.value);
  }
  return result;
}

dynamic _normalizeValue(String field, dynamic value) {
  switch (field) {
    case SongDeltaField.tags:
      if (value == null) return null;
      return List<String>.from(value as List);
    case SongDeltaField.links:
      if (value == null) return null;
      if (value is List<Link>) return value;
      return (value as List)
          .whereType<Map<dynamic, dynamic>>()
          .map((item) => Link.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    case SongDeltaField.sections:
      if (value == null) return null;
      if (value is List<Section>) return value;
      return sectionsFromJsonList((value as List).whereType());
    case SongDeltaField.beatModes:
      return beatModesFromJson(value);
    default:
      return value;
  }
}

dynamic _toJsonValue(dynamic value) {
  if (value is List<Link>) return _linksToJson(value);
  if (value is List<Section>) return _sectionsToJson(value);
  if (value is List<List<BeatMode>>) return beatModesToJson(value);
  return value;
}

List<Map<String, dynamic>> _linksToJson(List<Link> links) {
  return links.map((link) => link.toJson()).toList();
}

List<Map<String, dynamic>> _sectionsToJson(List<Section> sections) {
  return sections.map((section) => section.toJson()).toList();
}

bool _jsonListEquals(
  List<Map<String, dynamic>> a,
  List<Map<String, dynamic>> b,
) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!_jsonMapEquals(a[i], b[i])) return false;
  }
  return true;
}

bool _jsonMapEquals(Map<String, dynamic> a, Map<String, dynamic> b) {
  if (a.length != b.length) return false;
  for (final key in a.keys) {
    if (!b.containsKey(key)) return false;
    if (a[key] != b[key]) return false;
  }
  return true;
}
