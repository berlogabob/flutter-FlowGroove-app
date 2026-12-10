import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/metronome_feature_flags.dart';
import '../services/audio/seq/platform_voice_backend.dart';
import '../services/audio/seq/sequencer.dart';
import '../services/audio/seq/sequencer_driver.dart';
import '../services/audio/soloud_host.dart';
import 'metronome_runtime_providers.dart'
    show WebAudioMetronomeAudioClient, metronomeAudioClientProvider;

/// Where the one-sequencer engine replaces the per-platform click, drum and
/// backing engines: iOS, macOS and the browser, in a build made with
/// FG_SEQUENCER. Android waits for its device gates.
bool useSequencer({
  required bool built,
  required bool isWeb,
  required TargetPlatform platform,
}) =>
    built &&
    (isWeb ||
        platform == TargetPlatform.iOS ||
        platform == TargetPlatform.macOS);

final sequencerEnabledProvider = Provider<bool>(
  (ref) => useSequencer(
    built: MetronomeFeatureFlags.sequencerBuild,
    isWeb: kIsWeb,
    platform: defaultTargetPlatform,
  ),
);

/// One sequencer for everything that plays in time: the click, the drums and
/// the backing are tracks on its transport. Building it opens no audio
/// device.
final sequencerDriverProvider = Provider<SequencerDriver>((ref) {
  final driver = SequencerDriver(
    Sequencer(
      createVoiceBackend(
        // In a browser: the context the app's other sounds already use.
        webContext: () {
          final audio = ref.read(metronomeAudioClientProvider);
          return audio is WebAudioMetronomeAudioClient
              ? audio.audioContextForBacking()
              : null;
        },
      ),
      // Room is left under SoLoud's limit for the players that do not go
      // through the sequencer yet (tuner tone, MIDI song voices).
      maxLive: SoLoudHost.maxVoices - 56,
    ),
  );
  ref.onDispose(driver.dispose);
  return driver;
});
