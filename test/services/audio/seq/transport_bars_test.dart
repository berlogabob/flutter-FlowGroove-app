import 'package:flowgroove/services/audio/seq/transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // The bars of a song whose band does not hold its tempo, in seconds.
  const lengths = [2.0, 1.96, 1.9, 2.04];
  double? song(int bar) =>
      bar >= 0 && bar < lengths.length ? lengths[bar] : null;

  test("bars are as long as the song's, beats evenly inside them", () {
    final transport = Transport()
      ..start(10, bpm: 120, beatsPerBar: 4)
      ..followBars(song, at: 10);
    expect(transport.timeOfBar(0), 10);
    expect(transport.timeOfBar(1), closeTo(12, 1e-12));
    expect(transport.timeOfBar(2), closeTo(13.96, 1e-12));
    expect(transport.timeOfBar(3), closeTo(15.86, 1e-12));
    expect(transport.timeOfBar(4), closeTo(17.9, 1e-12));
    // Past the song a bar is four beats at the transport's 120 again.
    expect(transport.timeOfBar(6), closeTo(21.9, 1e-12));
    // The third beat of bar 1: half of its 1.96 s in.
    expect(transport.timeOfBeat(6), closeTo(12.98, 1e-12));
    expect(transport.barSeconds(2), 1.9);
    expect(transport.barSeconds(9), 2);
    for (var beat = -2.0; beat < 30; beat += 0.37) {
      expect(
        transport.beatAt(transport.timeOfBeat(beat)),
        closeTo(beat, 1e-9),
        reason: 'beat $beat',
      );
    }
    // Asked out of order, far ahead first.
    expect(transport.beatAt(17.9), closeTo(16, 1e-9));
    expect(transport.beatAt(12.98), closeTo(6, 1e-9));
  });

  test('a song taken up in the middle of a bar keeps the beat sounding', () {
    final transport = Transport()..start(0, bpm: 120, beatsPerBar: 4);
    transport.followBars((bar) => 1.6, at: 3);
    // Half way through bar 1, as it was.
    expect(transport.beatAt(3), closeTo(6, 1e-12));
    // The other half of that bar, at 1.6 s a bar.
    expect(transport.timeOfBar(2), closeTo(3.8, 1e-12));
    expect(transport.timeOfBar(3), closeTo(5.4, 1e-12));

    transport.followBars(null, at: 4.6);
    expect(transport.beatAt(4.6), closeTo(10, 1e-12));
    expect(transport.timeOfBar(3), closeTo(5.6, 1e-12));
    expect(transport.timeOfBar(4), closeTo(7.6, 1e-12));
  });

  test('another part of the song on the coming bars holds from then on', () {
    var length = 2.0;
    final transport = Transport()
      ..start(0, bpm: 120, beatsPerBar: 4)
      ..followBars((bar) => length, at: 0);
    expect(transport.timeOfBar(3), closeTo(6, 1e-12));

    transport.remap(at: 5);
    length = 1;
    // Half way through bar 2 the beat keeps its place; the rest of the bar
    // and the bars after it are the new part's.
    expect(transport.beatAt(5), closeTo(10, 1e-12));
    expect(transport.timeOfBar(3), closeTo(5.5, 1e-12));
    expect(transport.timeOfBar(4), closeTo(6.5, 1e-12));
  });

  test('without a song remap changes nothing, to the last bit', () {
    final transport = Transport()..start(0.05, bpm: 119.6, beatsPerBar: 4);
    final before = [
      for (var beat = 0.0; beat < 40; beat += 0.25) transport.timeOfBeat(beat),
    ];
    transport.remap(at: 7.3);
    expect([
      for (var beat = 0.0; beat < 40; beat += 0.25) transport.timeOfBeat(beat),
    ], before);
  });

  test('a bar-length change under a song starts at the next bar line', () {
    final transport = Transport()
      ..start(0, bpm: 120, beatsPerBar: 4)
      ..followBars(song, at: 0);
    // In bar 1 (beats 4 to 8): bars are three beats long from bar 2 on.
    transport.setBeatsPerBar(3, fromBeat: 5);
    expect(transport.timeOfBar(2), closeTo(3.96, 1e-12));
    expect(transport.beatOfBar(3), 11);
    // Bar 2 is still the song's 1.9 s, now with three beats in it.
    expect(transport.timeOfBar(3), closeTo(5.86, 1e-12));
    expect(transport.timeOfBeat(9), closeTo(3.96 + 1.9 / 3, 1e-12));
  });

  test('a length that is no length is not followed', () {
    final transport = Transport()
      ..start(0, bpm: 120, beatsPerBar: 4)
      ..followBars((bar) => bar.isEven ? 0 : double.nan, at: 0);
    expect(transport.timeOfBar(5), closeTo(10, 1e-12));
  });
}
