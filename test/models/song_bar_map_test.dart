import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/song_bar_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('a map made from a saved grid', () {
    // A bar is 240000 / 119.6 = 2006.689 ms.
    const grid = AudioGrid(bpm: 119.6, offsetMs: 350);
    final map = SongBarMap.fromGrid(grid);

    test('puts a bar where the song has it, not where a 120 click would', () {
      expect(map.msOfBar(0), 350);
      expect(map.msOfBar(40), closeTo(350 + 40 * 240000 / 119.6, 1e-6));
      // The audit's case: bar 40 on a click grid of 120 is 268 ms early.
      const onClickGrid = 350 + 40 * 2000;
      expect(map.msOfBar(40) - onClickGrid, closeTo(267.6, 0.1));
    });

    test('agrees with the grid it was made from', () {
      for (final bar in [-3, 0, 1, 17, 200]) {
        expect(
          map.msOfBar(bar),
          closeTo(grid.offsetMs + bar * grid.barMs, 1e-6),
        );
        expect(map.barAt(grid.msOfBar(bar)), closeTo(bar, 1e-3));
      }
    });

    test('reads a place inside a bar and before the first downbeat', () {
      expect(map.msOfBar(2.5), closeTo(350 + 2.5 * 240000 / 119.6, 1e-6));
      expect(map.barAt(0), closeTo(-350 / (240000 / 119.6), 1e-9));
      expect(map.barAt(map.msOfBar(12.25)), closeTo(12.25, 1e-9));
    });

    test('gives the click the tempo of the song', () {
      expect(map.bpmOfBar(0, beatsPerBar: 4), closeTo(119.6, 1e-9));
      expect(map.bpmOfBar(77, beatsPerBar: 4), closeTo(119.6, 1e-9));
    });
  });

  group('a song that drifts', () {
    // Ten bars at 120, then ten at about 114.3.
    final map = SongBarMap([
      (bar: 0, ms: 0),
      (bar: 10, ms: 20000),
      (bar: 20, ms: 41000),
    ]);

    test('is a straight line between two downbeats', () {
      expect(map.msOfBar(5), 10000);
      expect(map.msOfBar(10), 20000);
      expect(map.msOfBar(15), 30500);
      expect(map.barAt(30500), 15);
    });

    test('goes on past both ends at the tempo of the nearest part', () {
      expect(map.msOfBar(-2), -4000);
      expect(map.msOfBar(22), 45200);
      expect(map.barAt(45200), 22);
    });

    test('has a tempo for each bar', () {
      expect(map.bpmOfBar(3, beatsPerBar: 4), 120);
      expect(map.bpmOfBar(15, beatsPerBar: 4), closeTo(114.2857, 1e-4));
      expect(map.bpmOfBar(15, beatsPerBar: 3), closeTo(85.7143, 1e-4));
    });
  });

  test('anchors must rise in bar and in time', () {
    expect(() => SongBarMap([(bar: 0, ms: 0)]), throwsArgumentError);
    expect(
      () => SongBarMap([(bar: 0, ms: 0), (bar: 0, ms: 100)]),
      throwsArgumentError,
    );
    expect(
      () => SongBarMap([(bar: 0, ms: 100), (bar: 1, ms: 100)]),
      throwsArgumentError,
    );
    expect(
      () => SongBarMap([(bar: 0, ms: 0), (bar: 1, ms: double.nan)]),
      throwsArgumentError,
    );
  });

  test('a song locks at any steady tempo a metronome can play', () {
    expect(canLockToSong(null), isFalse);
    expect(canLockToSong(const AudioGrid(bpm: 120)), isTrue);
    // The whole-BPM engines cannot sync this one; a click that follows can.
    expect(canSyncToClick(const AudioGrid(bpm: 98.5)), isFalse);
    expect(canLockToSong(const AudioGrid(bpm: 98.5)), isTrue);
    expect(canLockToSong(const AudioGrid(bpm: 0)), isFalse);
    expect(canLockToSong(const AudioGrid(bpm: 401)), isFalse);
    expect(canLockToSong(const AudioGrid(bpm: double.nan)), isFalse);
    expect(canLockToSong(const AudioGrid(bpm: 120, beatsPerBar: 0)), isFalse);
  });
}
