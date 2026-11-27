import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/song_bar_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // A band that speeds up: bars of 2000, 1960 and 1900 ms from 500 ms in.
  const grid = AudioGrid(
    bpm: 122.9,
    offsetMs: 500,
    bars: [500, 2500, 4460, 6360],
  );

  test('a bar is where the song has it, not where the average puts it', () {
    expect(grid.msOfBar(0), 500);
    expect(grid.msOfBar(2), 4460);
    expect(grid.msOfBar(2.5), 5410);
    expect(grid.barAt(4460), 2);
    expect(grid.barAt(3480), 1.5);
    // Past both ends the bars are as long as the nearest one.
    expect(grid.msOfBar(4), 8260);
    expect(grid.msOfBar(-1), -1500);
    expect(grid.barAt(8260), 4);
    expect(grid.barAt(-500), -0.5);
    expect(grid.snap(4400, durationMs: 9000), 4460);
    expect(snapToBeat(grid, 2950, durationMs: 9000), 2990);
  });

  test("regions become spans of the song's own bars", () {
    final spans = regionSpans([
      AudioRegion(id: 'a', name: 'A', startMs: 500, endMs: 4460),
      AudioRegion(id: 'b', name: 'B', startMs: 4460, endMs: 6360),
    ], grid);
    expect([for (final s in spans) (s.startBar, s.bars)], [(0, 2), (2, 1)]);
  });

  test('the map is saved with the grid and read back', () {
    final back = AudioGrid.fromJson(grid.toJson());
    expect(back.bars, grid.bars);
    expect(back.offsetMs, 500);
    expect(const AudioGrid(bpm: 120).toJson().containsKey('bars'), isFalse);
  });

  test('saved bars that are no bar map are left out', () {
    for (final bars in [
      [500],
      [500, 400, 900],
      [500, 500],
      'nonsense',
    ]) {
      final back = AudioGrid.fromJson({
        'bpm': 120,
        'offsetMs': 500,
        'bars': bars,
      });
      expect(back.bars, isNull, reason: '$bars');
      expect(back.msOfBar(1), 2500);
    }
  });

  test('a grid changed by hand loses the map; a plain copy keeps it', () {
    expect(grid.copyWith().bars, grid.bars);
    expect(grid.copyWith(bpm: 120).bars, isNull);
    expect(grid.copyWith(offsetMs: 0).bars, isNull);
    expect(grid.copyWith(beatsPerBar: 3).bars, isNull);
  });

  test('a grid asked for at its own tempo is itself, bars and all', () {
    const mapped = AudioGrid(
      bpm: 119.63,
      offsetMs: 500,
      bars: [500, 2500, 4460],
    );
    expect(mapped.atTempo(119.63), same(mapped));
    final other = mapped.atTempo(120);
    expect(other.bpm, 120);
    expect(other.offsetMs, 500);
    expect(other.bars, isNull);
  });

  test('cropping the audio moves the bars with it', () {
    final cropped = cropGrid(grid, 1000);
    expect(cropped.bars, [1500, 3460, 5360]);
    expect(cropped.offsetMs, 1500);
    // One bar line left is no map: back to the average tempo.
    expect(cropGrid(grid, 5000).bars, isNull);
  });

  test('pickup bars before the map are as long as its first bar', () {
    final early = grid.withPickup();
    expect(early.bars, [-1500, 500, 2500, 4460, 6360]);
    expect(early.offsetMs, -1500);
    expect(early.msOfBar(1), 500);
    // Without a map it is the move the Song Map always made.
    final plain = const AudioGrid(bpm: 120, offsetMs: 2300).withPickup();
    expect((plain.offsetMs, plain.bars), (-1700, null));
    expect(const AudioGrid(bpm: 120).withPickup().offsetMs, 0);
  });

  test("the engine's bar map is made of the grid's bars", () {
    final map = SongBarMap.fromGrid(grid);
    expect(map.msOfBar(2), 4460);
    expect(map.bpmOfBar(1, beatsPerBar: 4), closeTo(240000 / 1960, 1e-9));
    expect(SongBarMap.fromGrid(const AudioGrid(bpm: 120)).msOfBar(3), 6000);
  });
}
