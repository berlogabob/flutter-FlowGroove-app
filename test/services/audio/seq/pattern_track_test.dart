import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/services/audio/midi/drum_map.dart';
import 'package:flowgroove/services/audio/seq/pattern_track.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/transport.dart';
import 'package:flutter_test/flutter_test.dart';

const kick = 36;
const snare = 38;
const hat = 42;

/// One bar of 16 steps: kick on 1 and 3, snare on 2 and 4, hats on the 8ths.
MidiPattern rock() => MidiPattern(
  name: 'rock',
  bars: 1,
  beatsPerBar: 4,
  stepsPerBeat: 4,
  hits: [
    for (final step in [0, 8]) MidiHit(step: step, note: kick, vel: 127),
    for (final step in [4, 12]) MidiHit(step: step, note: snare, vel: 127),
    for (var step = 0; step < 16; step += 2)
      MidiHit(step: step, note: hat, vel: 64),
  ],
);

const samples = {DrumLane.kick: 1, DrumLane.snare: 2, DrumLane.hatClosed: 3};

void main() {
  late Transport transport;
  late PatternTrack track;
  var firstBar = 0;

  setUp(() {
    firstBar = 0;
    transport = Transport()..start(0, bpm: 120, beatsPerBar: 4);
    track = PatternTrack(
      pattern: rock(),
      firstBar: () => firstBar,
      sampleFor: (lane) {
        final id = samples[lane];
        return id == null ? null : (id: id, seconds: 0.1 * id);
      },
    );
  });

  List<SeqHit> voices(double from, double to) => [
    for (final hit in track.hits(transport, from, to))
      if (hit.sample != null) hit,
  ];

  List<double> beatsOf(int sample, double from, double to) => [
    for (final hit in voices(from, to))
      if (hit.sample == sample) hit.beat,
  ];

  test('hits sit on their steps and the pattern loops at its own length', () {
    expect(beatsOf(1, 0, 8), [0, 2, 4, 6]);
    expect(beatsOf(2, 0, 8), [1, 3, 5, 7]);
    expect(beatsOf(3, 0, 2), [0, 0.5, 1, 1.5]);
  });

  test('speed stretches the pattern against the click', () {
    track.speed = 0.5;
    // Half speed: the one-bar pattern now takes two bars of the click.
    expect(beatsOf(1, 0, 16), [0, 4, 8, 12]);
    expect(beatsOf(2, 0, 8), [2, 6]);
  });

  test('a muted lane is skipped and velocity scales the gain', () {
    track.gains[DrumLane.hatClosed] = 0;
    expect(beatsOf(3, 0, 8), isEmpty);
    expect(beatsOf(1, 0, 4), [0, 2]);

    track.gains[DrumLane.hatClosed] = 1;
    final hatHit = voices(0, 0.1).firstWhere((hit) => hit.sample == 3);
    expect(hatHit.gain, closeTo(64 / 127, 1e-12));
    expect(hatHit.length, closeTo(0.3, 1e-12));
  });

  test('every step is reported, empty ones too', () {
    final steps = [
      for (final hit in track.hits(transport, 0, 1))
        if (hit.payload case DrumStep(:final index)) index,
    ];
    expect(steps, [0, 1, 2, 3]);
  });

  test('two ranges join without a gap or a double', () {
    List<(double, int?)> key(Iterable<SeqHit> hits) => [
      for (final hit in hits) (hit.beat, hit.sample),
    ];
    expect(
      key(track.hits(transport, 0, 3.3)) + key(track.hits(transport, 3.3, 7.9)),
      key(track.hits(transport, 0, 7.9)),
    );
  });

  test('it starts with the music, after the count-in', () {
    firstBar = 1;
    expect(beatsOf(1, 0, 8), [4, 6]);
  });

  test('added while playing it starts at its launch bar', () {
    track.launch = (run: transport.runs, bar: 2);
    expect(beatsOf(1, 0, 12), [8, 10]);
  });

  test('in a run that went on counting it starts with the run', () {
    // A phase reset: the count-in is long over, the new downbeat is bar 5.
    firstBar = 1;
    transport.start(0, bpm: 120, beatsPerBar: 4, firstBar: 5);
    expect(beatsOf(1, 0, 8), [0, 2, 4, 6]);
    expect(beatsOf(2, 0, 4), [1, 3]);
  });

  test('a launch bar from an earlier run is forgotten after a restart', () {
    track.launch = (run: transport.runs, bar: 17);
    transport.start(0, bpm: 120, beatsPerBar: 4);
    expect(beatsOf(1, 0, 4), [0, 2]);
  });
}
