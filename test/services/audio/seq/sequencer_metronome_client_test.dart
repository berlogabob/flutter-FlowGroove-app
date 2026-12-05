import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/sequencer_metronome_client.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_voice_backend.dart';

class RecordingHaptics implements MetronomeHapticsClient {
  final calls = <String>[];

  @override
  void heavyClick() => calls.add('heavy');
  @override
  void mediumClick() => calls.add('medium');
  @override
  void tick() => calls.add('tick');
  @override
  void lightImpact() => calls.add('light');
}

MetronomePlaybackConfig config({
  int bpm = 120,
  int beats = 4,
  int perBeat = 1,
  double volume = 0.5,
  bool haptics = false,
  int countInBars = 0,
}) => MetronomePlaybackConfig(
  bpm: bpm,
  accentBeats: beats,
  regularBeats: perBeat,
  beatModes: [
    for (var beat = 0; beat < beats; beat++)
      [
        if (beat == 0) BeatMode.accent else BeatMode.normal,
        for (var sub = 1; sub < perBeat; sub++) BeatMode.normal,
      ],
  ],
  waveType: 'sine',
  volume: volume,
  accentEnabled: true,
  accentFrequency: 1600,
  beatFrequency: 800,
  accentBeatFrequency: 2000,
  hapticsEnabled: haptics,
  countInBars: countInBars,
);

class _NoDevice extends FakeVoiceBackend {
  @override
  Future<void> ensureReady() async => throw StateError('no output device');
}

void main() {
  late FakeVoiceBackend backend;
  late RecordingHaptics haptics;
  late SequencerMetronomeClient client;
  late SequencerDriver driver;
  late List<MetronomePlaybackTick> ticks;
  var micros = 0;

  setUp(() {
    micros = 0;
    backend = FakeVoiceBackend();
    haptics = RecordingHaptics();
    ticks = [];
    driver = SequencerDriver(Sequencer(backend), micros: () => micros);
    client = SequencerMetronomeClient(driver, haptics: haptics);
  });

  /// Lets [seconds] pass on the audio clock, the wall clock and the timers.
  Future<void> run(WidgetTester tester, double seconds) async {
    for (var step = 0; step < (seconds * 100).round(); step++) {
      backend.now += 0.01;
      micros += 10000;
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> start(MetronomePlaybackConfig c) =>
      client.start(c, onTick: ticks.add);

  List<int> indexes() => [for (final tick in ticks) tick.index];

  testWidgets('starts on the downbeat and reports ticks as they are heard', (
    tester,
  ) async {
    await start(config());
    // One click sample for the accent pitch, one for the other beats.
    expect(backend.loaded, hasLength(2));
    expect(ticks, isEmpty);

    await run(tester, 1.2); // clicks at 0.05, 0.55 and 1.05 s
    expect(indexes(), [0, 1, 2]);
    await client.stop();
  });

  testWidgets('a tempo change carries on from the beat that is sounding', (
    tester,
  ) async {
    await start(config());
    await run(tester, 1.2);
    await client.update(config(bpm: 60));
    await run(tester, 2.5);

    // Beat 3 follows beat 2: the bar is not started again.
    expect(indexes().take(5), [0, 1, 2, 3, 0]);
    final times = backend.startTimes;
    expect(times[4] - times[3], closeTo(1, 1e-9));
    await client.stop();
  });

  testWidgets('a volume change loads the new click and plays it', (
    tester,
  ) async {
    await start(config());
    final first = backend.loaded.keys.toSet();
    await run(tester, 0.3);
    await client.update(config(volume: 0.8));
    await run(tester, 1);

    final later = backend.live.values.where((voice) => voice.at > 0.4);
    expect(later, isNotEmpty);
    expect(
      later.map((voice) => voice.sample).toSet().intersection(first),
      isEmpty,
    );

    // Only the sounds of the config in use stay loaded. (A real backend
    // frees a sample only after the voices already using it have ended.)
    expect(backend.loaded.keys.toSet().intersection(first), isEmpty);
    expect(backend.loaded, hasLength(2));
    await client.stop();
  });

  testWidgets('of several quick changes only the newest is loaded', (
    tester,
  ) async {
    await start(config());
    final changes = [
      client.update(config(volume: 0.6)),
      client.update(config(volume: 0.7)),
      client.update(config(volume: 0.9)),
    ];
    await Future.wait(changes);

    // 2 at start, 2 for 0.6 (already loading), 2 for 0.9; none for 0.7.
    expect(backend.loadCount, 6);
    await client.stop();
  });

  testWidgets('a change made while the start is still loading is applied', (
    tester,
  ) async {
    final starting = start(config());
    final changing = client.update(config(bpm: 60));
    await starting;
    await changing;
    await run(tester, 2.5);

    final times = backend.startTimes;
    expect(times[2] - times[1], closeTo(1, 1e-9));
    await client.stop();
  });

  testWidgets('a start that fails reports stopped instead of silence', (
    tester,
  ) async {
    final broken = SequencerMetronomeClient(
      SequencerDriver(Sequencer(_NoDevice()), micros: () => micros),
    );
    var stopped = 0;
    await broken.start(config(), onTick: ticks.add, onStopped: () => stopped++);
    expect(stopped, 1);
    await run(tester, 0.5);
    expect(ticks, isEmpty);
  });

  testWidgets('ticks reported together after a stall give one buzz', (
    tester,
  ) async {
    await start(config(haptics: true));
    // The app hangs for 1.2 s: clicks at 0.05, 0.55 and 1.05 s have sounded.
    backend.now += 1.2;
    micros += 1200000;
    await tester.pump(const Duration(milliseconds: 30));
    expect(indexes(), [0, 1, 2]);
    expect(haptics.calls, hasLength(1));
    await client.stop();
  });

  testWidgets('stop takes back pending clicks and ends the reporting', (
    tester,
  ) async {
    await start(config());
    await run(tester, 0.3);
    await client.stop();

    expect(backend.live.values.map((voice) => voice.at), [0.05]);
    final heard = ticks.length;
    await run(tester, 2);
    expect(ticks, hasLength(heard));
    expect(backend.events.whereType<PlayVoice>().last.at, lessThan(2.3));
  });

  testWidgets('haptics follow the beat mode', (tester) async {
    await start(config(perBeat: 2, haptics: true));
    await run(
      tester,
      1.2,
    ); // beat 0, its off-beat, beat 1, its off-beat, beat 2
    expect(haptics.calls, ['heavy', 'tick', 'medium', 'tick', 'medium']);
    await client.stop();
  });

  testWidgets('a phase reset restarts on the downbeat with no count-in', (
    tester,
  ) async {
    await start(config(countInBars: 1));
    await run(tester, 0.7);
    expect(indexes(), [0, 1]);
    expect(ticks.map((tick) => tick.isCountIn), [true, true]);

    ticks.clear();
    await client.resetPhase(config(countInBars: 1));
    await run(tester, 0.7);
    expect(indexes(), [0, 1]);
    expect(ticks.map((tick) => tick.isCountIn), [false, false]);
    await client.stop();
  });

  testWidgets('a phase reset goes on counting bars', (tester) async {
    await start(config());
    final transport = driver.sequencer.transport;
    // Bars begin at 0.05, 2.05 and 4.05: bar 2 is the one being heard.
    await run(tester, 4.7);
    expect(transport.firstBar, 0);

    final run1 = transport.runs;
    await client.resetPhase(config());
    // Its downbeat is bar 3, as the bar count the app keeps will say.
    expect(transport.runs, run1 + 1);
    expect(transport.firstBar, 3);
    expect(transport.barOfBeat(0), 3);
    await client.stop();
  });
}
