import 'dart:async';

import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_stopwatch.dart';
import '../../helpers/metronome_test_runtime.dart'
    show FakeMetronomeAudioClient;

class SilentAudioClient implements MetronomeAudioClient {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> preWarmPlayers() async {}

  @override
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) async {}

  @override
  Future<void> playTest() async {}

  @override
  Future<void> dispose() async {}
}

class _SlowAudioClient extends SilentAudioClient {
  final opened = Completer<void>();

  @override
  Future<void> initialize() => opened.future;
}

class FakeHapticsClient implements MetronomeHapticsClient {
  @override
  void heavyClick() {}
  @override
  void mediumClick() {}
  @override
  void tick() {}
  @override
  void lightImpact() {}
}

void main() {
  group('FlutterMetronomePlaybackClient', () {
    late SilentAudioClient audioClient;
    late FakeHapticsClient hapticsClient;
    late FlutterMetronomePlaybackClient client;

    setUp(() {
      audioClient = SilentAudioClient();
      hapticsClient = FakeHapticsClient();
      client = FlutterMetronomePlaybackClient(
        audioClient: audioClient,
        hapticsClient: hapticsClient,
      );
    });

    tearDown(() {
      client.dispose();
    });

    /// Creates a config with a very short interval for fast test execution.
    /// 600 BPM with 1 regular beat = 100ms intervals.
    MetronomePlaybackConfig fastConfig() {
      return const MetronomePlaybackConfig(
        bpm: 600,
        accentBeats: 4,
        regularBeats: 1,
        beatModes: [
          [BeatMode.accent],
          [BeatMode.normal],
          [BeatMode.normal],
          [BeatMode.normal],
        ],
        waveType: 'sine',
        volume: 0.5,
        accentEnabled: true,
        accentFrequency: 1600,
        beatFrequency: 800,
        accentBeatFrequency: 2000,
        hapticsEnabled: false,
      );
    }

    testWidgets('continues ticking when onTick callback throws', (tester) async {
      final tickIndices = <int>[];
      var throwCount = 0;
      final config = fastConfig();
      final from = tester.binding.clock.now();
      final client = FlutterMetronomePlaybackClient(
        audioClient: audioClient,
        hapticsClient: hapticsClient,
        scheduler: WallClockScheduler(
          stopwatch: FakeStopwatch(
            () => tester.binding.clock.now().difference(from).inMicroseconds,
          ),
        ),
      );

      await client.start(
        config,
        onTick: (tick) {
          // Throw on the first few ticks to simulate a transient error
          if (throwCount < 3) {
            throwCount++;
            throw StateError('simulated tick processing error');
          }
          tickIndices.add(tick.index);
        },
      );

      // Wait for ticks to fire (600 BPM = 100ms interval)
      // First ~3 will throw, then should recover
      for (var i = 0; i < 600; i += 100) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        throwCount,
        greaterThanOrEqualTo(3),
        reason: 'Should have thrown on first ticks',
      );
      expect(
        tickIndices.length,
        greaterThan(0),
        reason: 'Metronome should continue ticking after onTick throws',
      );
      client.dispose();
    });

    testWidgets('dispose stops the scheduler and cleans up', (tester) async {
      final tickIndices = <int>[];
      final config = fastConfig();
      final from = tester.binding.clock.now();
      final client = FlutterMetronomePlaybackClient(
        audioClient: audioClient,
        hapticsClient: hapticsClient,
        scheduler: WallClockScheduler(
          stopwatch: FakeStopwatch(
            () => tester.binding.clock.now().difference(from).inMicroseconds,
          ),
        ),
      );

      await client.start(config, onTick: (tick) => tickIndices.add(tick.index));

      for (var i = 0; i < 350; i += 100) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tickIndices.length, greaterThan(0));

      client.dispose();

      final countBeforeDispose = tickIndices.length;
      for (var i = 0; i < 300; i += 100) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        tickIndices.length,
        countBeforeDispose,
        reason: 'No more ticks should fire after dispose',
      );
    });

    testWidgets('clicks that keep failing stop the beat and say why', (
      tester,
    ) async {
      final failing = FlutterMetronomePlaybackClient(
        audioClient: FakeMetronomeAudioClient()..shouldThrowOnPlayClick = true,
        hapticsClient: hapticsClient,
      );
      final stops = <ClickStopReason?>[];
      await failing.start(
        fastConfig(),
        onTick: (_) {},
        onStopped: ([reason]) => stops.add(reason),
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(stops, [ClickStopReason.outputLost]);
      failing.dispose();
    });

    testWidgets('a stop while the sound still opens wins', (tester) async {
      final opening = _SlowAudioClient();
      final slow = FlutterMetronomePlaybackClient(
        audioClient: opening,
        hapticsClient: hapticsClient,
      );
      var ticks = 0;
      final starting = slow.start(fastConfig(), onTick: (_) => ticks++);
      await slow.stop();
      opening.opened.complete();
      await starting;
      await tester.pump(const Duration(seconds: 1));
      expect(ticks, 0);
      slow.dispose();
    });

    testWidgets('the shared beat is met again on a bar line', (tester) async {
      final from = tester.binding.clock.now();
      int micros() =>
          tester.binding.clock.now().difference(from).inMicroseconds;
      final shared = FlutterMetronomePlaybackClient(
        audioClient: audioClient,
        hapticsClient: hapticsClient,
        scheduler: WallClockScheduler(stopwatch: FakeStopwatch(micros)),
      );
      var off = 0;
      final ticks = <(int, int)>[];
      await shared.start(
        MetronomePlaybackConfig(
          bpm: 600,
          accentBeats: 4,
          regularBeats: 1,
          beatModes: const [],
          waveType: 'sine',
          volume: 0.5,
          accentEnabled: true,
          accentFrequency: 1600,
          beatFrequency: 800,
          accentBeatFrequency: 2000,
          hapticsEnabled: false,
          grid: (startMs: 0, nowMs: () => micros() ~/ 1000 + off),
        ),
        onTick: (tick) => ticks.add((tick.index, micros() ~/ 1000)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      off = 20;
      await tester.pump(const Duration(milliseconds: 400));

      expect(ticks, [(0, 0), (1, 100), (2, 200), (3, 300), (0, 380), (1, 480)]);
      shared.dispose();
    });
  });
}
