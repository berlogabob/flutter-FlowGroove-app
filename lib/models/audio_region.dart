/// Practice regions on a song audio file: Reaper-style named time ranges
/// (Intro, Verse, Chorus…) that loop alone or as a contiguous run, so a
/// transition can be drilled. Stored on the recording's [SongLabEntry].
///
/// Times are milliseconds; bars are always derived from an optional
/// [AudioGrid], so a file with drifting tempo still works in seconds and
/// re-setting the grid never corrupts the regions.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../services/audio/song_structure.dart' show SongStructure;
import 'section.dart';
import 'section_span.dart';

class AudioGrid {
  const AudioGrid({
    required this.bpm,
    this.offsetMs = 0,
    this.beatsPerBar = 4,
    this.bars,
  });

  factory AudioGrid.fromJson(Map<String, dynamic> json) {
    final saved = json['bars'];
    final bars = [
      if (saved is List)
        for (final ms in saved.whereType<num>()) ms.toInt(),
    ];
    return AudioGrid(
      bpm: (json['bpm'] as num?)?.toDouble() ?? 120,
      offsetMs: (json['offsetMs'] as num?)?.toInt() ?? 0,
      beatsPerBar: (json['beatsPerBar'] as num?)?.toInt() ?? 4,
      // Saved data: a list that is not a bar map is no bar map.
      bars: validBars(bars) ? bars : null,
    );
  }

  /// The average tempo when the song has [bars] of its own.
  final double bpm;

  /// The saved grid's downbeat anchor in the file.
  final int offsetMs;
  final int beatsPerBar;

  /// Where bar 0, 1, 2 ... of the song start, in ms, when the song does not
  /// hold one tempo; then [offsetMs] is the first of them. Null for a song
  /// that [bpm] and [offsetMs] describe. Bars before the first and after the
  /// last are as long as the one next to them.
  final List<int>? bars;

  /// At least two bar lines, each later than the one before.
  static bool validBars(List<int> bars) {
    for (var i = 1; i < bars.length; i++) {
      if (bars[i] <= bars[i - 1]) return false;
    }
    return bars.length >= 2;
  }

  double get barMs => 60000 / bpm * beatsPerBar;

  /// The first downbeat at or after the file start, used for display numbering.
  double get firstDownbeatMs => offsetMs % barMs;

  /// Zero-based bar position of [ms] relative to the saved anchor.
  double barAt(int ms) {
    final bars = this.bars;
    if (bars == null) return (ms - offsetMs) / barMs;
    // The last bar line at or before [ms], kept where a next one exists.
    var low = 0;
    var high = bars.length - 2;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (bars[middle] <= ms) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return low + (ms - bars[low]) / (bars[low + 1] - bars[low]);
  }

  int msOfBar(num bar) {
    final bars = this.bars;
    if (bars == null) return (offsetMs + bar * barMs).round();
    final i = bar.floor().clamp(0, bars.length - 2);
    return (bars[i] + (bar - i) * (bars[i + 1] - bars[i])).round();
  }

  /// This grid counted from whole bars earlier, so that its bar 0 is at or
  /// before the file start: the pickup before the first downbeat is then part
  /// of a bar and plays, instead of being cut.
  AudioGrid withPickup() {
    final bars = this.bars;
    final length = bars == null ? barMs : (bars[1] - bars[0]).toDouble();
    final pickupBars = (offsetMs / length).ceil();
    return AudioGrid(
      bpm: bpm,
      offsetMs: (offsetMs - pickupBars * length).round(),
      beatsPerBar: beatsPerBar,
      bars: bars == null
          ? null
          : [
              for (var k = pickupBars; k > 0; k--)
                bars[0] - k * (bars[1] - bars[0]),
              ...bars,
            ],
    );
  }

  /// The first display bar and number of downbeats in `[startMs, endMs)`.
  ({int first, int count}) displayBarsIn(int startMs, int endMs) {
    final length = barMs;
    if (!length.isFinite || length <= 0) return (first: 1, count: 0);
    final origin = firstDownbeatMs;
    // A boundary within 1/8 bar of a downbeat assigns it to the next range.
    int boundary(int ms) =>
        math.max(0, ((ms - origin) / length - 1 / 8).ceil());
    final start = boundary(startMs);
    return (first: start + 1, count: math.max(0, boundary(endMs) - start));
  }

  /// Nearest bar line to [ms], kept inside the file.
  int snap(int ms, {required int durationMs}) =>
      msOfBar(barAt(ms).round()).clamp(0, durationMs);

  Map<String, dynamic> toJson() => {
    'bpm': bpm,
    'offsetMs': offsetMs,
    'beatsPerBar': beatsPerBar,
    'bars': ?bars,
  };

  /// This grid at [bpm]: itself, bars and all, when that is its tempo.
  AudioGrid atTempo(double bpm) => bpm == this.bpm ? this : copyWith(bpm: bpm);

  /// A grid changed by hand is the whole truth again: the bar map found in
  /// the audio goes with any change.
  AudioGrid copyWith({double? bpm, int? offsetMs, int? beatsPerBar}) =>
      AudioGrid(
        bpm: bpm ?? this.bpm,
        offsetMs: offsetMs ?? this.offsetMs,
        beatsPerBar: beatsPerBar ?? this.beatsPerBar,
        bars: bpm == null && offsetMs == null && beatsPerBar == null
            ? bars
            : null,
      );
}

/// Snapping available when editing a region boundary.
enum BoundarySnap { off, bar, beat, zeroCrossing }

/// Signed jog motion: 15° detents, with speed acceleration only in ms mode.
double jogDeltaMs(
  double radians,
  double radiansPerSecond, {
  required bool beatMode,
  double? beatMs,
}) {
  assert(!beatMode || (beatMs != null && beatMs > 0));
  final blend = ((radiansPerSecond.abs() - math.pi) / (2 * math.pi)).clamp(
    0.0,
    1.0,
  );
  return radians / (math.pi / 12) * (beatMode ? beatMs! : 1 + 9 * blend);
}

/// Nearest beat line, including the grid's downbeat offset.
int snapToBeat(AudioGrid grid, int ms, {required int durationMs}) {
  if (grid.bars != null) {
    final beat = (grid.barAt(ms) * grid.beatsPerBar).round();
    return grid.msOfBar(beat / grid.beatsPerBar).clamp(0, durationMs);
  }
  final beatMs = grid.barMs / grid.beatsPerBar;
  return (grid.offsetMs + ((ms - grid.offsetMs) / beatMs).round() * beatMs)
      .round()
      .clamp(0, durationMs);
}

/// Finds the nearest crossing in samples, then rounds back to stored ms.
int zeroCrossingNear(
  Int16List pcm,
  int sampleRate,
  int ms, {
  int searchMs = 10,
}) {
  if (pcm.isEmpty || sampleRate <= 0 || ms < 0 || searchMs < 0) return ms;
  final target = ms * sampleRate / 1000;
  if (target >= pcm.length) return ms;
  final radius = searchMs * sampleRate / 1000;
  final start = (target - radius).ceil().clamp(0, pcm.length - 1);
  final end = (target + radius).floor().clamp(0, pcm.length - 1);
  int? nearest;
  for (var i = start > 0 ? start : 1; i <= end + 1 && i < pcm.length; i++) {
    final a = pcm[i - 1];
    final b = pcm[i];
    if ((a < 0 && b >= 0) || (a > 0 && b <= 0) || (a == 0 && b != 0)) {
      final crossing = a.abs() < b.abs() ? i - 1 : i;
      if (crossing < start || crossing > end) continue;
      if (nearest == null ||
          (crossing - target).abs() < (nearest - target).abs()) {
        nearest = crossing;
      }
    }
  }
  return nearest == null ? ms : (nearest * 1000 / sampleRate).round();
}

class AudioRegion {
  const AudioRegion({
    required this.id,
    required this.name,
    required this.startMs,
    required this.endMs,
    this.sectionId,
    this.section,
    this.skip = false,
  });

  factory AudioRegion.fromJson(Map<String, dynamic> json) => AudioRegion(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    startMs: (json['startMs'] as num?)?.toInt() ?? 0,
    endMs: (json['endMs'] as num?)?.toInt() ?? 0,
    sectionId: json['sectionId'] as String?,
    section: json['section'] is String ? json['section'] as String : null,
    skip: json['skip'] as bool? ?? false,
  );

  final String id;
  final String name;
  final int startMs;
  final int endMs;

  /// Link into the song map ([Section.id]); each occurrence (Chorus 1,
  /// Chorus 2) is its own section, as in the song's structure list.
  final String? sectionId;

  /// Display name of the section occurrence containing this part.
  final String? section;

  /// Junk (count-in noise, pauses, bad takes): kept in the map so markers
  /// stay linked, but hidden from pads and jumped over in playback.
  final bool skip;

  int get lengthMs => endMs - startMs;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'startMs': startMs,
    'endMs': endMs,
    if (sectionId != null) 'sectionId': sectionId,
    if (section != null) 'section': section,
    if (skip) 'skip': true,
  };

  AudioRegion copyWith({
    String? name,
    int? startMs,
    int? endMs,
    String? sectionId,
    String? section,
    bool? skip,
  }) => AudioRegion(
    id: id,
    name: name ?? this.name,
    startMs: startMs ?? this.startMs,
    endMs: endMs ?? this.endMs,
    sectionId: sectionId ?? this.sectionId,
    section: section ?? this.section,
    skip: skip ?? this.skip,
  );
}

/// One practice region per part, in file order, including any lead-in.
List<AudioRegion> regionsFromStructure(
  SongStructure s, {
  required String Function() newId,
}) {
  final parts = [...s.parts]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final regions = <AudioRegion>[];
  for (final part in parts) {
    final section = s.sections[part.sectionIndex].name;
    regions.add(
      AudioRegion(
        id: newId(),
        name: '$section ${part.letter}',
        section: section,
        startMs: regions.isEmpty ? 0 : regions.last.endMs,
        endMs: part.endMs,
      ),
    );
  }
  return regions;
}

String _sectionBase(String name) =>
    name.trim().replaceFirst(RegExp(r' \d+$'), '');

/// Renames every occurrence of a section, retaining its number and part name.
List<AudioRegion> renameSection(
  List<AudioRegion> regions,
  String fromBase,
  String toBase,
) => regions.map((r) {
  final oldSection = r.section;
  if (oldSection == null ||
      _sectionBase(oldSection).toLowerCase() != fromBase.trim().toLowerCase()) {
    return r;
  }
  final newSection =
      '$toBase${oldSection.substring(_sectionBase(oldSection).length)}';
  return r.copyWith(
    section: newSection,
    name: r.name.startsWith(oldSection)
        ? '$newSection${r.name.substring(oldSection.length)}'
        : r.name,
  );
}).toList();

/// Where playback at [ms] should jump to when it is inside skipped regions:
/// the end of that skipped run. Null when [ms] is not skipped.
int? skipTarget(List<AudioRegion> regions, int ms) {
  int? target;
  for (final region in regions) {
    if (target == null) {
      if (region.skip && ms >= region.startMs && ms < region.endMs) {
        target = region.endMs;
      }
    } else if (region.skip && region.startMs == target) {
      target = region.endMs;
    } else if (region.startMs >= target) {
      break;
    }
  }
  return target;
}

/// Shortest region a split or drag may leave behind.
const int minRegionMs = 500;

/// Shortest skipped slice: the silence before the music can be a few ms.
const int minEdgeMs = 20;

int _minLength(AudioRegion r) => r.skip ? minEdgeMs : minRegionMs;

/// Builds a gapless map, discarding cuts that would leave tiny regions.
List<AudioRegion> regionsFromCuts(
  List<int> cutsMs, {
  required int durationMs,
  required String Function() newId,
  List<AudioRegion> keepNamesFrom = const [],
}) {
  if (durationMs <= 0) return [];
  final boundaries = <int>[0];
  for (final cut in [...cutsMs]..sort()) {
    if (cut - boundaries.last >= minRegionMs &&
        durationMs - cut >= minRegionMs) {
      boundaries.add(cut);
    }
  }
  boundaries.add(durationMs);
  final names = {for (final region in keepNamesFrom) region.startMs: region};
  return [
    for (var i = 0; i < boundaries.length - 1; i++)
      AudioRegion(
        id: newId(),
        name: names[boundaries[i]]?.name ?? '',
        sectionId: names[boundaries[i]]?.sectionId,
        startMs: boundaries[i],
        endMs: boundaries[i + 1],
      ),
  ];
}

/// Every N bars from bar zero, excluding the file's endpoints.
List<int> gridCuts(
  AudioGrid grid, {
  required int everyBars,
  required int durationMs,
}) {
  final step = grid.barMs * everyBars;
  if (everyBars <= 0 || !step.isFinite || step <= 0 || durationMs <= 0) {
    return [];
  }
  final cuts = <int>[];
  final first = ((0 - grid.offsetMs) / step).floor() + 1;
  for (var n = first < 0 ? 0 : first; ; n++) {
    final cut = grid.msOfBar(n * everyBars);
    if (cut >= durationMs) break;
    if (cut > 0) cuts.add(cut);
  }
  return cuts;
}

/// Splits the file at [atMs]. With no regions yet the whole file becomes two
/// regions; otherwise the region under [atMs] is cut in two, the right half
/// unnamed. A cut closer than [minRegionMs] to the file's start or end
/// splits off a skipped lead-in or tail (the silence before the music).
/// Any other cut too close to an edge, or outside every region, returns
/// [regions] unchanged.
List<AudioRegion> splitRegions(
  List<AudioRegion> regions, {
  required int atMs,
  required int durationMs,
  required String Function() newId,
}) {
  final source = regions.isEmpty
      ? [AudioRegion(id: newId(), name: '', startMs: 0, endMs: durationMs)]
      : regions;
  final i = source.indexWhere((r) => atMs > r.startMs && atMs < r.endMs);
  if (i < 0) return regions;
  final r = source[i];
  final head = atMs - r.startMs;
  final tail = r.endMs - atMs;
  if (r.startMs == 0 && head < minRegionMs && head >= minEdgeMs) {
    return [
      ...source.sublist(0, i),
      AudioRegion(id: newId(), name: '', startMs: 0, endMs: atMs, skip: true),
      r.copyWith(startMs: atMs),
      ...source.sublist(i + 1),
    ];
  }
  if (r.endMs == durationMs && tail < minRegionMs && tail >= minEdgeMs) {
    return [
      ...source.sublist(0, i),
      r.copyWith(endMs: atMs),
      AudioRegion(
        id: newId(),
        name: '',
        startMs: atMs,
        endMs: durationMs,
        skip: true,
      ),
      ...source.sublist(i + 1),
    ];
  }
  if (head < minRegionMs || tail < minRegionMs) return regions;
  return [
    ...source.sublist(0, i),
    r.copyWith(endMs: atMs),
    AudioRegion(id: newId(), name: '', startMs: atMs, endMs: r.endMs),
    ...source.sublist(i + 1),
  ];
}

/// Moves the boundary between region [index] and the next one to [atMs],
/// keeping both at least [minRegionMs] long ([minEdgeMs] when skipped).
List<AudioRegion> moveBoundary(List<AudioRegion> regions, int index, int atMs) {
  if (index < 0 || index >= regions.length - 1) return regions;
  final left = regions[index];
  final right = regions[index + 1];
  final ms = atMs.clamp(
    left.startMs + _minLength(left),
    right.endMs - _minLength(right),
  );
  return [
    ...regions.sublist(0, index),
    left.copyWith(endMs: ms),
    right.copyWith(startMs: ms),
    ...regions.sublist(index + 2),
  ];
}

/// The map after the audio is cut to [startMs, endMs): regions outside are
/// dropped, the rest clipped and shifted so the window starts at 0. [zeroMs]
/// is where the new audio starts when that is not [startMs] (`cutStartMs`).
List<AudioRegion> cropRegions(
  List<AudioRegion> regions, {
  required int startMs,
  required int endMs,
  int? zeroMs,
}) => [
  for (final r in regions)
    if (math.min(r.endMs, endMs) - math.max(r.startMs, startMs) >= minEdgeMs)
      r.copyWith(
        startMs: math.max(r.startMs, startMs) - (zeroMs ?? startMs),
        endMs: math.min(r.endMs, endMs) - (zeroMs ?? startMs),
      ),
];

/// The same grid for audio that now starts [startMs] later.
AudioGrid cropGrid(AudioGrid grid, int startMs) {
  final bars = [
    for (final ms in grid.bars ?? const <int>[])
      if (ms >= startMs) ms - startMs,
  ];
  // Too little of a bar map left to be one: the average tempo will do.
  if (!AudioGrid.validBars(bars)) {
    return grid.copyWith(
      offsetMs: ((grid.offsetMs - startMs) % grid.barMs).round(),
    );
  }
  return AudioGrid(
    bpm: grid.bpm,
    offsetMs: bars.first,
    beatsPerBar: grid.beatsPerBar,
    bars: bars,
  );
}

/// Removes region [index], giving its time to the previous region (or the
/// next one when it is first), so the map stays gapless.
List<AudioRegion> mergeRegion(List<AudioRegion> regions, int index) {
  if (index < 0 || index >= regions.length) return regions;
  if (regions.length == 1) return const [];
  final r = regions[index];
  final out = [...regions]..removeAt(index);
  if (index > 0) {
    out[index - 1] = out[index - 1].copyWith(endMs: r.endMs);
  } else {
    out[0] = out[0].copyWith(startMs: r.startMs);
  }
  return out;
}

/// Loop selection as an inclusive index range. Tapping outside the current
/// run extends it to the tapped region (contiguous, like a Reaper time
/// selection across regions); tapping an end of a multi-region run drops that
/// end; tapping inside a run, or the only selected region, selects just it.
(int, int)? toggleSelection((int, int)? current, int tapped) {
  if (current == null) return (tapped, tapped);
  final (a, b) = current;
  if (tapped < a) return (tapped, b);
  if (tapped > b) return (a, tapped);
  if (a == b) return null;
  if (tapped == a) return (a + 1, b);
  if (tapped == b) return (a, b - 1);
  return (tapped, tapped);
}

/// Carries a selection across an edit by region, not by index: a split before
/// the loop shifts every index, and a split inside it must keep the same span
/// (start by the left region's id, end by its end time). Null when the
/// selected regions are gone.
(int, int)? remapSelection(
  List<AudioRegion> before,
  List<AudioRegion> after,
  (int, int)? selection,
) {
  if (selection == null) return null;
  final first = before[selection.$1];
  final last = before[selection.$2];
  final a = after.indexWhere((r) => r.id == first.id);
  var b = after.indexWhere((r) => r.endMs == last.endMs);
  if (b < 0) b = after.indexWhere((r) => r.id == last.id);
  return a < 0 || b < a ? null : (a, b);
}

/// Time span of the selection with [preRollMs] of lead-in before it.
(int, int) loopSpan(
  List<AudioRegion> regions,
  (int, int) selection, {
  int preRollMs = 0,
}) {
  final (a, b) = selection;
  final start = regions[a].startMs - preRollMs;
  return (start < 0 ? 0 : start, regions[b].endMs);
}

/// Links named regions to the song map ([Song.sections], one entry per
/// occurrence, in play order).
///
/// A song without sections gets one built from the named regions, in order,
/// with default durations — bars stay on the regions, because whether
/// `Section.duration` means phrases or bars is still undecided. A song that
/// already has a structure is never rewritten: the n-th "Chorus" region links
/// to the n-th "Chorus" section (names compared case-insensitively), and
/// regions with no counterpart are counted in `unmatched`.
/// Consecutive parts with the same [AudioRegion.section] share one occurrence.
({List<AudioRegion> regions, List<Section>? created, int unmatched})
linkToSongMap(
  List<AudioRegion> regions,
  List<Section> sections, {
  required String Function() newId,
}) {
  String key(String name) => name.trim().toLowerCase();
  final build = sections.isEmpty;
  final created = <Section>[];
  final seen = <String, int>{};
  var unmatched = 0;
  final linked = <AudioRegion>[];
  for (var i = 0; i < regions.length;) {
    final r = regions[i];
    var end = i + 1;
    if (r.section != null) {
      while (end < regions.length && regions[end].section == r.section) {
        end++;
      }
    }
    final run = regions.sublist(i, end);
    i = end;
    final name = r.section == null ? r.name.trim() : _sectionBase(r.section!);
    if (name.isEmpty) {
      linked.addAll(run);
    } else if (build) {
      final section = Section(id: newId(), name: name);
      created.add(section);
      linked.addAll(run.map((part) => part.copyWith(sectionId: section.id)));
    } else {
      final k = key(name);
      final n = seen[k] = (seen[k] ?? 0) + 1;
      final matches = [
        for (final s in sections)
          if (key(s.name) == k) s,
      ];
      if (matches.length < n) {
        unmatched += run.length;
        linked.addAll(run);
      } else {
        linked.addAll(
          run.map((part) => part.copyWith(sectionId: matches[n - 1].id)),
        );
      }
    }
  }
  return (
    regions: linked,
    created: created.isEmpty ? null : created,
    unmatched: unmatched,
  );
}

/// Whether the song can play locked to the click: the engine runs on whole
/// BPM and the backing mixer has no time-stretch, so a fractional grid would
/// drift against the drums.
bool canSyncToClick(AudioGrid? grid) =>
    grid != null && (grid.bpm - grid.bpm.round()).abs() < 0.001;

/// Regions as bar spans on the click grid, bar 0 = the grid's first downbeat.
/// A region that rounds to no whole bar, or lies before the downbeat, gets no
/// span (it can't be launched in sync).
List<SectionSpan> regionSpans(List<AudioRegion> regions, AudioGrid grid) => [
  for (final r in regions)
    if (grid.barAt(r.startMs).round() >= 0 &&
        grid.barAt(r.endMs).round() > grid.barAt(r.startMs).round())
      SectionSpan(
        sectionId: r.id,
        startBar: grid.barAt(r.startMs).round(),
        bars: grid.barAt(r.endMs).round() - grid.barAt(r.startMs).round(),
      ),
];

/// Moves the song so its first downbeat sits on frame 0, as the backing
/// mixer expects: audio before it (a pickup) is dropped; a negative offset is
/// padded with silence.
Int16List alignToDownbeat(Int16List pcm, int offsetMs, int sampleRate) {
  final channels = pcmChannels[pcm] ?? 1;
  // Whole frames, so that the channels of a stereo buffer stay in place.
  final frames = (offsetMs * sampleRate / 1000).round() * channels;
  if (frames == 0) return pcm;
  final aligned = frames > 0
      ? (frames >= pcm.length ? Int16List(0) : pcm.sublist(frames))
      : (Int16List(pcm.length - frames)
          ..setRange(-frames, pcm.length - frames, pcm));
  if (channels != 1) pcmChannels[aligned] = channels;
  return aligned;
}

/// How many channels an interleaved PCM buffer has, when it is not mono.
// shortcut: kept beside the buffer and not in a type of its own. The Song
// Map hands a plain Int16List through a test hook and through code that only
// know mono, and its screen cannot change shape (its lines are anchors for
// design specs). Make it a type when that screen is next rewritten.
final pcmChannels = Expando<int>('pcmChannels');
