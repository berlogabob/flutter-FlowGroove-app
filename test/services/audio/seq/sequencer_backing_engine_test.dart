import 'dart:typed_data';

import 'package:flowgroove/services/audio/backing_engine.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_backing_engine.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/soloud_backend.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_voice_backend.dart';

/// Two 80-second stems on a 120 bpm, 4/4 grid: a song bar is 2 s.
BackingStems stems({double bpm = 120, int intervalMicros = 500000}) =>
    BackingStems(
      stems: [Int16List(80000), Int16List(80000)],
      names: const ['Bass', 'Drums'],
      sampleRate: 1000,
      renderBpm: bpm,
      ticksPerBar: 4,
      intervalMicros: intervalMicros,
    );

BackingCommand launch({
  int atBar = 0,
  int fromBar = 0,
  int bars = 2,
  bool loop = true,
  int token = 1,
}) => BackingCommand(
  token: token,
  kind: BackingKind.launch,
  fromBar: fromBar,
  bars: bars,
  loop: loop,
  atBar: atBar,
);

BackingCommand stop({required int atBar, int token = 2}) =>
    BackingCommand(token: token, kind: BackingKind.stop, atBar: atBar);

void main() {
  late FakeVoiceBackend backend;
  late Sequencer sequencer;
  late SequencerDriver driver;
  late SequencerBackingEngine engine;
  late List<String> states;
  late List<int> bars;
  var micros = 0;

  /// The click starts: bar `b` begins at 0.05 + 2 b seconds.
  void startClick() => sequencer.start(bpm: 120, beatsPerBar: 4);

  /// Moves the clocks to [seconds], pumping every 100 ms on the way.
  void playTo(double seconds) {
    while (backend.now < seconds) {
      backend.now = (backend.now + 0.1).clamp(0, seconds);
      micros = (backend.now * 1e6).round();
      driver.poke();
    }
  }

  /// Voices of the first stem that will sound, by start time.
  List<PlayVoice> bass() =>
      backend.live.values.where((voice) => voice.bus == 1).toList()
        ..sort((a, b) => a.at.compareTo(b.at));

  setUp(() async {
    micros = 0;
    backend = FakeVoiceBackend();
    sequencer = Sequencer(backend);
    driver = SequencerDriver(sequencer, micros: () => micros);
    engine = SequencerBackingEngine(driver);
    states = [];
    bars = [];
    engine.states.listen(
      (state) => states.add('${state.token} ${state.kind.name} ${state.bar}'),
    );
    engine.bars.listen(bars.add);
    await engine.load(stems());
  });

  tearDown(() => engine.dispose());

  test(
    'a launch plays every stem from the song bar, on the click bar',
    () async {
      startClick();
      await engine.command(launch(atBar: 3, fromBar: 5));
      playTo(5);

      final first = backend.live.values.where((voice) => voice.at < 7).toList();
      expect(first, hasLength(2));
      for (final voice in first) {
        expect(voice.at, closeTo(6.05, 1e-9));
        expect(voice.offset, 10);
        expect(voice.duration, closeTo(2, 1e-9));
      }
      expect(first.map((voice) => voice.bus), unorderedEquals([1, 2]));
    },
  );

  test('a two-bar loop wraps the song while the transport goes on', () async {
    startClick();
    await engine.command(launch(fromBar: 4));
    playTo(9);

    expect(bass().take(5).map((voice) => voice.offset), [8, 10, 8, 10, 8]);
    for (final (bar, voice) in bass().take(5).indexed) {
      expect(voice.at, closeTo(0.05 + 2 * bar, 1e-9));
    }
  });

  test('a stop lets the sounding bar finish and takes back the rest', () async {
    startClick();
    await engine.command(launch());
    playTo(0.5);
    await engine.command(stop(atBar: 1));
    playTo(8);

    expect(bass().map((voice) => voice.at), [closeTo(0.05, 1e-9)]);
    expect(states, ['1 queued 0', '1 playing 0', '2 queued 1', '2 stopped 1']);
    // Bar 0 was left to play out.
    expect(backend.events.whereType<StopVoice>(), isEmpty);
  });

  test(
    'a stop on a bar the mixer has begun but nobody heard cuts it',
    () async {
      startClick();
      await engine.command(launch());
      // Bar 1 starts at 2.05: too near to take back, and not heard yet.
      playTo(2.03);
      await engine.command(stop(atBar: 1));
      expect(states.last, '2 queued 1');

      final cuts = backend.events.whereType<StopVoice>().toList();
      expect(cuts, hasLength(2));
      for (final cut in cuts) {
        expect(backend.live[cut.voice]!.at, closeTo(2.05, 1e-9));
      }
      playTo(8);
      expect(states.last, '2 stopped 1');
      expect(bass().map((voice) => voice.at), [
        closeTo(0.05, 1e-9),
        closeTo(2.05, 1e-9),
      ]);
    },
  );

  test(
    'a cancelled launch whose bar has begun is cut, the old one goes on',
    () async {
      startClick();
      await engine.command(launch());
      playTo(1.5);
      await engine.command(launch(atBar: 1, fromBar: 6, token: 2));
      playTo(2.03);
      await engine.command(
        const BackingCommand(
          token: 3,
          kind: BackingKind.cancel,
          fromBar: 2,
          atBar: 0,
        ),
      );
      final cuts = backend.events.whereType<StopVoice>().toList();
      expect(cuts.map((cut) => backend.live[cut.voice]!.offset), [12, 12]);

      playTo(7);
      // Bar 2 and 3 are the first loop again.
      expect(bass().skip(2).take(2).map((voice) => voice.offset), [0, 2]);
    },
  );

  test('a newer command replaces older ones waiting for a later bar', () async {
    startClick();
    await engine.command(launch());
    playTo(0.5);
    // A mode switch: the rest of the pass at bar 1, then its loop at bar 2.
    await engine.command(
      launch(atBar: 1, fromBar: 4, bars: 1, loop: false, token: 2),
    );
    await engine.command(launch(atBar: 2, fromBar: 4, token: 3));
    // Then another pad, for bar 1.
    await engine.command(launch(atBar: 1, fromBar: 8, token: 4));
    playTo(9);

    expect(bass().take(5).map((voice) => voice.offset), [0, 16, 18, 16, 18]);
    expect(states.where((state) => state.startsWith('4 ')), [
      '4 queued 1',
      '4 playing 1',
    ]);
    // Neither of the two it replaced ever plays.
    expect(states.where((state) => state.contains(' playing ')), [
      '1 playing 0',
      '4 playing 1',
    ]);
  });

  test('bars join on one frame at a tempo whose grid is rounded', () async {
    // 130 bpm: a tick is 461538.46 us and comes in as 461538, so the grid's
    // bar is a hair shorter than the click's.
    await engine.load(stems(bpm: 130, intervalMicros: 461538));
    sequencer.start(bpm: 130, beatsPerBar: 4);
    await engine.command(launch(bars: 30, loop: false));
    playTo(60);

    final frames = [
      for (final voice in bass())
        voiceFrames(
          voice,
          engineRate: 44100,
          sampleRate: 44100,
          late: SoLoudBackend.mixerDelay,
        ),
    ];
    expect(frames.length, 30);
    for (var k = 0; k + 1 < frames.length; k++) {
      // Cut one frame after the next start: SoLoud's one-frame delay.
      expect(frames[k].stop, frames[k + 1].start + 1, reason: 'bar $k');
      expect(
        frames[k + 1].seek - frames[k].seek,
        frames[k + 1].start - frames[k].start,
        reason: 'bar $k',
      );
    }
  });

  test('a stop on the bar that is sounding cuts it at once', () async {
    startClick();
    await engine.command(launch());
    playTo(0.5);
    await engine.command(stop(atBar: 0));

    expect(states, ['1 queued 0', '1 playing 0', '2 queued 0', '2 stopped 0']);
    final cuts = backend.events.whereType<StopVoice>().toList();
    expect(cuts, hasLength(2));
    for (final cut in cuts) {
      expect(cut.at, closeTo(0.5 + Sequencer.minLead, 1e-9));
      expect(cut.fade, greaterThan(0));
      expect(backend.live[cut.voice]!.at, closeTo(0.05, 1e-9));
    }
    playTo(8);
    expect(bass().map((voice) => voice.at), [closeTo(0.05, 1e-9)]);
  });

  test('a launch on a bar that has begun comes in on the next one', () async {
    startClick();
    playTo(0.5);
    await engine.command(launch(fromBar: 4));
    expect(states, ['1 queued 0', '1 playing 0']);
    playTo(5);

    // Bar 1 of the click is the second bar of the loop.
    expect(bass().first.at, closeTo(2.05, 1e-9));
    expect(bass().take(3).map((voice) => voice.offset), [10, 8, 10]);
    expect(backend.events.whereType<StopVoice>(), isEmpty);
  });

  test('a run that does not loop ends by itself and says so', () async {
    startClick();
    await engine.command(launch(atBar: 1, loop: false, token: 7));
    expect(states, ['7 queued 1']);
    playTo(2.5); // bar 1 has started
    expect(states.last, '7 playing 1');
    playTo(7); // bar 3 has started: the two bars are over
    expect(states.last, '7 stopped 3');
    expect(bass().map((voice) => voice.offset), [0, 2]);
  });

  test('a later launch takes over on its own bar', () async {
    startClick();
    await engine.command(launch());
    playTo(0.5);
    await engine.command(launch(atBar: 2, fromBar: 6, token: 3));
    playTo(7);

    expect(bass().take(4).map((voice) => voice.offset), [0, 2, 12, 14]);
    expect(states, containsAllInOrder(['1 playing 0', '3 playing 2']));
  });

  test('a cancel removes a queued launch before it plays', () async {
    startClick();
    await engine.command(launch(atBar: 1, bars: 4, loop: false));
    await engine.command(
      launch(atBar: 5, fromBar: 4, bars: 4, loop: false, token: 2),
    );
    // fromBar carries the token to drop.
    await engine.command(
      const BackingCommand(
        token: 3,
        kind: BackingKind.cancel,
        fromBar: 2,
        atBar: 0,
      ),
    );
    playTo(14);

    expect(bass().map((voice) => voice.offset), [0, 2, 4, 6]);
    expect(states.where((state) => state.startsWith('2 ')), ['2 queued 5']);
  });

  test('out of tempo the backing is silent, and bars still count', () async {
    startClick();
    await engine.command(launch());
    playTo(1);
    sequencer.edit((at, _) => sequencer.transport.setTempo(121, at: at));
    playTo(7);

    expect(bass().map((voice) => voice.at), [closeTo(0.05, 1e-9)]);
    expect(bars, containsAllInOrder([0, 1, 2]));
  });

  test('bars are reported when they are heard', () async {
    startClick();
    await engine.command(launch());
    expect(bars, isEmpty);
    playTo(4.1);
    expect(bars, [0, 1, 2]);
  });

  test('a new transport run starts clean', () async {
    startClick();
    await engine.command(launch());
    playTo(4.5);
    sequencer.stop();
    // The transport provider sends its stop after the click has stopped.
    await engine.command(stop(atBar: 2, token: 5));
    expect(states.last, '5 stopped 2');

    // Next run: the launch arrives before the click starts.
    await engine.command(launch(fromBar: 6, token: 8));
    backend.now = 20;
    startClick();
    playTo(26);

    final later = bass().where((voice) => voice.at > 20).toList();
    expect(later.take(3).map((voice) => voice.offset), [12, 14, 12]);
    // Nothing from the first run stops or replaces it at an old bar number.
    expect(states.where((state) => state.startsWith('8 ')), [
      '8 queued 0',
      '8 playing 0',
    ]);
  });

  test('what an earlier run was playing stays out of the next', () async {
    startClick();
    await engine.command(launch());
    playTo(4.5);
    sequencer.stop();
    bars.clear();

    backend.now = 20;
    startClick();
    playTo(26);

    expect(bass().where((voice) => voice.at > 20), isEmpty);
    expect(bars, [0, 1, 2]);
    // The transport was restarted with no stop sent: the owner is told.
    expect(states, ['1 queued 0', '1 playing 0', '1 stopped 2']);
  });

  test(
    'after a restart that goes on counting, pads land on the new bars',
    () async {
      startClick();
      await engine.command(launch());
      playTo(4.5);
      // A phase reset: stop and start, the new downbeat is bar 3.
      sequencer
        ..stop()
        ..start(bpm: 120, beatsPerBar: 4, firstBar: 3);
      bars.clear();
      playTo(5);
      expect(bars, [3]);
      expect(states.last, '1 stopped 2');

      // Bar 3 began at 4.55; the pad asked for bar 4 plays at 6.55.
      await engine.command(launch(atBar: 4, fromBar: 6, token: 9));
      playTo(9);
      final after = bass().where((voice) => voice.at > 4.5).toList();
      expect(after.first.at, closeTo(6.55, 1e-9));
      expect(after.first.offset, 12);
      expect(states.last, '9 playing 4');
    },
  );

  test('a song between two whole tempos holds the click at its own', () async {
    // 119.6 bpm: a bar is 2.006689 s. The click is set to 120.
    const bar = 240 / 119.6;
    await engine.load(stems(bpm: 119.6, intervalMicros: 501672));
    startClick();
    expect(sequencer.transport.bpm, 119.6);

    await engine.command(launch(atBar: 1, fromBar: 40, bars: 4));
    playTo(9);
    final played = bass().take(3).toList();
    for (final (k, voice) in played.indexed) {
      expect(voice.at, closeTo(0.05 + (1 + k) * bar, 1e-9));
      // Read at the song's own bar 40, not at 40 bars of a 120 click.
      expect(voice.offset, closeTo((40 + k) * bar, 1e-9));
    }

    // A tempo asked of the click does not move a recorded song.
    sequencer.edit((at, _) => sequencer.transport.setTempo(121, at: at));
    expect(sequencer.transport.bpm, 119.6);

    await engine.clear();
    expect(sequencer.transport.bpm, 121);
  });

  test('stems at a whole tempo leave the tempo to the click', () async {
    startClick();
    expect(sequencer.transport.lockedBpm, isNull);
    sequencer.edit((at, _) => sequencer.transport.setTempo(121, at: at));
    expect(sequencer.transport.bpm, 121);
  });

  test('a stop before the click starts calls off the launch', () async {
    await engine.command(launch());
    await engine.command(stop(atBar: 0));
    expect(states, ['1 queued 0', '2 stopped 0']);

    startClick();
    playTo(5);
    expect(bass(), isEmpty);
  });

  test('clearing the stems cuts what is sounding', () async {
    startClick();
    await engine.command(launch());
    playTo(0.5);
    await engine.clear();

    expect(backend.events.whereType<StopVoice>(), hasLength(2));
    playTo(5);
    expect(bass().map((voice) => voice.at), [closeTo(0.05, 1e-9)]);
    expect(bars, [0]);
  });

  test('a stem gain goes to its bus, and clear frees the stems', () async {
    engine.setGain(1, 0.25);
    expect(backend.busGains, {2: 0.25});
    expect(() => engine.setGain(2, 1), throwsArgumentError);

    expect(backend.loaded, hasLength(2));
    await engine.clear();
    expect(backend.loaded, isEmpty);
    expect(sequencer.tracks, isEmpty);
  });

  test('stems are asked for at the rate of the mixer', () async {
    backend.sampleRate = 48000;
    expect(await engine.engineSampleRate(), 48000);
  });

  test('a stereo stem is loaded with both its channels', () async {
    await engine.load(
      BackingStems(
        stems: [Int16List(8000), Int16List(4000)],
        names: const ['Song', 'Drums'],
        sampleRate: 1000,
        renderBpm: 120,
        ticksPerBar: 4,
        intervalMicros: 500000,
        channels: const [2, 1],
      ),
    );
    // Four seconds each: 4000 frames of two channels, 4000 of one.
    expect(backend.loaded.values.map((sample) => sample.channels), [2, 1]);
    expect(backend.loaded.values.map((sample) => sample.frames), [4000, 4000]);
  });

  test('a load that fails half way frees what it had loaded', () async {
    backend.failLoad = backend.loadCount + 2;
    await expectLater(engine.load(stems()), throwsStateError);
    expect(backend.loaded, isEmpty);
    expect(sequencer.tracks, isEmpty);
  });

  test('stems on a grid that cannot be played are refused', () {
    expect(engine.load(stems(bpm: 0)), throwsArgumentError);
  });
}
