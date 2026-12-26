import 'dart:math';

/// Beat mode for individual beat customization
enum BeatMode {
  normal, // Default (normal sound)
  accent, // Plays the dedicated accent (cyan) pitch
  silent, // No sound, visual only
}

extension BeatModeExtension on BeatMode {
  /// Get next mode in cycle (normal → accent → silent → normal)
  BeatMode next() {
    switch (this) {
      case BeatMode.normal:
        return BeatMode.accent;
      case BeatMode.accent:
        return BeatMode.silent;
      case BeatMode.silent:
        return BeatMode.normal;
    }
  }
}

/// Single source of truth for the pitch of one metronome cell.
///
/// The metronome exposes three independent pitch tiers, all resolved here so
/// every playback path (PCM timeline, native Android, and the sample-accurate
/// `PcmClickRenderer` engine) agrees on the frequency for a given cell:
///
///  - [primaryFrequency]: the main beat — the first subdivision of each beat
///    (the "downbeat"). Used only when [accentEnabled] is true.
///  - [subdivisionFrequency]: every other subdivision in the beat.
///  - [accentFrequency]: cells explicitly marked [BeatMode.accent] in the beat
///    map (rendered cyan in the UI). Takes precedence over position.
double resolveClickFrequency({
  required BeatMode mode,
  required bool isMainBeat,
  required bool accentEnabled,
  required double primaryFrequency,
  required double subdivisionFrequency,
  required double accentFrequency,
}) {
  if (mode == BeatMode.accent) return accentFrequency;
  if (isMainBeat && accentEnabled) return primaryFrequency;
  return subdivisionFrequency;
}

/// Relative gain of one metronome cell, mirroring [resolveClickFrequency]'s
/// tiers: cells on the subdivision pitch tier carry [subdivisionGain], the
/// main-beat and marked-accent tiers stay at 1.0. Subdivisions default an
/// octave below the main beat (800 vs 1600 Hz) and read far quieter on small
/// speakers at equal amplitude.
double resolveClickGain({
  required BeatMode mode,
  required bool isMainBeat,
  required bool accentEnabled,
  required double subdivisionGain,
}) {
  if (mode == BeatMode.accent) return 1;
  if (isMainBeat && accentEnabled) return 1;
  return subdivisionGain;
}

/// Most beats in a bar, and subdivisions in a beat, that a song can hold. The
/// metronome plays up to 12; stored songs may have more.
const int maxBeatCells = 64;

/// Reads a stored beat pattern: a map of "beat-subdivision" to mode name, or
/// the older rows of names. Map keys outside [maxBeatCells] are damaged and
/// left out.
List<List<BeatMode>> beatModesFromJson(dynamic value) {
  if (value is List<List<BeatMode>>) return value;
  BeatMode mode(Object? raw) => raw is BeatMode
      ? raw
      : BeatMode.values.firstWhere(
          (mode) => mode.name == raw,
          orElse: () => BeatMode.normal,
        );
  if (value is List) {
    return [
      for (final row in value) [if (row is List) ...row.map(mode)],
    ];
  }
  if (value is! Map) return [];

  final cells = <(int, int), BeatMode>{};
  var beats = 0;
  var subdivisions = 0;
  value.forEach((key, raw) {
    final parts = key.toString().split('-');
    if (parts.length != 2) return;
    final beat = int.tryParse(parts[0]);
    final subdivision = int.tryParse(parts[1]);
    if (beat == null || beat < 0 || beat >= maxBeatCells) return;
    if (subdivision == null || subdivision < 0 || subdivision >= maxBeatCells) {
      return;
    }
    cells[(beat, subdivision)] = mode(raw);
    beats = max(beats, beat + 1);
    subdivisions = max(subdivisions, subdivision + 1);
  });
  return [
    for (var i = 0; i < beats; i++)
      [for (var j = 0; j < subdivisions; j++) cells[(i, j)] ?? BeatMode.normal],
  ];
}

Map<String, String> beatModesToJson(List<List<BeatMode>> value) => {
  for (final (i, row) in value.indexed)
    for (final (j, mode) in row.indexed) '$i-$j': mode.name,
};
