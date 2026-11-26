import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/metronome_feature_flags.dart';
import '../services/audio/seq/sequencer.dart';
import '../services/audio/seq/sequencer_driver.dart';
import '../services/audio/seq/soloud_backend.dart';
import '../services/audio/soloud_host.dart';

/// Where the one-sequencer engine replaces the per-platform click and drum
/// engines: iOS and macOS, in a build made with FG_SEQUENCER. Web needs its
/// own backend and Android its device gates first.
bool useSequencer({
  required bool built,
  required bool isWeb,
  required TargetPlatform platform,
}) =>
    built &&
    !isWeb &&
    (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS);

final sequencerEnabledProvider = Provider<bool>(
  (ref) => useSequencer(
    built: MetronomeFeatureFlags.sequencerBuild,
    isWeb: kIsWeb,
    platform: defaultTargetPlatform,
  ),
);

/// One sequencer for everything that plays in time: the click and the drums
/// are tracks on its transport. Building it opens no audio device.
final sequencerDriverProvider = Provider<SequencerDriver>((ref) {
  final driver = SequencerDriver(
    Sequencer(
      SoLoudBackend(),
      // Room is left under the engine's limit for the players that do not go
      // through the sequencer yet (tuner tone, MIDI song voices).
      maxLive: SoLoudHost.maxVoices - 56,
    ),
  );
  ref.onDispose(driver.dispose);
  return driver;
});
