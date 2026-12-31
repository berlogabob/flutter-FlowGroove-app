import 'dart:async';

import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart'
    show MetronomePlaybackClient;
import 'package:flowgroove/services/audio/click/contract.dart'
    show MetronomePlaybackConfig;
import 'package:flowgroove/services/audio/engine/sinks/soloud_sink.dart';
import 'package:flowgroove/services/audio/engine/unified_engine_playback_client.dart';
import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_audio_sink.dart';
import '../../../helpers/fake_stopwatch.dart';

class _Speaker extends FakeAudioSink implements NativeSoLoudSink {
  @override
  int get deviceSampleRate => 48000;
  int closed = 0;
  @override
  Future<void> close() async => closed++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  /// When a click begins, in ms: a loud sample after 20 ms of silence.
  List<int> clicksOf(_Speaker speaker) {
    final clicks = <int>[];
    var quiet = 960;
    var at = 0;
    for (final chunk in speaker.pushed) {
      for (final sample in chunk) {
        if (sample.abs() < 0.01) {
          quiet++;
        } else {
          if (quiet >= 960) clicks.add((at / 48).round());
          quiet = 0;
        }
        at++;
      }
    }
    return clicks;
  }

  testWidgets('a new delay while it plays: every click stays, its tick waits', (
    tester,
  ) async {
    final from = tester.binding.clock.now();
    int micros() => tester.binding.clock.now().difference(from).inMicroseconds;
    final speaker = _Speaker()..played = () => micros() * 48 ~/ 1000;
    final client = UnifiedEnginePlaybackClient(
      sink: speaker,
      clockMicros: micros,
      uiScheduler: WallClockScheduler(stopwatch: FakeStopwatch(micros)),
    );
    final ticks = <int>[];
    MetronomePlaybackConfig late(int ms) => MetronomePlaybackConfig.fromState(
      MetronomeState.initial().copyWith(outputDelayMs: ms),
    );

    await client.start(late(0), onTick: (_) => ticks.add(micros() ~/ 1000));
    await tester.pump(const Duration(milliseconds: 1100));
    // A slider that is dragged, between two beats and across one.
    for (var ms = 5; ms <= 200; ms += 5) {
      await client.update(late(ms));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 2000));
    final clicks = clicksOf(speaker);
    unawaited(client.stop());
    await tester.pump(const Duration(seconds: 1));
    final after = ticks.length;
    await tester.pump(const Duration(seconds: 1));
    client.dispose();
    await tester.pump(const Duration(seconds: 1));

    // 120 BPM: a click every 500 ms from the start, none lost or doubled.
    expect(clicks, [for (var i = 0; i < clicks.length; i++) i * 500]);
    expect(clicks.length, greaterThan(7));
    expect(ticks.take(3), [0, 500, 1000]);
    expect(ticks[3], inInclusiveRange(1500, 1700));
    expect(ticks.skip(4).take(3), [2200, 2700, 3200]);
    expect(ticks.length, after, reason: 'no tick after Stop');
  });

  testWidgets('through many tempo changes the screen shows every click', (
    tester,
  ) async {
    final from = tester.binding.clock.now();
    int micros() => tester.binding.clock.now().difference(from).inMicroseconds;
    final speaker = _Speaker()..played = () => micros() * 48 ~/ 1000;
    final client = UnifiedEnginePlaybackClient(
      sink: speaker,
      clockMicros: micros,
      uiScheduler: WallClockScheduler(stopwatch: FakeStopwatch(micros)),
    );
    final ticks = <({int ms, int index})>[];
    MetronomePlaybackConfig at(int bpm) => MetronomePlaybackConfig.fromState(
      MetronomeState.initial().copyWith(bpm: bpm),
    );
    await client.start(
      at(120),
      onTick: (tick) => ticks.add((ms: micros() ~/ 1000, index: tick.index)),
    );
    for (var i = 1; i <= 40; i++) {
      await tester.pump(Duration(milliseconds: 137 + i));
      await client.update(at(60 + i * 37 % 180));
    }
    await tester.pump(const Duration(seconds: 2));
    final end = micros() ~/ 1000;
    final clicks = clicksOf(speaker).where((ms) => ms <= end - 5).toList();
    unawaited(client.stop());
    client.dispose();
    await tester.pump(const Duration(seconds: 1));

    expect(ticks.length, clicks.length);
    final beats = MetronomeState.initial().accentBeats;
    for (final (i, tick) in ticks.indexed) {
      expect(tick.ms, closeTo(clicks[i], 1));
      expect(tick.index, i % beats, reason: 'no beat is skipped or repeated');
    }
  });

  testWidgets('a start while it plays leaves one click', (tester) async {
    final speaker = _Speaker();
    final from = tester.binding.clock.now();
    final client = UnifiedEnginePlaybackClient(
      sink: speaker,
      clockMicros: () =>
          tester.binding.clock.now().difference(from).inMicroseconds,
    );
    final config = MetronomePlaybackConfig.fromState(MetronomeState.initial());
    await client.start(config, onTick: (_) {});
    await tester.runAsync(() => client.start(config, onTick: (_) {}));
    expect(speaker.closed, 1);
    client.dispose();
    await tester.pump(const Duration(seconds: 1));
  });
}
