import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/metronome_test_runtime.dart';

/// The Android engine keeps the bar phase on an update and starts a new bar
/// only when Dart asks for a phase reset.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/metronome_native_phase');
  final calls = <MethodCall>[];

  MetronomePlaybackConfig config(int bpm) => MetronomePlaybackConfig(
    bpm: bpm,
    accentBeats: 4,
    regularBeats: 1,
    beatModes: const [],
    waveType: 'sine',
    volume: 0.5,
    accentEnabled: true,
    accentFrequency: 1000,
    beatFrequency: 800,
    accentBeatFrequency: 1200,
    hapticsEnabled: false,
  );

  setUp(() {
    calls.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  PlatformMetronomePlaybackClient client() => PlatformMetronomePlaybackClient(
    fallback: FlutterMetronomePlaybackClient(
      audioClient: FakeMetronomeAudioClient(),
      hapticsClient: FakeMetronomeHapticsClient(),
    ),
    channel: channel,
  );

  test('a tempo change does not ask for a phase reset', () async {
    final playback = client();
    await playback.start(config(120), onTick: (_) {});
    await playback.update(config(140));

    final update = calls.last;
    expect(update.method, 'update');
    final args = update.arguments as Map;
    expect(args['bpm'], 140.0);
    expect(args.containsKey('resetPhase'), isFalse);
  });

  test('resetPhase asks the engine to start a new bar', () async {
    final playback = client();
    await playback.start(config(120), onTick: (_) {});
    await playback.resetPhase(config(120));

    final update = calls.last;
    expect(update.method, 'update');
    final args = update.arguments as Map;
    expect(args['resetPhase'], isTrue);
    expect(args['initialTick'], -1);
  });
}
