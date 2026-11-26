import '../../../providers/metronome_runtime_providers.dart'
    show MetronomePlaybackConfig, MetronomePlaybackTick;
import 'sequencer.dart';
import 'transport.dart';

/// The metronome's ticks as hits.
///
/// A tick is 1 / regularBeats of a beat. Its place in the bar picks the sound,
/// exactly as [MetronomePlaybackConfig.tickForIndex] does for every other
/// click engine. Every tick reports itself as the hit's payload, silent ones
/// too: the beat display follows them.
class ClickTrack implements Track {
  ClickTrack(MetronomePlaybackConfig config, this.sampleFor)
    : _config = config {
    _byBeats[_beats(config)] = config;
  }

  MetronomePlaybackConfig _config;

  // The newest config of each bar length. A bar that is playing out at an
  // older length needs a pattern of its own length, however many changes
  // arrive before it ends.
  final _byBeats = <int, MetronomePlaybackConfig>{};

  MetronomePlaybackConfig get config => _config;

  /// The pattern from now on. A bar that is still playing out at an older
  /// length keeps the newest pattern of that length.
  set config(MetronomePlaybackConfig next) {
    _config = next;
    _byBeats[_beats(next)] = next;
  }

  /// Every config a bar may still be played with (one per bar length).
  Iterable<MetronomePlaybackConfig> get configs => _byBeats.values;

  static int _beats(MetronomePlaybackConfig config) =>
      config.accentBeats.clamp(1, 12);

  /// The loaded sample for a tick of [config], or null if there is none.
  int? Function(MetronomePlaybackConfig config, MetronomePlaybackTick tick)
  sampleFor;

  /// False once the count-in is over for good (a phase reset): no tick is
  /// flagged as count-in any more.
  bool countIn = true;

  /// Seconds a click sounds (see `PcmClickRenderer`).
  static const clickSeconds = 0.04;

  @override
  Iterable<SeqHit> hits(
    Transport transport,
    double fromBeat,
    double toBeat,
  ) sync* {
    for (var bar = transport.barOfBeat(fromBeat); ; bar++) {
      final barBeat = transport.beatOfBar(bar);
      if (barBeat >= toBeat) return;
      // The bar's length comes from the grid: after a bar-length change the
      // sounding bar still has its old length, and so its old pattern.
      final beats = (transport.beatOfBar(bar + 1) - barBeat).round();
      final config = _byBeats[beats] ?? _config;
      final perBeat = config.regularBeats.clamp(1, 12);
      final ticks = beats * perBeat;
      for (var index = 0; index < ticks; index++) {
        final beat = barBeat + index / perBeat;
        if (beat < fromBeat) continue;
        if (beat >= toBeat) return;
        final tick = config.tickForIndex(index);
        yield SeqHit(
          beat,
          length: clickSeconds,
          sample: tick.shouldPlay ? sampleFor(config, tick) : null,
          payload: countIn && bar < config.countInBars
              ? MetronomePlaybackTick(
                  index: tick.index,
                  beatIndex: tick.beatIndex,
                  subdivisionIndex: tick.subdivisionIndex,
                  isMainBeat: tick.isMainBeat,
                  shouldPlay: tick.shouldPlay,
                  frequency: tick.frequency,
                  gain: tick.gain,
                  isCountIn: true,
                )
              : tick,
        );
      }
    }
  }
}
