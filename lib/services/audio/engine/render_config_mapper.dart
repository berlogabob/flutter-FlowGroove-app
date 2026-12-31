import '../click/contract.dart' show MetronomePlaybackConfig;
import 'render_config.dart';

/// Maps a [MetronomePlaybackConfig] into the [RenderConfig] that
/// `PcmClickRenderer` consumes. `accentBeats` -> `beats` (per bar) and
/// `regularBeats` -> `subdivisions` (per beat).
RenderConfig renderConfigFromPlayback(MetronomePlaybackConfig c) =>
    RenderConfig(
      bpm: c.exactBpm ?? c.bpm,
      beats: c.accentBeats,
      subdivisions: c.regularBeats,
      beatModes: c.beatModes,
      accentEnabled: c.accentEnabled,
      accentFrequency: c.accentFrequency,
      beatFrequency: c.beatFrequency,
      accentBeatFrequency: c.accentBeatFrequency,
      volume: c.volume,
      subdivisionGain: c.subdivisionGain,
      countInBars: c.countInBars,
      waveType: c.waveType,
    );
