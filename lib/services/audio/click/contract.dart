import '../../../models/beat_mode.dart';
import '../../../models/metronome_state.dart';

// The click contract: what every engine that plays the click must do.
//
// test/fixtures/click_contract.json holds example setups and the clicks they
// must give; test/contract/click_contract_test.dart plays them on every
// engine. To change the rule, change that file first.
//
// Setup    One object, [MetronomePlaybackConfig]. A cell is normal, accent or
//          silent; without a pattern main beats are high and parts low.
// Tempo    Every tempo the screen allows is played as shown, decimals too. A
//          change of anything is heard by the next click and keeps the place
//          in the bar.
// Count-in Heard, in the same pattern, and its ticks are marked. Its bars are
//          counted like any other. [MetronomePlaybackClient.resetPhase] starts
//          the bar over and does not count in again.
// Start    Without a grid the first click sounds at once. With
//          [MetronomePlaybackConfig.grid] the engine joins that grid at the
//          next tick, even in the middle of a song, and corrects its own drift
//          on a bar line. Joining late, resuming and reconnecting are the same.
//          Tick n of a grid is heard at startMs + n *
//          [MetronomePlaybackConfig.exactIntervalMicros];
//          the count-in is the first bars of the grid.
// Report   Every tick, silent ones too, is reported when it is heard, not
//          when it is queued.
// Errors   An engine that cannot play stops, and calls onStopped once with a
//          [ClickStopReason]. It never goes on ticking without sound.
// Delay    The click is played early by the delay the engine knows of itself
//          plus [MetronomePlaybackConfig.outputDelayMs]. The report is not
//          moved: it comes when the click is heard. Without a grid the click
//          has no other beat to be early for, so only the report waits.

/// Why an engine stopped by itself.
enum ClickStopReason {
  cannotStart,

  /// By the browser, or by the phone's silent switch.
  blocked,
  outputLost,
  interrupted,
  stoppedBySystem,
}

typedef ClickStoppedCallback = void Function([ClickStopReason? reason]);

/// A beat shared with others: bar 0, beat 1 is heard at `startMs` on the
/// clock that `nowMs` reads.
typedef ClickGrid = ({int startMs, int Function() nowMs});

/// The tempo and the bar of a live session. Without a grid the engine plays
/// them from the beat it is on.
typedef SharedBeat = ({double bpm, int beatsPerBar, ClickGrid? grid});

typedef MetronomePlaybackTickCallback = void Function(
  MetronomePlaybackTick tick,
);

class MetronomePlaybackTick {
  const MetronomePlaybackTick({
    required this.index,
    required this.beatIndex,
    required this.subdivisionIndex,
    required this.isMainBeat,
    required this.shouldPlay,
    required this.frequency,
    this.gain = 1.0,
    this.isCountIn = false,
  });

  final int index;
  final int beatIndex;
  final int subdivisionIndex;
  final bool isMainBeat;
  final bool shouldPlay;
  final double frequency;
  final double gain;
  final bool isCountIn;
}

class MetronomePlaybackConfig {
  const MetronomePlaybackConfig({
    required this.bpm,
    required this.accentBeats,
    required this.regularBeats,
    required this.beatModes,
    required this.waveType,
    required this.volume,
    required this.accentEnabled,
    required this.accentFrequency,
    required this.beatFrequency,
    required this.accentBeatFrequency,
    required this.hapticsEnabled,
    this.exactBpm,
    this.subdivisionGain = 1.4,
    this.countInBars = 0,
    this.outputDelayMs = 0,
    this.grid,
  });

  /// With a [beat], that beat in place of the state's own tempo and bar.
  factory MetronomePlaybackConfig.fromState(
    MetronomeState state, {
    SharedBeat? beat,
  }) {
    return MetronomePlaybackConfig(
      bpm: beat?.bpm.round() ?? state.bpm,
      exactBpm: beat?.bpm ?? state.exactBpm,
      grid: beat?.grid,
      accentBeats: beat?.beatsPerBar ?? state.accentBeats,
      regularBeats: state.regularBeats,
      beatModes: state.beatModes,
      waveType: state.waveType,
      volume: state.volume,
      accentEnabled: state.accentEnabled,
      accentFrequency: state.accentFrequency,
      beatFrequency: state.beatFrequency,
      accentBeatFrequency: state.accentBeatFrequency,
      hapticsEnabled: state.hapticsEnabled,
      subdivisionGain: state.subdivisionGain,
      countInBars: state.countInBars,
      outputDelayMs: state.outputDelayMs,
    );
  }

  final int bpm;
  final double? exactBpm;
  final int accentBeats;
  final int regularBeats;
  final List<List<BeatMode>> beatModes;
  final String waveType;
  final double volume;
  final bool accentEnabled;
  final double accentFrequency; // primary / main-beat pitch
  final double beatFrequency; // subdivision pitch
  final double accentBeatFrequency; // marked-accent (cyan) pitch
  final bool hapticsEnabled;
  final double subdivisionGain; // relative loudness of subdivision cells
  final int countInBars;

  /// How late the current output sounds beyond what the engine knows, as the
  /// user measured it. Never negative.
  final int outputDelayMs;

  /// The shared beat to join, or null to start one's own.
  final ClickGrid? grid;

  int get _safeAccentBeats => accentBeats.clamp(1, 12);

  int get _safeRegularBeats => regularBeats.clamp(1, 12);

  int get totalTicks => _safeAccentBeats * _safeRegularBeats;

  Duration get interval => Duration(microseconds: exactIntervalMicros.round());

  /// One tick, not rounded: what a shared grid is counted with.
  double get exactIntervalMicros =>
      60000000 / (exactBpm ?? bpm).clamp(1, 600) / _safeRegularBeats;

  MetronomePlaybackTick tickForIndex(int tickIndex, {bool isCountIn = false}) {
    final normalizedIndex = _normalizeTickIndex(tickIndex);
    final subdivisionCount = _safeRegularBeats;
    final beatIndex = normalizedIndex ~/ subdivisionCount;
    final subdivisionIndex = normalizedIndex % subdivisionCount;
    final isMainBeat = subdivisionIndex == 0;
    final mode = _modeFor(beatIndex, subdivisionIndex);
    final shouldPlay = mode != BeatMode.silent;
    final frequency = resolveClickFrequency(
      mode: mode,
      isMainBeat: isMainBeat,
      accentEnabled: accentEnabled,
      primaryFrequency: accentFrequency,
      subdivisionFrequency: beatFrequency,
      accentFrequency: accentBeatFrequency,
    );
    final gain = resolveClickGain(
      mode: mode,
      isMainBeat: isMainBeat,
      accentEnabled: accentEnabled,
      subdivisionGain: subdivisionGain,
    );

    return MetronomePlaybackTick(
      index: normalizedIndex,
      beatIndex: beatIndex,
      subdivisionIndex: subdivisionIndex,
      isMainBeat: isMainBeat,
      shouldPlay: shouldPlay,
      frequency: frequency,
      gain: gain,
      isCountIn: isCountIn,
    );
  }

  Map<String, Object?> toPlatformMap({required int initialTick}) {
    return <String, Object?>{
      'initialTick': initialTick,
      'bpm': exactBpm ?? bpm.toDouble(),
      'ticksPerBar': _safeAccentBeats * _safeRegularBeats,
      'intervalMicros': interval.inMicroseconds,
      'waveType': waveType,
      'volume': volume.clamp(0.0, 1.0),
      'hapticsEnabled': hapticsEnabled,
      'ticks': List<Map<String, Object?>>.generate(totalTicks, (index) {
        final tick = tickForIndex(index);
        return <String, Object?>{
          'index': tick.index,
          'shouldPlay': tick.shouldPlay,
          'frequency': tick.frequency,
          'gain': tick.gain,
        };
      }),
    };
  }

  int _normalizeTickIndex(int tickIndex) {
    final count = totalTicks;
    if (count <= 0) return 0;
    final normalized = tickIndex % count;
    return normalized < 0 ? normalized + count : normalized;
  }

  BeatMode _modeFor(int beatIndex, int subdivisionIndex) {
    if (beatIndex < beatModes.length &&
        subdivisionIndex < beatModes[beatIndex].length) {
      return beatModes[beatIndex][subdivisionIndex];
    }
    return BeatMode.normal;
  }
}

abstract class MetronomePlaybackClient {
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    ClickStoppedCallback? onStopped,
    int initialTick = -1,
  });

  Future<void> update(MetronomePlaybackConfig config);

  Future<void> resetPhase(MetronomePlaybackConfig config);

  Future<void> stop();

  void dispose();
}

abstract class MetronomeAudioClient {
  Future<void> initialize();

  Future<void> preWarmPlayers();

  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  });

  Future<void> playTest();

  Future<void> dispose();
}

abstract class MetronomeHapticsClient {
  void heavyClick();
  void mediumClick();
  void tick();
  void lightImpact();
}
