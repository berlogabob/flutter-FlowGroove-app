import 'dart:typed_data';

import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/services/audio/backing_engine.dart';
import 'package:flowgroove/services/audio/backing_engine_factory.dart';
import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flowgroove/services/audio/web_audio_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_stopwatch.dart';

class RecordingAudioEngine extends AudioEngine {
  final times = <double>[];

  @override
  double outputLatency = 0;

  @override
  void scheduleClick({
    required double atTime,
    required String waveType,
    required double volume,
    required double frequency,
  }) {
    times.add(atTime);
  }

  @override
  void cancelScheduled() => times.clear();
}

class FakeWebAudioClient extends WebAudioMetronomeAudioClient {
  @override
  final RecordingAudioEngine engine = RecordingAudioEngine();

  @override
  Future<void> initialize() async {}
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

MetronomePlaybackConfig config({
  int bpm = 121,
  int countInBars = 0,
  double volume = 0.5,
  String waveType = 'sine',
  int beats = 4,
  ClickGrid? grid,
}) => MetronomePlaybackConfig(
  bpm: bpm,
  accentBeats: beats,
  regularBeats: 3,
  beatModes: const [
    [BeatMode.accent, BeatMode.normal, BeatMode.normal],
    [BeatMode.normal, BeatMode.normal, BeatMode.normal],
    [BeatMode.normal, BeatMode.normal, BeatMode.normal],
    [BeatMode.normal, BeatMode.normal, BeatMode.normal],
  ],
  waveType: waveType,
  volume: volume,
  accentEnabled: true,
  accentFrequency: 1600,
  beatFrequency: 800,
  accentBeatFrequency: 2000,
  hapticsEnabled: false,
  countInBars: countInBars,
  grid: grid,
);

class _BackingClock implements BackingClock {
  _BackingClock(this._client, this._now);

  final WebAudioLookaheadPlaybackClient _client;
  final double Function() _now;

  @override
  double get currentTime => _now();
  @override
  double get bpm => 121;
  @override
  double barTimeSeconds(int bar) => _client.barTimeSeconds(bar);
}

class _BackingSources implements BackingSourceFactory {
  final started = <double>[];

  @override
  int get sampleRate => 1000;
  @override
  void load(BackingStems stems) {}
  @override
  BackingSource start(int stem, double atTime, double offset, double duration) {
    started.add(atTime);
    return _BackingSource();
  }

  @override
  void setGain(int stem, double gain) {}
  @override
  void clear() {}
}

class _BackingSource implements BackingSource {
  @override
  void stop(double atTime) {}
}

void main() {
  late FakeWebAudioClient audio;
  late WebAudioLookaheadPlaybackClient client;
  late double now;

  setUp(() {
    now = 12.5;
    audio = FakeWebAudioClient();
    client = WebAudioLookaheadPlaybackClient(
      webAudioClient: audio,
      hapticsClient: FakeHapticsClient(),
      clock: () => now,
    );
  });

  tearDown(() => client.dispose());

  testWidgets('bar times share the pump grid without accumulated rounding', (
    tester,
  ) async {
    final playbackConfig = config();
    final interval = playbackConfig.interval.inMicroseconds / 1e6;
    await client.start(playbackConfig, onTick: (_) {});

    // At once, with a lead too short to notice.
    expect(client.epochSeconds, now + 0.05);
    expect(client.barTimeSeconds(0), client.epochSeconds);
    expect(client.ticksPerBar, playbackConfig.totalTicks);
    expect(client.tickIntervalSeconds, interval);
    expect(
      client.barTimeSeconds(4),
      client.epochSeconds + 4 * playbackConfig.totalTicks * interval,
    );
    for (var tick = 0; tick < audio.engine.times.length; tick++) {
      expect(audio.engine.times[tick], client.epochSeconds + tick * interval);
    }

    for (final bar in [4, 10000]) {
      now = client.barTimeSeconds(bar);
      audio.engine.times.clear();
      await tester.pump(const Duration(milliseconds: 100));
      expect(audio.engine.times.first, client.barTimeSeconds(bar));
    }
    await client.stop();
  });

  testWidgets('count-in bars occupy transport bars on the same grid', (
    tester,
  ) async {
    await client.start(config(countInBars: 1), onTick: (_) {});

    expect(client.barTimeSeconds(0), client.epochSeconds);
    expect(audio.engine.times.first, client.barTimeSeconds(0));
    await client.stop();
  });

  testWidgets('tempo-neutral updates preserve the grid', (tester) async {
    await client.start(config(), onTick: (_) {});
    final epoch = client.epochSeconds;
    final barFour = client.barTimeSeconds(4);
    final interval = client.tickIntervalSeconds;

    now += 0.75;
    await client.update(config(volume: 0.2, waveType: 'triangle'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(client.epochSeconds, epoch);
    expect(client.tickIntervalSeconds, interval);
    expect(client.barTimeSeconds(4), barFour);
    await client.stop();
  });

  testWidgets('tempo updates retain the next tick and resetPhase reanchors', (
    tester,
  ) async {
    await client.start(config(), onTick: (_) {});
    // Between the third tick and the fourth.
    now = audio.engine.times[2] + 0.01;
    final nextTick = audio.engine.times[3];
    final fasterConfig = config(bpm: 180);
    await client.update(fasterConfig);
    expect(audio.engine.times.first, closeTo(nextTick, 1e-12));
    expect(
      audio.engine.times[1] - audio.engine.times.first,
      closeTo(fasterConfig.interval.inMicroseconds / 1e6, 1e-12),
    );

    // The bar after the one playing now, on the grid before the reset.
    final barSeconds = client.ticksPerBar * client.tickIntervalSeconds;
    final nextBar = ((now - client.epochSeconds) / barSeconds).floor() + 1;
    expect(nextBar, greaterThan(0));
    await client.resetPhase(fasterConfig);
    // The new downbeat lands one tick from now, and the bar count carries on
    // from there: the backing queues its pads by that count.
    expect(
      client.barTimeSeconds(nextBar),
      closeTo(now + client.tickIntervalSeconds, 1e-9),
    );
    expect(client.barTimeSeconds(0), client.epochSeconds);
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      audio.engine.times.first,
      closeTo(client.barTimeSeconds(nextBar), 1e-9),
    );
    await client.stop();
  });

  for (final bpm in [60, 600]) {
    testWidgets('lookahead covers two bars or three seconds at $bpm BPM', (
      tester,
    ) async {
      await client.start(config(bpm: bpm), onTick: (_) {});

      expect(client.lookaheadSeconds, greaterThanOrEqualTo(3));
      expect(
        client.lookaheadSeconds,
        greaterThanOrEqualTo(
          2 * client.ticksPerBar * client.tickIntervalSeconds,
        ),
      );
      // The next tick lies at or beyond the horizon: the pump filled it.
      expect(
        audio.engine.times.last + client.tickIntervalSeconds,
        greaterThanOrEqualTo(now + client.lookaheadSeconds),
      );
      await client.stop();
    });
  }

  group('on a running clock', () {
    late double Function() seconds;
    late bool frozen;
    late double frozenAt;
    final ticks = <({double at, MetronomePlaybackTick tick})>[];
    final stops = <ClickStopReason?>[];

    /// A context whose clock runs with the test's, from 0, until [frozen].
    void setUpClient(WidgetTester tester) {
      final from = tester.binding.clock.now();
      int micros() =>
          tester.binding.clock.now().difference(from).inMicroseconds;
      seconds = () => micros() / 1e6;
      frozen = false;
      frozenAt = 0;
      ticks.clear();
      stops.clear();
      client = WebAudioLookaheadPlaybackClient(
        webAudioClient: audio,
        hapticsClient: FakeHapticsClient(),
        clock: () => frozen ? frozenAt : seconds(),
        scheduler: WallClockScheduler(stopwatch: FakeStopwatch(micros)),
      );
    }

    Future<void> start(MetronomePlaybackConfig config) => client.start(
      config,
      onTick: (tick) => ticks.add((at: seconds(), tick: tick)),
      onStopped: ([reason]) => stops.add(reason),
    );

    testWidgets('sound the browser never lets start is called blocked', (
      tester,
    ) async {
      setUpClient(tester);
      frozen = true;
      await start(config());
      await tester.pump(const Duration(seconds: 2));

      expect(ticks, isEmpty, reason: 'no beat without sound');
      expect(stops, [ClickStopReason.blocked]);
      expect(audio.engine.times, isEmpty);
    });

    testWidgets('sound taken away in mid-play stops the beat and says so', (
      tester,
    ) async {
      setUpClient(tester);
      await start(config());
      await tester.pump(const Duration(seconds: 1));
      frozenAt = seconds();
      frozen = true;
      final reported = ticks.length;
      await tester.pump(const Duration(seconds: 2));

      expect(ticks, hasLength(reported));
      expect(stops, [ClickStopReason.interrupted]);
    });

    testWidgets('a short silence of the browser does not end the click', (
      tester,
    ) async {
      setUpClient(tester);
      frozen = true;
      await start(config());
      await tester.pump(const Duration(milliseconds: 500));
      expect(ticks, isEmpty);
      frozen = false;
      await tester.pump(const Duration(seconds: 1));

      expect(ticks, isNotEmpty);
      expect(stops, isEmpty);
      await client.stop();
    });

    testWidgets('a tick is reported when a slow output lets it be heard', (
      tester,
    ) async {
      setUpClient(tester);
      audio.engine.outputLatency = 0.2;
      await start(config(bpm: 60));
      await tester.pump(const Duration(seconds: 1));

      expect(ticks.first.at, closeTo(0.25, 0.002));
      await client.stop();
    });

    testWidgets('fewer beats in a bar keep the count of bars', (tester) async {
      setUpClient(tester);
      await start(config(bpm: 240)); // a bar a second
      await tester.pump(const Duration(milliseconds: 2100));
      final next = client.barTimeSeconds(3);
      await client.update(config(bpm: 240, beats: 3));

      // Bar 2 is playing and ends one beat earlier.
      expect(client.barTimeSeconds(3), closeTo(next - 0.25, 1e-4));
      await client.stop();
    });

    testWidgets('a click that leaves the shared beat returns on a bar line', (
      tester,
    ) async {
      setUpClient(tester);
      var off = 0;
      await start(
        config(
          bpm: 240,
          grid: (startMs: 0, nowMs: () => (seconds() * 1000).round() + off),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(client.barTimeSeconds(1), closeTo(1, 0.001));
      off = 20;
      // The first two seconds of readings still hold the old time.
      await tester.pump(const Duration(seconds: 5));

      expect(client.barTimeSeconds(7), closeTo(6.98, 0.001));
      final offGrid = ticks.where(
        (t) => (t.at * 12).round() / 12 - t.at > 0.01,
      );
      expect(offGrid.first.tick.index, 0);
      expect(stops, isEmpty);
      await client.stop();
    });

    testWidgets('a click far off the shared beat joins it again at once', (
      tester,
    ) async {
      setUpClient(tester);
      var off = 0;
      await start(
        config(
          bpm: 240,
          grid: (startMs: 0, nowMs: () => (seconds() * 1000).round() + off),
        ),
      );
      await tester.pump(const Duration(milliseconds: 500));
      off = 5600;
      await tester.pump(const Duration(milliseconds: 200));

      expect(client.barTimeSeconds(7), closeTo(1.4, 0.001));
      await client.stop();
    });

    testWidgets('a pad on the first bar starts with the first click', (
      tester,
    ) async {
      setUpClient(tester);
      final sources = _BackingSources();
      final backing = WebBackingScheduler(
        clock: _BackingClock(client, seconds),
        sources: sources,
      );
      client.onGridMoved = backing.pump;
      await backing.load(
        BackingStems(
          sampleRate: 1000,
          names: const ['drums'],
          stems: [Int16List(4000)],
          ticksPerBar: 12,
          intervalMicros: config().interval.inMicroseconds,
          renderBpm: 121,
        ),
      );
      // As the transport does: the pad is asked for before the click runs.
      final starting = start(config());
      await backing.command(
        const BackingCommand(
          token: 1,
          kind: BackingKind.launch,
          bars: 2,
          atBar: 0,
        ),
      );
      await starting;

      expect(sources.started.first, client.barTimeSeconds(0));
      await client.stop();
      await backing.dispose();
    });
  });
}
