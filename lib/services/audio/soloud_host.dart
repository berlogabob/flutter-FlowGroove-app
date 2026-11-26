import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_soloud/flutter_soloud.dart';

import '../../config/metronome_feature_flags.dart';

/// The one place that starts SoLoud.
///
/// `SoLoud.init` on a live engine tears it down first: every voice stops and
/// every loaded source is freed. So players call [ensureInit] instead of
/// `init`, and nobody calls `deinit` when a transport stops.
abstract final class SoLoudHost {
  static const sampleRate = 44100;

  /// Scheduled voices inside a bus are sample-exact only at multiples of 512.
  static const bufferSize = 512;

  // 64 covers the players that start a voice when it sounds (12 MIDI tracks,
  // 9 drum lanes, tone, click). The sequencer schedules two seconds ahead and
  // a waiting voice counts too, so a build with it gets 256. Each unit costs
  // about 32 KB, which is why the larger pool is not the default yet.
  static const maxVoices = MetronomeFeatureFlags.sequencerBuild ? 256 : 64;

  @visibleForTesting
  static bool Function() isReady = () => SoLoud.instance.isInitialized;

  @visibleForTesting
  static Future<void> Function() start = _start;

  static Future<void>? _starting;

  /// Safe to call from any player, any number of times, at the same time.
  static Future<void> ensureInit() {
    if (isReady()) return Future.value();
    return _starting ??= start().whenComplete(() => _starting = null);
  }

  static Future<void> _start() async {
    // The format is pinned here even where it equals the package default.
    await SoLoud.instance.init(
      // ignore: avoid_redundant_argument_values
      sampleRate: sampleRate,
      bufferSize: bufferSize,
      // ignore: avoid_redundant_argument_values
      channels: Channels.stereo,
    );
    // Once, before any voice: changing it later resets live voices' resamplers.
    SoLoud.instance.setMaxActiveVoiceCount(maxVoices);
  }
}
