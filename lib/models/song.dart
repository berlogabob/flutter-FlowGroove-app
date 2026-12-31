import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:json_annotation/json_annotation.dart';

import 'beat_mode.dart';
import 'link.dart';
import 'section.dart';

part 'song.g.dart';

// Sentinel value to detect if a parameter was passed to copyWith
const Object _sentinel = _Sentinel();

class _Sentinel {
  const _Sentinel();
  @override
  String toString() => '_sentinel';
}

/// The highest fret the app offers for a capo.
const maxCapoFret = 12;

/// [fret] when a capo can sit there, else null: no capo.
int? capoOrNull(num? fret) =>
    fret != null && fret >= 1 && fret <= maxCapoFret ? fret.toInt() : null;

@JsonSerializable()
class Song {
  Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.createdAt,
    required this.updatedAt,
    this.originalKey,
    this.originalBPM,
    this.ourKey,
    this.ourBPM,
    this.capo,
    this.links = const [],
    this.notes,
    this.tags = const [],
    this.bandId,
    this.spotifyUrl,
    this.defaultTuningPresetId,
    this.originalOwnerId,
    this.originalSongId,
    this.contributedBy,
    this.isCopy = false,
    this.contributedAt,
    this.accentBeats = 4,
    this.regularBeats = 1,
    this.beatModes = const [],
    this.sections = const [],
    this.spotifyId,
    this.musicbrainzId,
    this.isrc,
    this.deezerId,
    this.normalizedTitle,
    this.normalizedArtist,
    this.titleSoundex,
    this.artistSoundex,
    this.durationMs,
    this.album,
    this.variantType,
    this.variantOf,
    this.canonicalSongId,
    this.libraryBaseRevision,
    this.latestCommitId,
    this.isFromMusicBrainz = false,
  });

  factory Song.fromJson(Map<String, dynamic> json) => _$SongFromJson(json);
  @JsonKey(defaultValue: '')
  final String id;
  @JsonKey(defaultValue: '')
  final String title;
  @JsonKey(defaultValue: '')
  final String artist;
  final String? originalKey;
  final int? originalBPM;
  final String? ourKey;
  final int? ourBPM;

  /// The fret the capo sits on; null without one. The chords stay as written.
  @JsonKey(fromJson: _capoFromJson)
  final int? capo;
  @JsonKey(defaultValue: [], fromJson: _linksFromJson, toJson: _linksToJson)
  final List<Link> links;
  final String? notes;
  @JsonKey(defaultValue: [])
  final List<String> tags;
  final String? bandId;
  final String? spotifyUrl;
  final String? defaultTuningPresetId;
  @JsonKey(fromJson: _parseDateTime, toJson: _dateTimeToJson)
  final DateTime createdAt;
  @JsonKey(fromJson: _parseDateTime, toJson: _dateTimeToJson)
  final DateTime updatedAt;

  // NEW: Sharing fields for copying songs from personal banks to band banks
  final String? originalOwnerId; // User who created original song
  final String?
  originalSongId; // ID of the original personal song (for comparison)
  final String? contributedBy; // User who added to band
  @JsonKey(defaultValue: false)
  final bool isCopy; // True if this is a band's copy
  @JsonKey(fromJson: _parseNullableDateTime, toJson: _dateTimeToJson)
  final DateTime? contributedAt; // When added to band

  // Metronome settings
  @JsonKey(defaultValue: 4)
  final int accentBeats; // Beats per measure (top row, first number)
  @JsonKey(defaultValue: 1)
  final int regularBeats; // Subdivisions per beat (bottom row)
  @JsonKey(
    defaultValue: [],
    fromJson: beatModesFromJson,
    toJson: beatModesToJson,
  )
  final List<List<BeatMode>> beatModes; // 2D: beats × subdivisions (independent modes)

  /// Song structure sections.
  @JsonKey(
    defaultValue: [],
    fromJson: _sectionsFromJson,
    toJson: _sectionsToJson,
  )
  final List<Section> sections;

  // ============================================================
  // MATCHING & EXTERNAL IDS (for song deduplication and APIs)
  // ============================================================

  /// External IDs for cross-referencing with music databases
  final String? spotifyId; // Spotify track ID
  final String? musicbrainzId; // MusicBrainz recording ID
  final String? isrc; // International Standard Recording Code
  final String? deezerId; // Deezer track ID

  /// Cached normalized fields for faster search
  final String? normalizedTitle; // Normalized title for matching
  final String? normalizedArtist; // Normalized artist for matching

  /// Phonetic codes for sound-alike matching
  final String? titleSoundex; // Soundex code for title
  final String? artistSoundex; // Soundex code for artist

  /// Duration in milliseconds (for matching)
  final int? durationMs;

  /// Album name (for matching)
  final String? album;

  /// Song variant information
  final String? variantType; // 'original', 'live', 'acoustic', 'remix', etc.
  final String? variantOf; // ID of original song if this is a variant

  /// Link to canonical song (global song database)
  final String? canonicalSongId;

  /// V2 library metadata used to detect stale linked-song writes.
  final int? libraryBaseRevision;
  final String? latestCommitId;

  /// Whether this song data came from MusicBrainz
  @JsonKey(defaultValue: false)
  final bool isFromMusicBrainz;

  Song copyWith({
    String? id,
    String? title,
    String? artist,
    Object? originalKey = _sentinel,
    Object? originalBPM = _sentinel,
    Object? ourKey = _sentinel,
    Object? ourBPM = _sentinel,
    Object? capo = _sentinel,
    List<Link>? links,
    Object? notes = _sentinel,
    List<String>? tags,
    Object? bandId = _sentinel,
    Object? spotifyUrl = _sentinel,
    Object? defaultTuningPresetId = _sentinel,
    DateTime? createdAt,
    DateTime? updatedAt,
    Object? originalOwnerId = _sentinel,
    Object? originalSongId = _sentinel,
    Object? contributedBy = _sentinel,
    Object? isCopy = _sentinel,
    Object? contributedAt = _sentinel,
    int? accentBeats,
    int? regularBeats,
    List<List<BeatMode>>? beatModes,
    List<Section>? sections,
    Object? spotifyId = _sentinel,
    Object? musicbrainzId = _sentinel,
    Object? isrc = _sentinel,
    Object? deezerId = _sentinel,
    Object? normalizedTitle = _sentinel,
    Object? normalizedArtist = _sentinel,
    Object? titleSoundex = _sentinel,
    Object? artistSoundex = _sentinel,
    Object? durationMs = _sentinel,
    Object? album = _sentinel,
    Object? variantType = _sentinel,
    Object? variantOf = _sentinel,
    Object? canonicalSongId = _sentinel,
    Object? libraryBaseRevision = _sentinel,
    Object? latestCommitId = _sentinel,
    Object? isFromMusicBrainz = _sentinel,
  }) {
    return Song(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      originalKey: originalKey == _sentinel
          ? this.originalKey
          : originalKey as String?,
      originalBPM: originalBPM == _sentinel
          ? this.originalBPM
          : originalBPM as int?,
      ourKey: ourKey == _sentinel ? this.ourKey : ourKey as String?,
      ourBPM: ourBPM == _sentinel ? this.ourBPM : ourBPM as int?,
      capo: capo == _sentinel ? this.capo : capo as int?,
      links: links ?? this.links,
      notes: notes == _sentinel ? this.notes : notes as String?,
      tags: tags ?? this.tags,
      bandId: bandId == _sentinel ? this.bandId : bandId as String?,
      spotifyUrl: spotifyUrl == _sentinel
          ? this.spotifyUrl
          : spotifyUrl as String?,
      defaultTuningPresetId: defaultTuningPresetId == _sentinel
          ? this.defaultTuningPresetId
          : defaultTuningPresetId as String?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      originalOwnerId: originalOwnerId == _sentinel
          ? this.originalOwnerId
          : originalOwnerId as String?,
      originalSongId: originalSongId == _sentinel
          ? this.originalSongId
          : originalSongId as String?,
      contributedBy: contributedBy == _sentinel
          ? this.contributedBy
          : contributedBy as String?,
      isCopy: isCopy == _sentinel ? this.isCopy : isCopy! as bool,
      contributedAt: contributedAt == _sentinel
          ? this.contributedAt
          : contributedAt as DateTime?,
      accentBeats: accentBeats ?? this.accentBeats,
      regularBeats: regularBeats ?? this.regularBeats,
      beatModes: beatModes ?? this.beatModes,
      sections: sections ?? this.sections,
      spotifyId: spotifyId == _sentinel ? this.spotifyId : spotifyId as String?,
      musicbrainzId: musicbrainzId == _sentinel
          ? this.musicbrainzId
          : musicbrainzId as String?,
      isrc: isrc == _sentinel ? this.isrc : isrc as String?,
      deezerId: deezerId == _sentinel ? this.deezerId : deezerId as String?,
      normalizedTitle: normalizedTitle == _sentinel
          ? this.normalizedTitle
          : normalizedTitle as String?,
      normalizedArtist: normalizedArtist == _sentinel
          ? this.normalizedArtist
          : normalizedArtist as String?,
      titleSoundex: titleSoundex == _sentinel
          ? this.titleSoundex
          : titleSoundex as String?,
      artistSoundex: artistSoundex == _sentinel
          ? this.artistSoundex
          : artistSoundex as String?,
      durationMs: durationMs == _sentinel
          ? this.durationMs
          : durationMs as int?,
      album: album == _sentinel ? this.album : album as String?,
      variantType: variantType == _sentinel
          ? this.variantType
          : variantType as String?,
      variantOf: variantOf == _sentinel ? this.variantOf : variantOf as String?,
      canonicalSongId: canonicalSongId == _sentinel
          ? this.canonicalSongId
          : canonicalSongId as String?,
      libraryBaseRevision: libraryBaseRevision == _sentinel
          ? this.libraryBaseRevision
          : libraryBaseRevision as int?,
      latestCommitId: latestCommitId == _sentinel
          ? this.latestCommitId
          : latestCommitId as String?,
      isFromMusicBrainz: isFromMusicBrainz == _sentinel
          ? this.isFromMusicBrainz
          : isFromMusicBrainz! as bool,
    );
  }

  Map<String, dynamic> toJson() => _$SongToJson(this);

  /// True when any section has chords or notes worth showing on a sheet.
  bool get hasSheetContent => sections.any(
    (s) =>
        (s.chordChart != null && s.chordChart!.trim().isNotEmpty) ||
        s.notes.trim().isNotEmpty,
  );
}

DateTime _parseDateTime(dynamic value) {
  if (value == null) return DateTime.now();
  if (value is DateTime) return value;
  if (value is Timestamp) return value.toDate();
  return DateTime.parse(value as String);
}

DateTime? _parseNullableDateTime(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is Timestamp) return value.toDate();
  return DateTime.parse(value as String);
}

int? _capoFromJson(dynamic value) => capoOrNull(value is num ? value : null);

String? _dateTimeToJson(DateTime? value) => value?.toIso8601String();

List<Link> _linksFromJson(dynamic value) {
  if (value == null) return [];
  if (value is List<Link>) return value;
  return (value as List<dynamic>)
      .map((e) => Link.fromJson(e as Map<String, dynamic>))
      .toList();
}

List<Map<String, dynamic>> _linksToJson(List<Link> links) {
  return links.map((l) => l.toJson()).toList();
}

List<Section> _sectionsFromJson(dynamic value) {
  if (value == null) return [];
  if (value is List<Section>) return value;
  return sectionsFromJsonList((value as List<dynamic>).cast());
}

List<Map<String, dynamic>> _sectionsToJson(List<Section> sections) {
  return sections.map((s) => s.toJson()).toList();
}
