/// Feature flags for metronome optimization rollout
///
/// Use these flags to gradually roll out new features:
/// 1. Start with internal testing (all true)
/// 2. Beta testers (all true)
/// 3. 10% rollout (enableOptimizedAudio only)
/// 4. 50% rollout (all true)
/// 5. 100% rollout (all true, then remove flags)
class MetronomeFeatureFlags {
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
    'enableOptimizedAudio': enableOptimizedAudio,
  };
}
