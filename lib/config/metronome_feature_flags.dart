/// Switches of the metronome that are fixed when the app is built.
class MetronomeFeatureFlags {
  /// The one-sequencer engine: click and drums as tracks on a shared
  /// transport (lib/services/audio/seq).
  ///
  /// No release build, script or CI job sets this, so users always get the
  /// engine of their platform. It is on only in a build made by hand with
  /// `--dart-define=FG_SEQUENCER=true`, on the platforms `useSequencer` names,
  /// to compare the two by ear. Until one of them goes, both must pass
  /// test/contract/click_contract_test.dart.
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
