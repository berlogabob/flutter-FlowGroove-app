import 'package:flowgroove/services/audio/seq/transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Transport transport;

  setUp(() => transport = Transport()..start(10, bpm: 120, beatsPerBar: 4));

  test('beat 0 sounds at the start time and beats are 60 / bpm apart', () {
    expect(transport.timeOfBeat(0), 10);
    expect(transport.timeOfBeat(4), 12);
    expect(transport.beatAt(11), 2);
  });

  test('a tempo change keeps the beat that is sounding in place', () {
    const at = 11.25; // beat 2.5
    transport.setTempo(60, at: at);
    expect(transport.beatAt(at), 2.5);
    // Half a beat left to beat 3, now at one second per beat.
    expect(transport.timeOfBeat(3), closeTo(at + 0.5, 1e-12));
  });

  test('many tempo changes never move the position', () {
    var time = 10.0;
    var beat = 0.0;
    for (final bpm in [97.0, 121.0, 60.0, 240.0, 133.0, 121.0]) {
      time += 0.37;
      beat = transport.beatAt(time);
      transport.setTempo(bpm, at: time);
      expect(transport.beatAt(time), closeTo(beat, 1e-9));
    }
  });

  test('bars are beatsPerBar long and a bar line belongs to its own bar', () {
    expect(transport.beatOfBar(3), 12);
    expect(transport.timeOfBar(1), 12);
    expect(transport.barOfBeat(3.999), 0);
    expect(transport.barOfBeat(4), 1);
  });

  test('a bar line found through time conversion stays in its bar', () {
    transport.start(3.7, bpm: 121, beatsPerBar: 7);
    for (var bar = 0; bar < 500; bar++) {
      final beat = transport.beatAt(transport.timeOfBar(bar));
      expect(transport.barOfBeat(beat), bar);
    }
  });

  test('a new bar length starts at the next bar line', () {
    // Beat 5 is inside bar 1 (beats 4..8): that bar plays out at 4 beats.
    transport.setBeatsPerBar(3, fromBeat: 5);
    expect(transport.beatOfBar(1), 4);
    expect(transport.beatOfBar(2), 8);
    expect(transport.beatOfBar(3), 11);
    expect(transport.barOfBeat(7.9), 1);
    expect(transport.barOfBeat(8), 2);
    expect(transport.barOfBeat(10.99), 2);
    expect(transport.barOfBeat(11), 3);
  });

  test('a second change before the bar line replaces the first', () {
    transport
      ..setBeatsPerBar(3, fromBeat: 4.5)
      ..setBeatsPerBar(5, fromBeat: 6);
    expect(transport.beatOfBar(2), 8);
    expect(transport.beatOfBar(3), 13);
    // The bar that was sounding is still four beats long.
    expect(transport.barOfBeat(4.6), 1);
    expect(transport.barOfBeat(7.9), 1);
  });

  test('a change exactly on a bar line applies to that bar', () {
    transport.setBeatsPerBar(3, fromBeat: 8);
    expect(transport.beatOfBar(2), 8);
    expect(transport.beatOfBar(3), 11);
  });

  test('a run can begin at a later bar, and its bars count on from it', () {
    transport.start(3, bpm: 120, beatsPerBar: 4, firstBar: 7);
    expect(transport.firstBar, 7);
    expect(transport.barOfBeat(0), 7);
    expect(transport.barOfBeat(3.9), 7);
    expect(transport.barOfBeat(4), 8);
    expect(transport.beatOfBar(7), 0);
    expect(transport.beatOfBar(9), 8);
    expect(transport.timeOfBar(8), 5);
    // Before its first downbeat it is still the bar before.
    expect(transport.barOfBeat(-0.5), 6);

    transport.setBeatsPerBar(3, fromBeat: 1);
    expect(transport.beatOfBar(8), 4);
    expect(transport.beatOfBar(9), 7);

    // A plain start counts from 0 again.
    transport.start(0, bpm: 120, beatsPerBar: 4);
    expect(transport.firstBar, 0);
    expect(transport.barOfBeat(0), 0);
    expect(
      () => transport.start(0, bpm: 120, beatsPerBar: 4, firstBar: -1),
      throwsArgumentError,
    );
  });

  test('rejects a tempo or bar length that cannot be played', () {
    expect(() => transport.setTempo(0, at: 11), throwsArgumentError);
    expect(() => transport.setTempo(double.nan, at: 11), throwsArgumentError);
    expect(() => transport.setBeatsPerBar(0, fromBeat: 0), throwsArgumentError);
  });
}
