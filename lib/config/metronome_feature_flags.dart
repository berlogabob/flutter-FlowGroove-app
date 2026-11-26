/// Feature flags for metronome optimization rollout
///
/// Use these flags to gradually roll out new features:
/// 1. Start with internal testing (all true)
/// 2. Beta testers (all true)
/// 3. 10% rollout (enableOptimizedAudio only)
/// 4. 50% rollout (all true)
/// 5. 100% rollout (all true, then remove flags)
class MetronomeFeatureFlags {
  /// Use a buffered PCM timeline so audible tick placement is independent of
  /// Dart and platform timer jitter on every supported platform.
  ///
  /// DISABLED 2026-06-21 (Phase 0, concert-safe stabilization — see
  /// docs/superpowers/plans/2026-06-21-metronome-robustness.md). The PCM
  /// timeline feeds a SoLoud `setBufferStream` whose miniaudio output device is
  /// bound once at init and does NOT follow audio-route changes, so connecting
  /// Bluetooth headphones mid-play kills the stream permanently. Setting this to
  /// false routes Android through the native SoundPool engine
  /// (`AndroidMetronomeEngine`), which plays on USAGE_MEDIA and follows the
  /// system route automatically (survives Bluetooth). Re-enable only after
  /// stream-disconnect recovery is implemented (plan Phase 2.2/2.3).
  static const bool enablePcmTimelineEngine = false;

  /// Route metronome playback through the new unified sample-accurate engine
  /// ([UnifiedEnginePlaybackClient]: MetronomeScheduler + PcmClickRenderer +
  /// NativeSoLoudSink + AudioRouteMonitor). When true the provider does not
  /// build the legacy clients.
  static const bool enableUnifiedEngine = true;

  /// The one-sequencer engine: click and drums as tracks on a shared
  /// transport (lib/services/audio/seq). Off unless the build is made with
  /// `--dart-define=FG_SEQUENCER=true`, and then only on the platforms
  /// `useSequencer` names, so one build can be compared with another by ear.
  static const bool sequencerBuild = bool.fromEnvironment('FG_SEQUENCER');

  /// Enable audio pre-initialization and pre-warm
  /// Impact: 10x faster first beat (<50ms vs 500ms)
  /// Risk: LOW - Tested extensively
  static const bool enableOptimizedAudio = true;

  /// Get feature status as map for debugging
  static Map<String, bool> get featureStatus => {
    'enableUnifiedEngine': enableUnifiedEngine,
    'enableOptimizedAudio': enableOptimizedAudio,
    'enablePcmTimelineEngine': enablePcmTimelineEngine,
  };
}
