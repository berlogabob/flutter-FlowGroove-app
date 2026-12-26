import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/audio/click/android_client.dart';
import '../services/audio/click/contract.dart';
import '../services/audio/click/fallback_client.dart';
import '../services/audio/click/web_client.dart';
import '../services/audio/engine/unified_engine_playback_client.dart';
import '../services/audio/seq/sequencer_metronome_client.dart';
import '../services/audio/soloud_host.dart';
import 'sequencer_providers.dart';

export '../services/audio/click/android_client.dart';
export '../services/audio/click/contract.dart';
export '../services/audio/click/fallback_client.dart';
export '../services/audio/click/web_client.dart';

class SystemMetronomeHapticsClient implements MetronomeHapticsClient {
  @override
  void heavyClick() {
    unawaited(_runHeavyClick());
  }

  Future<void> _runHeavyClick() async {
    try {
      await HapticFeedback.heavyImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] heavyClick failed: $error');
    }
  }

  @override
  void mediumClick() {
    unawaited(_runMediumClick());
  }

  Future<void> _runMediumClick() async {
    try {
      await HapticFeedback.mediumImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] mediumClick failed: $error');
    }
  }

  @override
  void tick() {
    unawaited(_runTick());
  }

  Future<void> _runTick() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] tick failed: $error');
    }
  }

  @override
  void lightImpact() {
    unawaited(_runLightImpact());
  }

  Future<void> _runLightImpact() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] lightImpact failed: $error');
    }
  }
}

final metronomeAudioClientProvider = Provider<MetronomeAudioClient>((ref) {
  // Web has no working flutter_soloud path; use the Web Audio API engine.
  final MetronomeAudioClient client = kIsWeb
      ? WebAudioMetronomeAudioClient()
      : AudioEngineMetronomeAudioClient();
  ref.onDispose(client.dispose);
  return client;
});

final metronomeHapticsProvider = Provider<MetronomeHapticsClient>((ref) {
  return SystemMetronomeHapticsClient();
});

/// Android plays through the native foreground service
/// ([PlatformMetronomePlaybackClient]) so the metronome survives backgrounding,
/// screen-off, and calls. All other native platforms keep the Dart unified
/// engine; web uses the Flutter/Web Audio fallback.
bool useNativeAndroidPlayback({
  required bool isWeb,
  required TargetPlatform platform,
}) => !isWeb && platform == TargetPlatform.android;

final metronomePlaybackClientProvider = Provider<MetronomePlaybackClient>((
  ref,
) {
  // The one-sequencer engine, where a build has it switched on.
  if (ref.read(sequencerEnabledProvider)) {
    final client = SequencerMetronomeClient(
      ref.read(sequencerDriverProvider),
      haptics: ref.read(metronomeHapticsProvider),
    );
    ref.onDispose(client.dispose);
    return client;
  }

  // Android: route through the native foreground service so playback survives
  // backgrounding, screen-off, and calls. Checked first so the unified engine
  // (flutter_soloud) is never constructed on Android.
  if (useNativeAndroidPlayback(
    isWeb: kIsWeb,
    platform: defaultTargetPlatform,
  )) {
    final fallback = FlutterMetronomePlaybackClient(
      audioClient: ref.read(metronomeAudioClientProvider),
      hapticsClient: ref.read(metronomeHapticsProvider),
    );
    final client = PlatformMetronomePlaybackClient(fallback: fallback);
    ref.onDispose(client.dispose);
    return client;
  }

  // iOS, macOS and other desktops: the engine that renders the click ahead.
  if (!kIsWeb) {
    final c = UnifiedEnginePlaybackClient(
      haptics: ref.read(metronomeHapticsProvider),
      // Same rate as the shared engine, so the click is not resampled.
      sampleRate: SoLoudHost.sampleRate,
    );
    ref.onDispose(c.dispose);
    return c;
  }

  // Web: flutter_soloud and the Android platform channel are both
  // unavailable. Schedule clicks ahead on the AudioContext clock.
  final webAudio = ref.read(metronomeAudioClientProvider);
  final MetronomePlaybackClient client =
      webAudio is WebAudioMetronomeAudioClient
      ? WebAudioLookaheadPlaybackClient(
          webAudioClient: webAudio,
          hapticsClient: ref.read(metronomeHapticsProvider),
        )
      : FlutterMetronomePlaybackClient(
          audioClient: webAudio,
          hapticsClient: ref.read(metronomeHapticsProvider),
        );
  ref.onDispose(client.dispose);
  return client;
});
