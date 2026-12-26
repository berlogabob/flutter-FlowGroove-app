import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/metronome_test_runtime.dart';

Song _song({
  int? originalBPM,
  int? ourBPM,
  int accentBeats = 4,
  int regularBeats = 1,
  List<List<BeatMode>> beatModes = const [],
}) => Song(
  id: 'song-1',
  title: 'Test Song',
  artist: 'Test Artist',
  originalBPM: originalBPM,
  ourBPM: ourBPM,
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
  accentBeats: accentBeats,
  regularBeats: regularBeats,
  beatModes: beatModes,
);

Setlist _setlist(int songs) => Setlist(
  id: 'setlist-1',
  bandId: 'band-1',
  name: 'Test Setlist',
  songIds: [for (var i = 1; i <= songs; i++) 'song-$i'],
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

/// Songs and setlists on the real metronome: what a load, a save or a step
/// changes, and what the click is then told to play.
void main() {
  late MetronomeTestRuntime runtime;
  late ProviderContainer container;
  late MetronomeNotifier metronome;

  MetronomeState state() => container.read(metronomeProvider);

  setUp(() {
    runtime = MetronomeTestRuntime();
    container = ProviderContainer(overrides: runtime.overrides);
    metronome = container.read(metronomeProvider.notifier);
  });

  tearDown(() async {
    container.dispose();
    await runtime.dispose();
  });

  group('loadSongTempo', () {
    test('takes the song BPM and metronome settings', () {
      final song = _song(
        originalBPM: 100,
        ourBPM: 120,
        accentBeats: 6,
        regularBeats: 2,
      );
      metronome
        ..setBpm(90)
        ..loadSongTempo(song);

      expect(state().bpm, 120);
      expect(state().loadedSong, equals(song));
      expect(state().accentBeats, 6);
      expect(state().regularBeats, 2);
      expect(state().timeSignature.numerator, 6);
    });

    test('falls back to originalBPM when ourBPM is null', () {
      metronome.loadSongTempo(_song(originalBPM: 100));
      expect(state().bpm, 100);
    });

    test('clamps BPM to the valid range', () {
      metronome.loadSongTempo(_song(ourBPM: 500));
      expect(state().bpm, 400);
    });

    test('while playing, the click gets the song', () async {
      metronome.start();
      await pumpEventQueue();
      metronome.loadSongTempo(
        _song(
          ourBPM: 90,
          accentBeats: 3,
          beatModes: const [
            [BeatMode.accent],
            [BeatMode.silent],
            [BeatMode.normal],
          ],
        ),
      );
      await pumpEventQueue();

      final playing = runtime.playback.lastConfig!;
      expect(playing.bpm, 90);
      expect(playing.accentBeats, 3);
      expect(playing.beatModes[1][0], BeatMode.silent);
      metronome.stop();
    });
  });

  group('saveMetronomeToSong', () {
    test('returns the song with the metronome settings', () {
      metronome
        ..loadSongTempo(_song(ourBPM: 100))
        ..setBpm(120)
        ..setAccentBeats(6)
        ..setRegularBeats(2)
        ..setBeatMode(0, 0, BeatMode.accent)
        ..setBeatMode(0, 1, BeatMode.normal);
      final updatedSong = metronome.saveMetronomeToSong();

      expect(updatedSong, isNotNull);
      expect(updatedSong!.accentBeats, 6);
      expect(updatedSong.regularBeats, 2);
      expect(updatedSong.beatModes[0][0], BeatMode.accent);
      expect(updatedSong.ourBPM, 120);
      expect(state().loadedSong, equals(updatedSong));
    });

    test('returns null when no song is loaded', () {
      expect(metronome.saveMetronomeToSong(), isNull);
    });
  });

  group('setlist', () {
    test('loadSetlistQueue loads it at the first song', () {
      final setlist = _setlist(3);
      expect(metronome.loadSetlistQueue(setlist), isTrue);

      expect(state().loadedSetlist, equals(setlist));
      expect(state().currentSetlistIndex, 0);
    });

    test('nextSetlistSong goes one on', () {
      metronome
        ..loadSetlistQueue(_setlist(3))
        ..nextSetlistSong();
      expect(state().currentSetlistIndex, 1);
    });

    test('nextSetlistSong stops at the last song', () {
      metronome.loadSetlistQueue(_setlist(2));
      for (var i = 0; i < 3; i++) {
        metronome.nextSetlistSong();
      }
      expect(state().currentSetlistIndex, 1); // Max is 1 (0-indexed)
    });

    test('previousSetlistSong goes one back', () {
      metronome
        ..loadSetlistQueue(_setlist(3), startIndex: 2)
        ..previousSetlistSong();
      expect(state().currentSetlistIndex, 1);
    });

    test('previousSetlistSong stops at the first song', () {
      metronome
        ..loadSetlistQueue(_setlist(2))
        ..previousSetlistSong();
      expect(state().currentSetlistIndex, 0);
    });
  });

  group('clearLoadedContent', () {
    test('forgets the song', () {
      metronome.loadSongTempo(_song());
      expect(state().loadedSong, isNotNull);

      metronome.clearLoadedContent();
      expect(state().loadedSong, isNull);
    });

    test('forgets the setlist', () {
      metronome.loadSetlistQueue(_setlist(1));
      expect(state().loadedSetlist, isNotNull);

      metronome.clearLoadedContent();
      expect(state().loadedSetlist, isNull);
    });

    test('resets currentSetlistIndex', () {
      metronome.loadSetlistQueue(_setlist(3), startIndex: 2);
      expect(state().currentSetlistIndex, 2);

      metronome.clearLoadedContent();
      expect(state().currentSetlistIndex, 0);
    });
  });

  group('setAccentBeats and setRegularBeats', () {
    test('set the beats', () {
      metronome.setAccentBeats(6);
      expect(state().accentBeats, 6);
    });

    test('clamp the beats to 12', () {
      metronome.setAccentBeats(20);
      expect(state().accentBeats, 12);
    });

    test('clamp the beats to 1', () {
      metronome.setAccentBeats(0);
      expect(state().accentBeats, 1);
    });

    test('set the parts of a beat', () {
      metronome.setRegularBeats(4);
      expect(state().regularBeats, 4);
    });
  });

  group('setBeatMode', () {
    test('sets the mode of one cell', () {
      metronome.setBeatMode(0, 0, BeatMode.accent);

      expect(state().beatModes.length, 1);
      expect(state().beatModes[0][0], BeatMode.accent);
    });

    test('grows the pattern when needed', () {
      metronome.setBeatMode(3, 2, BeatMode.silent);

      expect(state().beatModes.length, 4);
      expect(state().beatModes[3].length, 3);
      expect(state().beatModes[3][2], BeatMode.silent);
    });
  });

  test('load, change and save keeps the changes', () {
    metronome
      ..loadSongTempo(
        _song(
          ourBPM: 100,
          regularBeats: 2,
          beatModes: const [
            [BeatMode.accent, BeatMode.normal],
            [BeatMode.normal, BeatMode.normal],
            [BeatMode.normal, BeatMode.normal],
            [BeatMode.normal, BeatMode.normal],
          ],
        ),
      )
      ..setAccentBeats(6)
      ..setRegularBeats(3)
      ..setBpm(140)
      ..setBeatMode(0, 0, BeatMode.silent);
    final updatedSong = metronome.saveMetronomeToSong();

    expect(updatedSong!.accentBeats, 6);
    expect(updatedSong.regularBeats, 3);
    expect(updatedSong.ourBPM, 140);
    expect(updatedSong.beatModes[0], [BeatMode.silent, BeatMode.normal]);
  });
}
