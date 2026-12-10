import 'dart:typed_data';

import 'package:flowgroove/services/audio/backing_engine.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_backing_engine.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/transport.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_voice_backend.dart';

/// Where the bars of a band that speeds up and eases off start, in seconds:
/// 2.0, 1.96, 1.9, 2.04 and 2.0 s long.
const starts = [0.0, 2.0, 3.96, 5.86, 7.9, 9.9];

BackingStems song({List<double>? barStarts = starts}) => BackingStems(
  stems: [Int16List(80000)],
  names: const ['Song'],
  sampleRate: 1000,
  renderBpm: 120,
  ticksPerBar: 4,
  intervalMicros: 500000,
  barStarts: barStarts,
);

/// A click on every beat, on bus 0.
class _Beats implements Track {
  @override
  Iterable<SeqHit> hits(
    Transport transport,
    double fromBeat,
    double toBeat,
  ) sync* {
    for (var beat = fromBeat.ceilToDouble(); beat < toBeat; beat++) {
      yield SeqHit(beat, length: 0.01, sample: 99);
    }
  }
}

void main() {
  late FakeVoiceBackend backend;
  late Sequencer sequencer;
  late SequencerDriver driver;
  late SequencerBackingEngine engine;
  var micros = 0;

  void playTo(double seconds) {
    while (backend.now < seconds) {
      backend.now = (backend.now + 0.1).clamp(0, seconds);
      micros = (backend.now * 1e6).round();
      driver.poke();
    }
  }

  List<PlayVoice> on(int bus) =>
      backend.live.values.where((voice) => voice.bus == bus).toList()
        ..sort((a, b) => a.at.compareTo(b.at));

  BackingCommand launch({
    required int atBar,
    required int fromBar,
    required int bars,
    bool loop = false,
    int token = 1,
  }) => BackingCommand(
    token: token,
    kind: BackingKind.launch,
    fromBar: fromBar,
    bars: bars,
    loop: loop,
    atBar: atBar,
  );

  setUp(() async {
    micros = 0;
    backend = FakeVoiceBackend();
    sequencer = Sequencer(backend)..tracks.add(_Beats());
    driver = SequencerDriver(sequencer, micros: () => micros);
    engine = SequencerBackingEngine(driver);
    await engine.load(song());
  });

  tearDown(() => engine.dispose());

  test('the click stays on a song whose bars are not all one length', () async {
    await engine.command(launch(atBar: 0, fromBar: 0, bars: 5));
    sequencer.start(bpm: 120, beatsPerBar: 4);
    playTo(9.5);

    final bars = on(1);
    expect(bars, hasLength(5));
    for (final (bar, voice) in bars.indexed) {
      // Each bar of the song at its own place, for its own length.
      expect(voice.at, closeTo(0.05 + starts[bar], 1e-9), reason: 'bar $bar');
      expect(voice.offset, closeTo(starts[bar], 1e-12));
      expect(voice.duration, closeTo(starts[bar + 1] - starts[bar], 1e-9));
    }
    // One bar ends on the instant the next begins: no gap, nothing twice.
    for (var bar = 0; bar + 1 < bars.length; bar++) {
      expect(
        bars[bar].at + bars[bar].duration!,
        closeTo(bars[bar + 1].at, 1e-9),
      );
    }
    // Four clicks to every bar of the song, evenly inside it.
    final clicks = on(0).where((click) => click.at < 0.05 + starts[5] - 1e-6);
    expect(clicks, hasLength(20));
    for (final (beat, click) in clicks.indexed) {
      final bar = beat ~/ 4;
      final length = starts[bar + 1] - starts[bar];
      expect(
        click.at,
        closeTo(0.05 + starts[bar] + beat % 4 / 4 * length, 1e-9),
        reason: 'beat $beat',
      );
    }
  });

  test('a pad further into the song plays from its own bar, in time', () async {
    // Song bars 3 and 4 in a loop from click bar 1 on.
    await engine.command(launch(atBar: 1, fromBar: 3, bars: 2, loop: true));
    sequencer.start(bpm: 120, beatsPerBar: 4);
    playTo(9);

    final transport = sequencer.transport;
    // The count-in bar is as long as the bar the song comes in with.
    expect(transport.timeOfBar(1), closeTo(0.05 + 2.04, 1e-9));
    expect(transport.timeOfBar(2), closeTo(0.05 + 4.08, 1e-9));
    expect(transport.timeOfBar(3), closeTo(0.05 + 6.08, 1e-9));
    final bars = on(1);
    expect(
      [for (final voice in bars.take(3)) voice.offset],
      [starts[3], starts[4], starts[3]],
    );
    expect(bars[0].at, closeTo(transport.timeOfBar(1), 1e-9));
    expect(bars[2].at, closeTo(transport.timeOfBar(3), 1e-9));
  });

  test('another pad while playing: its bars from the next bar line', () async {
    sequencer.start(bpm: 120, beatsPerBar: 4);
    await engine.command(launch(atBar: 0, fromBar: 0, bars: 5));
    playTo(1);
    // Bar 0 of the song is sounding; song bar 2 takes over on click bar 1.
    await engine.command(launch(atBar: 1, fromBar: 2, bars: 1, token: 2));
    playTo(5);

    final transport = sequencer.transport;
    expect(transport.timeOfBar(1), closeTo(2.05, 1e-9));
    expect(transport.timeOfBar(2), closeTo(2.05 + 1.9, 1e-9));
    final bars = on(1);
    expect([bars[0].offset, bars[1].offset], [starts[0], starts[2]]);
    expect(bars[1].at, closeTo(2.05, 1e-9));
    // After that one bar the song is silent and the click is at 120 again.
    expect(transport.barSeconds(2), 2);
  });

  test('past the last bar found the song goes on at that bar length', () async {
    await engine.command(launch(atBar: 0, fromBar: 5, bars: 2));
    sequencer.start(bpm: 120, beatsPerBar: 4);
    playTo(3);
    final bars = on(1);
    expect(bars[0].offset, closeTo(9.9, 1e-12));
    expect(bars[1].offset, closeTo(11.9, 1e-12));
    expect(bars[1].at, closeTo(2.05, 1e-9));
  });

  test('taking the song away gives the bars back to the click', () async {
    await engine.command(launch(atBar: 0, fromBar: 0, bars: 5));
    sequencer.start(bpm: 120, beatsPerBar: 4);
    playTo(3);
    await engine.clear();
    final transport = sequencer.transport;
    final bar = transport.barOfBeat(transport.beatAt(backend.now)) + 1;
    expect(
      transport.timeOfBar(bar + 3) - transport.timeOfBar(bar),
      closeTo(6, 1e-9),
    );
  });

  test('at another click tempo the song is silent and has no say', () async {
    await engine.command(launch(atBar: 0, fromBar: 0, bars: 5));
    sequencer.start(bpm: 100, beatsPerBar: 4);
    playTo(6);
    expect(on(1), isEmpty);
    expect(sequencer.transport.timeOfBar(2), closeTo(0.05 + 4.8, 1e-9));
  });

  test('a bar map that is not one is refused', () async {
    for (final bad in [
      [0.0],
      [0.0, 0.0],
      [1.0, 0.5],
      [0.0, double.nan],
    ]) {
      await expectLater(
        engine.load(song(barStarts: bad)),
        throwsArgumentError,
        reason: '$bad',
      );
    }
  });

  test('a song at one tempo is played exactly as before', () async {
    await engine.load(song(barStarts: null));
    await engine.command(launch(atBar: 0, fromBar: 0, bars: 3));
    sequencer.start(bpm: 120, beatsPerBar: 4);
    playTo(5);
    expect([for (final voice in on(1)) voice.offset], [0, 2, 4]);
    expect([for (final voice in on(1)) voice.at], [0.05, 2.05, 4.05]);
  });
}
