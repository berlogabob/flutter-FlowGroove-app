import 'audio_region.dart';
import 'metronome_tempo_range.dart';

/// A downbeat of a recorded song: bar [bar] starts [ms] into its audio.
typedef BarAnchor = ({double bar, double ms});

/// Where the bars of a recorded song are in its audio.
///
/// A list of downbeat anchors with straight lines between them, and on past
/// both ends. A song at one tempo needs two; a song that drifts gets more.
///
/// The song is the master: a pad reads the song at the place this map gives
/// for its bar, and the click takes its tempo from the map. Reading the song
/// at `bar x the click's bar length` instead is right only while the two
/// tempos are the same number: 40 bars into a 119.6 BPM song, a click grid
/// of 120 is already 268 ms early.
class SongBarMap {
  SongBarMap(List<BarAnchor> anchors) : anchors = List.unmodifiable(anchors) {
    if (anchors.length < 2) throw ArgumentError('A bar map needs two anchors');
    for (var i = 0; i + 1 < anchors.length; i++) {
      final a = anchors[i];
      final b = anchors[i + 1];
      // Written so that a NaN fails too.
      if (!(b.bar > a.bar && b.ms > a.ms)) {
        throw ArgumentError('Bar anchors must rise in bar and in time');
      }
    }
  }

  /// The bars a saved grid has found in the audio, or one tempo through the
  /// whole song when it has none.
  factory SongBarMap.fromGrid(AudioGrid grid) => SongBarMap([
    if (grid.bars case final bars?)
      for (final (bar, ms) in bars.indexed)
        (bar: bar.toDouble(), ms: ms.toDouble())
    else ...[
      (bar: 0, ms: grid.offsetMs.toDouble()),
      (bar: 1, ms: grid.offsetMs + grid.barMs),
    ],
  ]);

  final List<BarAnchor> anchors;

  /// Milliseconds into the audio where [bar] starts. A fraction is a place
  /// inside a bar; a bar before the first anchor is negative.
  double msOfBar(num bar) {
    final (a, b) = _around(bar, (anchor) => anchor.bar);
    return a.ms + (bar - a.bar) * (b.ms - a.ms) / (b.bar - a.bar);
  }

  /// The bar position of [ms] into the audio.
  double barAt(num ms) {
    final (a, b) = _around(ms, (anchor) => anchor.ms);
    return a.bar + (ms - a.ms) * (b.bar - a.bar) / (b.ms - a.ms);
  }

  /// The tempo a click needs on [bar] to stay on the song.
  double bpmOfBar(int bar, {required int beatsPerBar}) =>
      60000 * beatsPerBar / (msOfBar(bar + 1) - msOfBar(bar));

  // The two anchors [value] lies between, or the nearest two past an end.
  (BarAnchor, BarAnchor) _around(num value, double Function(BarAnchor) of) {
    var i = 0;
    while (i + 2 < anchors.length && value >= of(anchors[i + 1])) {
      i++;
    }
    return (anchors[i], anchors[i + 1]);
  }
}

/// Whether the song can play locked to click and drums on an engine whose
/// click follows the song: any steady tempo a metronome can play will do,
/// whole or not. (`canSyncToClick` is the rule for the engines that only run
/// on whole BPM.)
bool canLockToSong(AudioGrid? grid) =>
    grid != null &&
    grid.bpm.isFinite &&
    grid.bpm >= MetronomeTempoRange.minimum &&
    grid.bpm <= MetronomeTempoRange.maximum &&
    grid.beatsPerBar >= 1;
