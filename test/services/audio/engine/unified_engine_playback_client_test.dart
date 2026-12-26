import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart'
    show MetronomePlaybackClient;
import 'package:flowgroove/services/audio/click/contract.dart'
    show MetronomePlaybackConfig;
import 'package:flowgroove/services/audio/engine/audio_route_monitor.dart';
import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flowgroove/services/audio/engine/sinks/soloud_sink.dart';
import 'package:flowgroove/services/audio/engine/unified_engine_playback_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/fake_audio_sink.dart';

class _Speaker extends FakeAudioSink implements NativeSoLoudSink {
  @override
  int get deviceSampleRate => 48000;
  @override
  void signalDeviceChanged() {}
  @override
  Future<void> close() async {}
}

class _NoRoute implements AudioRouteMonitor {
  @override
  AudioRoute get current => AudioRoute.speaker;
  @override
  Stream<AudioRoute> get routeChanges => const Stream.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('satisfies the MetronomePlaybackClient contract', () {
    final client = UnifiedEnginePlaybackClient();
    expect(client, isA<MetronomePlaybackClient>());
    // Dispose immediately; must not throw. (No real audio is started, so the
    // SoLoud sink is never opened here.)
    expect(client.dispose, returnsNormally);
  });

  test('construct + dispose without starting does not throw', () {
    expect(() => UnifiedEnginePlaybackClient()..dispose(), returnsNormally);
  });

  testWidgets('an offset set in Settings is heard with the next Play', (
    tester,
  ) async {
    final speaker = _Speaker();
    final from = tester.binding.clock.now();
    final client = UnifiedEnginePlaybackClient(
      sink: speaker,
      routeMonitor: _NoRoute(),
      clockMicros: () =>
          tester.binding.clock.now().difference(from).inMicroseconds,
    );
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    LatencyCalibration(prefs: prefs).setUserOffsetMs(100);

    await client.start(
      MetronomePlaybackConfig.fromState(MetronomeState.initial()),
      onTick: (_) {},
    );
    await tester.pump(const Duration(milliseconds: 1500));
    final sound = [for (final chunk in speaker.pushed) ...chunk];
    client.dispose();
    await tester.pump(const Duration(seconds: 1));

    // 120 BPM: the third click is due after 1000 ms, and 100 ms early.
    final around = sound.sublist(850 * 48, 1100 * 48);
    final first = around.indexWhere((sample) => sample.abs() > 0.05);
    expect(850 + first / 48, closeTo(900, 3));
  });

  // NOTE on route-handling (Fix 1 + 2) test coverage:
  //
  // The route-handling logic in `_subscribeRoute` (skip `signalDeviceChanged`
  // on the first `AudioRouteMonitor.routeChanges` emission after (re)subscribe;
  // signal it on subsequent *different* emissions only) was verified
  // interactively against a real `NativeSoLoudSink` + a mocked `EventChannel`
  // (via `TestDefaultBinaryMessengerBinding`/`MockStreamHandler`) while writing
  // this fix, confirming the intended behavior. It is NOT included as an
  // automated test here because doing so is not safely reproducible headless
  // in this repo's test harness:
  //   - `UnifiedEnginePlaybackClient.start()` drives a REAL (non-test-mode)
  //     `MetronomeScheduler`, which starts a real periodic `Timer`. Once that
  //     timer is running, any subsequent real-time-based await in the test
  //     (`Future.delayed`, `pumpEventQueue()`) deadlocks the test runner —
  //     confirmed experimentally (hangs past its own `Timeout`, requiring the
  //     process to be killed).
  //   - Wrapping the same scenario in `package:fake_async`'s `fakeAsync` avoids
  //     the deadlock, but `EventChannel`/`MockStreamHandler` message delivery
  //     does not fire inside `fakeAsync`'s simulated zone (confirmed: the
  //     route listener is never invoked), so the route emission can't be
  //     observed that way either.
  // Bottom line: exercising the real route-change path needs either a runtime
  // seam (e.g. an injectable `testMode` on `MetronomeScheduler`, exposed
  // through this client) or on-device verification. Recommended follow-up:
  // verify on a real device/emulator by toggling Bluetooth/wired routes during
  // playback and confirming (a) no audible glitch immediately after `start()`,
  // and (b) a clean recovery glitch only on an actual route change.
}
