/// CSV schema definition for song import/export.
///
/// This file defines the standardized CSV format for importing and exporting songs,
/// designed to be compatible with Google Sheets and human-readable.
///
/// Schema follows the pattern:
/// - Core fields: title, artist, keys, BPMs, etc.
/// - Keys are split into components: base, accidental, scale
/// - Sections: section_{n}_{field} (10 column sets, more when a song has more)
/// - Links: link_{n}_{field} (5 column sets, more when a song has more)
/// - Beat modes: single compact field (metronomePattern)
/// - Tags: comma-separated string
library;

import 'dart:math';

import '../../models/metronome_tempo_range.dart';

class SongCsvSchema {
  // Core fields (required)
  static const String title = 'title';
  static const String artist = 'artist';

  static const Map<String, String> exportLabels = {
    title: 'Song Name',
    artist: 'Artist',
  };

  static const Map<String, String> _coreAliases = {
    'title': title,
    'song': title,
    'songname': title,
    'songtitle': title,
    'track': title,
    'trackname': title,
    'artist': artist,
    'artistname': artist,
    'performer': artist,
  };

  // Original Key components
  static const String originalKeyBase = 'originalKeyBase';
  static const String originalKeyAccidental = 'originalKeyAccidental';
  static const String originalKeyScale = 'originalKeyScale';

  // Our Key components
  static const String ourKeyBase = 'ourKeyBase';
  static const String ourKeyAccidental = 'ourKeyAccidental';
  static const String ourKeyScale = 'ourKeyScale';

  // Legacy single-field keys (for backward compatibility)
  static const String originalKey = 'originalKey';
  static const String ourKey = 'ourKey';

  static const String originalBPM = 'originalBPM';
  static const String ourBPM = 'ourBPM';
  static const String capo = 'capo';
  static const String spotifyUrl = 'spotifyUrl';
  static const String notes = 'notes';
  static const String bandId = 'bandId';
  static const String accentBeats = 'accentBeats';
  static const String regularBeats = 'regularBeats';

  // Tags (comma-separated)
  static const String tags = 'tags';

  // The recording, the tuner preset and the version
  static const String album = 'album';
  static const String durationMs = 'durationMs';
  static const String spotifyId = 'spotifyId';
  static const String musicbrainzId = 'musicbrainzId';
  static const String isrc = 'isrc';
  static const String deezerId = 'deezerId';
  static const String defaultTuningPresetId = 'defaultTuningPresetId';
  static const String variantType = 'variantType';
  static const String variantOf = 'variantOf';

  // Sections: at least this many are in every file
  static const int minSections = 10;
  static const List<String> sectionFields = [
    'name',
    'notes',
    'duration',
    'color',
    'chart', // ChordPro lyrics+chords for this section
  ];

  // Links: at least this many are in every file
  static const int minLinks = 5;
  static const List<String> linkFields = ['url', 'title', 'type'];

  // Beat modes - compact format (single field)
  // Format: "{{4,2},{[1,0,0,0],[1,0,0,0]}}" where:
  // - {4,2} = accentBeats, regularBeats
  // - [1,0,0,0] = first beat modes (1=accent, 0=normal, 2=silent, 3=rest)
  // - [1,0,0,0] = second beat modes, etc.
  static const String metronomePattern = 'metronomePattern';

  // Valid key bases
  static const List<String> keyBases = ['C', 'D', 'E', 'F', 'G', 'A', 'B'];

  // Valid accidentals
  static const List<String> accidentals = ['', '#', 'b'];

  // Valid scales
  static const List<String> scales = ['major', 'minor'];

  // All header names
  static const List<String> allHeaders = [
    title,
    artist,
    originalKeyBase,
    originalKeyAccidental,
    originalKeyScale,
    ourKeyBase,
    ourKeyAccidental,
    ourKeyScale,
    originalBPM,
    ourBPM,
    capo,
    spotifyUrl,
    notes,
    bandId,
    accentBeats,
    regularBeats,
    metronomePattern,
    tags,
    album,
    durationMs,
    spotifyId,
    musicbrainzId,
    isrc,
    deezerId,
    defaultTuningPresetId,
    variantType,
    variantOf,
    // Section headers will be generated dynamically
    // Link headers will be generated dynamically
  ];

  /// All headers for songs with up to [sections] sections and [links] links.
  static List<String> getAllHeaders({int sections = 0, int links = 0}) => [
    ...allHeaders,
    for (var i = 1; i <= max(sections, minSections); i++)
      for (final field in sectionFields) 'section_${i}_$field',
    for (var i = 1; i <= max(links, minLinks); i++)
      for (final field in linkFields) 'link_${i}_$field',
  ];

  static String getExportHeader(String canonicalHeader) =>
      exportLabels[canonicalHeader] ?? canonicalHeader;

  /// Resolve human-readable and legacy headers to their canonical field name.
  static String? resolveHeader(String header) {
    final normalized = _normalizeHeader(header);
    if (normalized.isEmpty) return null;

    final alias = _coreAliases[normalized];
    if (alias != null) return alias;

    for (final canonical in <String>[...allHeaders, originalKey, ourKey]) {
      if (_normalizeHeader(canonical) == normalized) return canonical;
    }

    final numbered = RegExp(r'^(section|link)([1-9]\d{0,2})([a-z]+)$')
        .firstMatch(normalized);
    if (numbered != null) {
      final group = numbered.group(1)!;
      final field = numbered.group(3)!;
      final fields = group == 'section' ? sectionFields : linkFields;
      if (fields.contains(field)) return '${group}_${numbered.group(2)}_$field';
    }

    final beatMode = RegExp(r'^beatmode(\d+)(\d+)$').firstMatch(normalized);
    if (beatMode != null) {
      return 'beatMode_${beatMode.group(1)}_${beatMode.group(2)}';
    }
    return null;
  }

  static String _normalizeHeader(String header) => header
      .replaceAll('\uFEFF', '')
      .trim()
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]'), '');

  // A spreadsheet runs a cell that starts with one of these as a formula; an
  // apostrophe in front keeps it text. Apostrophes before it are counted too,
  // so that a cell comes back exactly as it was.
  static final _formula = RegExp(r"^'*[=+\-@\t\r]");

  static String escapeCell(String cell) =>
      _formula.hasMatch(cell) ? "'$cell" : cell;

  static String unescapeCell(String cell) =>
      cell.startsWith("'") && _formula.hasMatch(cell)
      ? cell.substring(1)
      : cell;

  /// Encode beat modes to compact string format.
  /// Format: "{{4,2},{[1,0,0,0],[1,0,0,0]}}"
  static String encodeBeatModes(
    List<List<int>> beatModes,
    int accentBeats,
    int regularBeats,
  ) {
    if (beatModes.isEmpty) {
      return '';
    }

    final buffer = StringBuffer();
    buffer.write('{$accentBeats,$regularBeats},{');

    for (int i = 0; i < beatModes.length; i++) {
      if (i > 0) buffer.write(',');
      buffer.write('[');
      for (int j = 0; j < beatModes[i].length; j++) {
        if (j > 0) buffer.write(',');
        buffer.write(beatModes[i][j]);
      }
      buffer.write(']');
    }

    buffer.write('}');
    return buffer.toString();
  }

  /// Decode beat modes from compact string format.
  /// Format: "{{4,2},{[1,0,0,0],[1,0,0,0]}}"
  static Map<String, dynamic>? decodeBeatModes(String? pattern) {
    if (pattern == null || pattern.isEmpty) {
      return null;
    }

    try {
      // Parse: {{4,2},{[1,0,0,0],[1,0,0,0]}}
      final outerMatch = RegExp(r'\{(\d+),(\d+)\},\{(.+)\}')
          .firstMatch(pattern);
      if (outerMatch == null) return null;

      final accentBeats = int.parse(outerMatch.group(1)!);
      final regularBeats = int.parse(outerMatch.group(2)!);
      final rowsStr = outerMatch.group(3)!;

      final beatModes = <List<int>>[];

      // Parse each row: [1,0,0,0],[1,0,0,0]
      final rowMatches = RegExp(r'\[([\d,]+)\]').allMatches(rowsStr);
      for (final match in rowMatches) {
        final values = match
            .group(1)!
            .split(',')
            .map((v) => int.parse(v.trim()))
            .toList();
        beatModes.add(values);
      }

      return {
        'accentBeats': accentBeats,
        'regularBeats': regularBeats,
        'beatModes': beatModes,
      };
    } catch (e) {
      return null;
    }
  }

  /// Get required headers (core fields that must be present)
  static const List<String> requiredHeaders = [title];

  /// Parse a key string (e.g., "C#m", "Bb") into components
  static Map<String, String?> parseKeyString(String? key) {
    if (key == null || key.isEmpty) {
      return {'base': null, 'accidental': null, 'scale': null};
    }

    final trimmedKey = key.trim();
    String? base;
    String? accidental;
    String? scale;

    // Extract base note (first character)
    if (trimmedKey.isNotEmpty) {
      base = trimmedKey[0].toUpperCase();
    }

    // Check for accidental (second character if # or b)
    if (key.length > 1 && (key[1] == '#' || key[1] == 'b')) {
      accidental = key[1];
    }

    // Check for scale (minor if ends with 'm')
    if (key.endsWith('m')) {
      scale = 'minor';
    } else {
      scale = 'major';
    }

    return {'base': base, 'accidental': accidental, 'scale': scale};
  }

  /// Build a key string from components
  static String buildKeyString({
    required String base,
    required String scale,
    String? accidental,
  }) {
    String result = base.toUpperCase();
    if (accidental != null && accidental.isNotEmpty) {
      result += accidental;
    }
    if (scale.toLowerCase() == 'minor') {
      result += 'm';
    }
    return result;
  }
}

/// Validation rules for CSV data
class SongCsvValidation {
  /// Validate BPM value (a whole number the metronome can play)
  static bool isValidBpm(Object? value) {
    if (value == null || value.toString().isEmpty) return true; // Optional
    final bpm = int.tryParse(value.toString());
    return bpm != null && MetronomeTempoRange.contains(bpm);
  }

  /// Validate key base (A-G)
  static bool isValidKeyBase(String? base) {
    if (base == null || base.isEmpty) return true;
    return SongCsvSchema.keyBases.contains(base.toUpperCase());
  }

  /// Validate accidental (empty, #, or b)
  static bool isValidAccidental(String? accidental) {
    if (accidental == null) return true;
    return SongCsvSchema.accidentals.contains(accidental);
  }

  /// Validate scale (major or minor)
  static bool isValidScale(String? scale) {
    if (scale == null || scale.isEmpty) return true;
    return SongCsvSchema.scales.contains(scale.toLowerCase());
  }

  /// Validate legacy key format (e.g., "C", "G#", "Am", "Bbm")
  static bool isValidKey(String? key) {
    if (key == null || key.isEmpty) return true; // Optional
    return RegExp(r'^[A-G][#b]?m?$').hasMatch(key);
  }

  /// Validate URL format
  static bool isValidUrl(String? url) {
    if (url == null || url.isEmpty) return true; // Optional
    try {
      Uri.parse(url);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Validate color format (ARGB hex: FF42A5F5 or #42A5F5)
  static bool isValidColor(String? color) {
    if (color == null || color.isEmpty) return true; // Optional
    return RegExp(r'^#?[A-Fa-f0-9]{6,8}$').hasMatch(color);
  }

  /// Validate beat mode value (accent, normal, silent, rest)
  static bool isValidBeatMode(String? mode) {
    if (mode == null || mode.isEmpty) return true; // Optional
    final validModes = {'accent', 'normal', 'silent', 'rest'};
    return validModes.contains(mode.toLowerCase());
  }

  /// Validate duration (positive number)
  static bool isValidDuration(Object? value) {
    if (value == null || value.toString().isEmpty) return true; // Optional
    final duration = double.tryParse(value.toString());
    return duration != null && duration > 0;
  }
}
