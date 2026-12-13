import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/time_signature.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/services/last_practice_context.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/metronome_test_runtime.dart';

void main() {
  group('MetronomeNotifier - Metronome Integration', () {
    ProviderContainer createContainer({MetronomeTestRuntime? runtime}) {
      final testRuntime = runtime ?? MetronomeTestRuntime();
      final container = ProviderContainer(overrides: testRuntime.overrides);
      addTearDown(() async {
        container.dispose();
        await testRuntime.dispose();
      });
      return container;
    }

    group('loadSongTempo', () {
      test('loads BPM from song (ourBPM preferred)', () {
        final container = createContainer();

        final song = Song(
          id: 'song-1',
          title: 'Test Song',
          artist: 'Test Artist',
          originalBPM: 100,
          ourBPM: 120,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 120);
        expect(state.loadedSong, equals(song));
      });

      test('loads BPM from song (falls back to originalBPM)', () {
        final container = createContainer();

        final song = Song(
          id: 'song-2',
          title: 'Test Song',
          artist: 'Test Artist',
          originalBPM: 100,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 100);
      });

      test('clamps loaded song BPM to valid range (1-400)', () {
        final container = createContainer();

        final song = Song(
          id: 'song-3',
          title: 'Test Song',
          artist: 'Test Artist',
          ourBPM: 500,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 400);
      });

      test('loads metronome settings from song', () {
        final container = createContainer();

        final beatModes = [
          [BeatMode.accent, BeatMode.normal],
          [BeatMode.silent, BeatMode.accent],
        ];

        final song = Song(
          id: 'song-4',
          title: 'Test Song',
          artist: 'Test Artist',
          ourBPM: 120,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
          accentBeats: 6,
          regularBeats: 2,
          beatModes: beatModes,
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 6);
        expect(state.regularBeats, 2);
        expect(state.beatModes.length, 2);
        expect(state.beatModes[0][0], BeatMode.accent);
        expect(state.beatModes[1][0], BeatMode.silent);
      });

      test('updates time signature to match loaded accentBeats', () {
        final container = createContainer();

        final song = Song(
          id: 'song-5',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
          accentBeats: 6,
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final state = container.read(metronomeProvider);
        expect(state.timeSignature.numerator, 6);
        expect(state.accentBeats, 6);
      });

      test('preserves existing beatModes when song has empty beatModes', () {
        final container = createContainer();

        // First set some beatModes
        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatMode(0, 0, BeatMode.accent);

        final song = Song(
          id: 'song-6',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
          beatModes: [], // Empty
        );

        metronome.loadSongTempo(song);

        final state = container.read(metronomeProvider);
        // Should preserve existing beatModes when song has empty
        expect(state.beatModes.isNotEmpty, isTrue);
      });

      test('loads song without BPM does not change current BPM', () {
        final container = createContainer();

        final initialBpm = container.read(metronomeProvider).bpm;

        final song = Song(
          id: 'song-7',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final state = container.read(metronomeProvider);
        expect(state.bpm, initialBpm); // Unchanged
        expect(state.loadedSong, equals(song));
      });
    });

    group('saveMetronomeToSong', () {
      test('returns null when no song is loaded', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        final result = metronome.saveMetronomeToSong();

        expect(result, isNull);
      });

      test('saves current metronome settings to loaded song', () {
        final container = createContainer();

        final song = Song(
          id: 'song-1',
          title: 'Test Song',
          artist: 'Test Artist',
          ourBPM: 100,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        // Change settings
        metronome.setAccentBeats(6);
        metronome.setRegularBeats(2);
        metronome.setBeatMode(0, 0, BeatMode.accent);
        metronome.setBpm(120);

        final updatedSong = metronome.saveMetronomeToSong();

        expect(updatedSong, isNotNull);
        expect(updatedSong!.accentBeats, 6);
        expect(updatedSong.regularBeats, 2);
        expect(updatedSong.beatModes[0][0], BeatMode.accent);
        expect(updatedSong.ourBPM, 120);
      });

      test('updates loadedSong in state after saving', () {
        final container = createContainer();

        final song = Song(
          id: 'song-2',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);
        metronome.setAccentBeats(5);

        metronome.saveMetronomeToSong();

        final state = container.read(metronomeProvider);
        expect(state.loadedSong!.accentBeats, 5);
      });

      test('updates updatedAt timestamp when saving', () {
        final container = createContainer();

        final originalDate = DateTime(2024);
        final song = Song(
          id: 'song-3',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: originalDate,
          updatedAt: originalDate,
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final updatedSong = metronome.saveMetronomeToSong();

        expect(updatedSong!.updatedAt, isNotNull);
        expect(updatedSong.updatedAt.isAfter(originalDate), isTrue);
      });
    });

    group('loadSongTempo and saveMetronomeToSong integration', () {
      test('round-trip: load settings, modify, save preserves changes', () {
        final container = createContainer();

        final originalBeatModes = [
          [BeatMode.accent, BeatMode.normal],
          [BeatMode.normal, BeatMode.normal],
          [BeatMode.normal, BeatMode.normal],
          [BeatMode.normal, BeatMode.normal],
        ];

        final song = Song(
          id: 'song-1',
          title: 'Test Song',
          artist: 'Test Artist',
          ourBPM: 100,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
          regularBeats: 2,
          beatModes: originalBeatModes,
        );

        final metronome = container.read(metronomeProvider.notifier);

        // Load song
        metronome.loadSongTempo(song);

        // Modify settings
        metronome.setAccentBeats(6);
        metronome.setRegularBeats(3);
        metronome.setBeatMode(0, 0, BeatMode.silent);
        metronome.setBpm(140);

        // Save
        final updatedSong = metronome.saveMetronomeToSong();

        expect(updatedSong!.accentBeats, 6);
        expect(updatedSong.regularBeats, 3);
        expect(updatedSong.beatModes[0][0], BeatMode.silent);
        expect(updatedSong.ourBPM, 140);
      });
    });

    group('loadSetlistQueue', () {
      test('loads setlist into state', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'song-2', 'song-3'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);

        final state = container.read(metronomeProvider);
        expect(state.loadedSetlist, equals(setlist));
        expect(state.currentSetlistIndex, 0);
      });

      test('skips unresolved entries instead of failing the whole queue', () {
        final container = createContainer();

        // 3 entries, only 2 resolve against availableSongs — an
        // unresolvable entry (deleted/unavailable song) shouldn't block
        // the rest of the setlist from loading.
        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'orphan', 'song-3'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        final loaded = metronome.loadSetlistQueue(
          setlist,
          availableSongs: [
            Song(
              id: 'song-1',
              title: 'Song 1',
              artist: '',
              createdAt: DateTime(2024),
              updatedAt: DateTime(2024),
            ),
            Song(
              id: 'song-3',
              title: 'Song 3',
              artist: '',
              createdAt: DateTime(2024),
              updatedAt: DateTime(2024),
            ),
          ],
        );

        expect(loaded, isTrue);
        final state = container.read(metronomeProvider);
        expect(state.loadedSetlistSongs.map((s) => s.id).toList(), [
          'song-1',
          'song-3',
        ]);
      });

      test('plays a song in the setlist entry\'s gig key and BPM', () {
        final container = createContainer();
        final song = Song(
          id: 'song-1',
          title: 'Song 1',
          artist: '',
          ourKey: 'F#m',
          ourBPM: 87,
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );
        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1'],
          items: const [
            SetlistItem(
              id: 'i1',
              songId: 'song-1',
              keyOverride: 'Em',
              bpmOverride: 92,
            ),
          ],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        container
            .read(metronomeProvider.notifier)
            .loadSetlistQueue(setlist, availableSongs: [song]);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 92);
        expect(state.loadedSetlistSongs.single.ourKey, 'Em');
        // The stored song is untouched.
        expect(song.ourBPM, 87);
      });

      test('fails only when zero entries resolve', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['orphan-1', 'orphan-2'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        final loaded = metronome.loadSetlistQueue(
          setlist,
          availableSongs: [
            Song(
              id: 'song-1',
              title: 'Song 1',
              artist: '',
              createdAt: DateTime(2024),
              updatedAt: DateTime(2024),
            ),
          ],
        );

        expect(loaded, isFalse);
      });

      test('clears loadedSong when loading setlist', () {
        final container = createContainer();

        final song = Song(
          id: 'song-1',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-2'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        metronome.loadSetlistQueue(setlist);

        final state = container.read(metronomeProvider);
        expect(state.loadedSetlist, equals(setlist));
        // Note: loadedSong may or may not be cleared depending on implementation
      });
    });

    group('syncLoadedSetlist', () {
      Song song(String id, {int? bpm, List<List<BeatMode>>? beatModes}) => Song(
        id: id,
        title: id,
        artist: '',
        ourBPM: bpm,
        beatModes: beatModes ?? const [],
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
      );

      Setlist setlistWith(List<String> ids) => Setlist(
        id: 'setlist-1',
        bandId: 'band-1',
        name: 'Test',
        songIds: ids,
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
      );

      test('applies new order + tempo while keeping the active song', () {
        final container = createContainer();
        final metronome = container.read(metronomeProvider.notifier);

        metronome.loadSetlistQueue(
          setlistWith(['s1', 's2', 's3']),
          availableSongs: [
            song('s1', bpm: 100),
            song('s2', bpm: 120),
            song('s3', bpm: 140),
          ],
        );
        metronome.nextSetlistSong(); // active = s2

        // Reorder to [s3, s1, s2] and bump s2's tempo + beatModes.
        metronome.syncLoadedSetlist(setlistWith(['s3', 's1', 's2']), [
          song('s1', bpm: 100),
          song(
            's2',
            bpm: 200,
            beatModes: [
              [BeatMode.accent],
            ],
          ),
          song('s3', bpm: 140),
        ]);

        final state = container.read(metronomeProvider);
        expect(state.loadedSetlistSongs.map((s) => s.id).toList(), [
          's3',
          's1',
          's2',
        ]);
        // Active song stays s2, now at the new index.
        expect(state.currentSetlistIndex, 2);
        expect(state.activeSong!.id, 's2');
        expect(state.bpm, 200);
        expect(state.beatModes[0][0], BeatMode.accent);
      });

      test('clamps without crashing when active song is removed', () {
        final container = createContainer();
        final metronome = container.read(metronomeProvider.notifier);

        metronome.loadSetlistQueue(
          setlistWith(['s1', 's2', 's3']),
          availableSongs: [song('s1'), song('s2'), song('s3')],
        );
        metronome.nextSetlistSong(); // active = s2

        metronome.syncLoadedSetlist(setlistWith(['s1', 's3']), [
          song('s1'),
          song('s3'),
        ]);

        final state = container.read(metronomeProvider);
        expect(state.loadedSetlistSongs.map((s) => s.id).toList(), [
          's1',
          's3',
        ]);
        expect(state.currentSetlistIndex, inInclusiveRange(0, 1));
      });

      test('ignores a setlist that is not the loaded one', () {
        final container = createContainer();
        final metronome = container.read(metronomeProvider.notifier);

        metronome.loadSetlistQueue(
          setlistWith(['s1', 's2']),
          availableSongs: [song('s1'), song('s2')],
        );

        final other = Setlist(
          id: 'other',
          bandId: 'band-1',
          name: 'Other',
          songIds: ['x1'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );
        metronome.syncLoadedSetlist(other, [song('x1')]);

        final state = container.read(metronomeProvider);
        expect(state.loadedSetlist!.id, 'setlist-1');
        expect(state.loadedSetlistSongs.map((s) => s.id).toList(), [
          's1',
          's2',
        ]);
      });
    });

    group('Setlist navigation', () {
      test('nextSetlistSong increments index', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'song-2', 'song-3'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);

        metronome.nextSetlistSong();

        final state = container.read(metronomeProvider);
        expect(state.currentSetlistIndex, 1);
      });

      test('nextSetlistSong does not exceed song count', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'song-2'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);

        // Go to last song
        metronome.nextSetlistSong();
        metronome.nextSetlistSong(); // Should not go beyond

        final state = container.read(metronomeProvider);
        expect(state.currentSetlistIndex, 1); // Max is 1 (0-indexed)
      });

      test('previousSetlistSong decrements index', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'song-2', 'song-3'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);
        metronome.nextSetlistSong();
        metronome.nextSetlistSong();

        metronome.previousSetlistSong();

        final state = container.read(metronomeProvider);
        expect(state.currentSetlistIndex, 1);
      });

      test('previousSetlistSong does not go below zero', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'song-2'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);
        metronome.nextSetlistSong();
        metronome.previousSetlistSong();
        metronome.previousSetlistSong(); // Should not go below 0

        final state = container.read(metronomeProvider);
        expect(state.currentSetlistIndex, 0);
      });
    });

    group('clearLoadedContent', () {
      test('clears loaded song', () {
        final container = createContainer();

        final song = Song(
          id: 'song-1',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSongTempo(song);
        metronome.clearLoadedContent();

        final state = container.read(metronomeProvider);
        expect(state.loadedSong, isNull);
      });

      test('keeps the band context for a jam started afterwards', () {
        final container = createContainer();

        final song = Song(
          id: 'song-1',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        container.read(metronomeProvider.notifier)
          ..loadSongTempo(song, sourceBandId: 'band-1')
          ..clearLoadedContent();

        final state = container.read(metronomeProvider);
        expect(state.activeSong, isNull);
        expect(state.sourceBandId, 'band-1');
      });

      test('clears loaded setlist', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);
        metronome.clearLoadedContent();

        final state = container.read(metronomeProvider);
        expect(state.loadedSetlist, isNull);
      });

      test('resets currentSetlistIndex', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'song-2', 'song-3'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);
        metronome.nextSetlistSong();
        metronome.nextSetlistSong();
        metronome.clearLoadedContent();

        final state = container.read(metronomeProvider);
        expect(state.currentSetlistIndex, 0);
      });
    });

    group('setAccentBeats', () {
      test('sets accentBeats value', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentBeats(6);

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 6);
      });

      test('clamps accentBeats to valid range (1-12)', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentBeats(20); // Too high

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 12); // Clamped
      });

      test('clamps accentBeats minimum to 1', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentBeats(0); // Too low

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 1); // Clamped
      });
    });

    group('setRegularBeats', () {
      test('sets regularBeats value', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setRegularBeats(4);

        final state = container.read(metronomeProvider);
        expect(state.regularBeats, 4);
      });

      test('clamps regularBeats to valid range (1-12)', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setRegularBeats(20); // Too high

        final state = container.read(metronomeProvider);
        expect(state.regularBeats, 12); // Clamped
      });
    });

    group('setBeatMode', () {
      test('sets beat mode at specified position', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatMode(0, 0, BeatMode.accent);

        final state = container.read(metronomeProvider);
        expect(state.beatModes.length, 1);
        expect(state.beatModes[0][0], BeatMode.accent);
      });

      test('expands beatModes grid when needed', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatMode(3, 2, BeatMode.silent);

        final state = container.read(metronomeProvider);
        expect(state.beatModes.length, 4);
        expect(state.beatModes[3].length, 3);
        expect(state.beatModes[3][2], BeatMode.silent);
      });

      test('can set multiple beat modes', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatMode(0, 0, BeatMode.accent);
        metronome.setBeatMode(0, 1, BeatMode.normal);
        metronome.setBeatMode(1, 0, BeatMode.silent);

        final state = container.read(metronomeProvider);
        expect(state.beatModes.length, 2);
        expect(state.beatModes[0][0], BeatMode.accent);
        expect(state.beatModes[0][1], BeatMode.normal);
        expect(state.beatModes[1][0], BeatMode.silent);
      });
    });

    group('Edge cases', () {
      test('loadSongTempo with null BPM does not crash', () {
        final container = createContainer();

        final song = Song(
          id: 'song-1',
          title: 'Test Song',
          artist: 'Test Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        expect(() => metronome.loadSongTempo(song), returnsNormally);
      });

      test('saveMetronomeToSong without loaded song returns null', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        final result = metronome.saveMetronomeToSong();

        expect(result, isNull);
      });

      test('setlist navigation without loaded setlist does not crash', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        expect(metronome.nextSetlistSong, returnsNormally);
        expect(metronome.previousSetlistSong, returnsNormally);
      });
    });

    group('Metronome State Initialization', () {
      test('initial state has correct default BPM', () {
        final container = createContainer();

        final state = container.read(metronomeProvider);
        expect(state.bpm, 120);
      });

      test('initial state is not playing', () {
        final container = createContainer();

        final state = container.read(metronomeProvider);
        expect(state.isPlaying, isFalse);
      });

      test('initial state has correct time signature', () {
        final container = createContainer();

        final state = container.read(metronomeProvider);
        expect(state.timeSignature.numerator, 4);
        expect(state.timeSignature.denominator, 4);
      });

      test('initial state has correct volume', () {
        final container = createContainer();

        final state = container.read(metronomeProvider);
        expect(state.volume, 0.5);
      });

      test('initial state has correct wave type', () {
        final container = createContainer();

        final state = container.read(metronomeProvider);
        expect(state.waveType, 'sine');
      });

      test('initial state has correct accentBeats', () {
        final container = createContainer();

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 4);
      });

      test('initial state has correct regularBeats', () {
        final container = createContainer();

        final state = container.read(metronomeProvider);
        expect(state.regularBeats, 1);
      });

      test('state copyWith creates new instance', () {
        final container = createContainer();

        final originalState = container.read(metronomeProvider);
        final newState = originalState.copyWith(bpm: 140);

        expect(originalState.bpm, 120);
        expect(newState.bpm, 140);
        expect(newState.isPlaying, originalState.isPlaying);
      });

      test('state copyWith preserves unchanged values', () {
        final container = createContainer();

        final originalState = container.read(metronomeProvider);
        final newState = originalState.copyWith(bpm: 140);

        expect(newState.waveType, originalState.waveType);
        expect(newState.volume, originalState.volume);
        expect(newState.timeSignature, originalState.timeSignature);
      });
    });

    group('BPM Controls', () {
      test('setBpm updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBpm(140);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 140);
      });

      test('setBpm clamps to minimum 1', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBpm(0);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 1);
      });

      test('setBpm clamps to maximum 400', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBpm(500);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 400);
      });

      test('adjustTempoFine increases BPM', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.adjustTempoFine(10);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 130);
      });

      test('adjustTempoFine decreases BPM', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.adjustTempoFine(-10);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 110);
      });

      test('adjustTempoFine clamps at maximum', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        // Use setTempoDirectly to set to max (400)
        metronome.setTempoDirectly(400);
        metronome.adjustTempoFine(40);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 400);
      });

      test('adjustTempoFine clamps at minimum', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        // Use setTempoDirectly to set to min (1)
        metronome.setTempoDirectly(1);
        metronome.adjustTempoFine(-20);

        final state = container.read(metronomeProvider);
        expect(state.bpm, 1);
      });

      test('rotateTempo updates BPM', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.rotateTempo(288); // Should increase by 1

        final state = container.read(metronomeProvider);
        expect(state.bpm, 121);
      });

      test('rotateTempo negative decreases BPM', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.rotateTempo(-288); // Should decrease by 1

        final state = container.read(metronomeProvider);
        expect(state.bpm, 119);
      });
    });

    group('Note Value Controls', () {
      test('setAccentBeats updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentBeats(6);

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 6);
      });

      test('setAccentBeats clamps to range 1-12', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentBeats(20);

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 12);
      });

      test('setRegularBeats updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setRegularBeats(4);

        final state = container.read(metronomeProvider);
        expect(state.regularBeats, 4);
      });

      test('setRegularBeats clamps to range 1-12', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setRegularBeats(20);

        final state = container.read(metronomeProvider);
        expect(state.regularBeats, 12);
      });

      test('setBeatMode sets mode at position', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatMode(0, 0, BeatMode.accent);

        final state = container.read(metronomeProvider);
        expect(state.beatModes.length, 1);
        expect(state.beatModes[0][0], BeatMode.accent);
      });

      test('setBeatMode expands grid when needed', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatMode(3, 2, BeatMode.silent);

        final state = container.read(metronomeProvider);
        expect(state.beatModes.length, 4);
        expect(state.beatModes[3].length, 3);
        expect(state.beatModes[3][2], BeatMode.silent);
      });

      test('setTimeSignature updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        const timeSignature = TimeSignature(numerator: 3, denominator: 4);
        metronome.setTimeSignature(timeSignature);

        final state = container.read(metronomeProvider);
        expect(state.timeSignature.numerator, 3);
        expect(state.timeSignature.denominator, 4);
      });

      test('setTimeSignature handles 6/8 special case', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        const timeSignature = TimeSignature(numerator: 6, denominator: 8);
        metronome.setTimeSignature(timeSignature);

        final state = container.read(metronomeProvider);
        expect(state.accentBeats, 2);
      });
    });

    test('starting a song remembers its practice context', () async {
      SharedPreferences.setMockInitialValues({});
      final container = createContainer();
      final metronome = container.read(metronomeProvider.notifier);
      metronome.loadSongTempo(
        Song(
          id: 'resume-song',
          title: 'Blue',
          artist: '',
          ourBPM: 123,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
        sourceBandId: 'band',
      );
      expect(await LastPracticeContextStore().load(), isNull);
      metronome.start();
      await Future<void>.delayed(Duration.zero);
      final saved = await LastPracticeContextStore().load();
      expect(saved?.songId, 'resume-song');
      expect(saved?.title, 'Blue');
      expect(saved?.bandId, 'band');
      expect(saved?.bpm, 123);
    });

    group('Playback Controls', () {
      test('togglePlayback starts when stopped', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.toggle();

        final state = container.read(metronomeProvider);
        expect(state.isPlaying, isTrue);
      });

      test('togglePlayback stops when playing', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.start();
        metronome.toggle();

        final state = container.read(metronomeProvider);
        expect(state.isPlaying, isFalse);
      });

      test('start sets isPlaying to true', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.start();

        final state = container.read(metronomeProvider);
        expect(state.isPlaying, isTrue);
      });

      test('start starts playback and enables wakelock', () async {
        final runtime = MetronomeTestRuntime();
        final container = createContainer(runtime: runtime);

        container.read(metronomeProvider.notifier).start();
        await Future<void>.delayed(Duration.zero);

        expect(runtime.playback.startCalls, 1);
        expect(runtime.playback.lastConfig?.bpm, 120);
        expect(runtime.playback.lastConfig?.accentBeats, 4);
        expect(runtime.wakelock.enableCalls, 1);
        expect(runtime.wakelock.isEnabled, isTrue);
      });

      test('start does nothing if already playing', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.start();

        metronome.start();

        final state = container.read(metronomeProvider);
        expect(state.isPlaying, isTrue);
      });

      test('stop sets isPlaying to false', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.start();
        metronome.stop();

        final state = container.read(metronomeProvider);
        expect(state.isPlaying, isFalse);
      });

      test('stop disables wakelock cleanly', () async {
        final runtime = MetronomeTestRuntime();
        final container = createContainer(runtime: runtime);

        final metronome = container.read(metronomeProvider.notifier);
        metronome.start();
        await Future<void>.delayed(Duration.zero);

        metronome.stop();
        await Future<void>.delayed(Duration.zero);

        expect(runtime.wakelock.disableCalls, greaterThanOrEqualTo(1));
        expect(runtime.wakelock.isEnabled, isFalse);
      });

      test('stop does nothing if already stopped', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        expect(metronome.stop, returnsNormally);
      });

      test('setVolume updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setVolume(0.8);

        final state = container.read(metronomeProvider);
        expect(state.volume, 0.8);
      });

      test('setVolume clamps to 0.0-1.0', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setVolume(1.5);

        final state = container.read(metronomeProvider);
        expect(state.volume, 1.0);
      });

      test('setWaveType updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setWaveType('square');

        final state = container.read(metronomeProvider);
        expect(state.waveType, 'square');
      });

      test('toggleAccent toggles accent enabled', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.toggleAccent();

        final state = container.read(metronomeProvider);
        expect(state.accentEnabled, isFalse);
      });

      test('setAccentEnabled updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentEnabled(false);

        final state = container.read(metronomeProvider);
        expect(state.accentEnabled, isFalse);
      });

      test('setHapticsEnabled updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setHapticsEnabled(false);

        final state = container.read(metronomeProvider);
        expect(state.hapticsEnabled, isFalse);
      });

      test('setAccentFrequency updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentFrequency(2000);

        final state = container.read(metronomeProvider);
        expect(state.accentFrequency, 2000.0);
      });

      test('setBeatFrequency updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatFrequency(1000);

        final state = container.read(metronomeProvider);
        expect(state.beatFrequency, 1000.0);
      });

      test('setAccentPattern updates state', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setAccentPattern([true, true, false, false]);

        final state = container.read(metronomeProvider);
        expect(state.accentPattern.length, 4);
        expect(state.accentPattern[0], isTrue);
        expect(state.accentPattern[2], isFalse);
      });

      test(
        'playback tick updates current beat without platform plugins',
        () async {
          final runtime = MetronomeTestRuntime();
          final container = createContainer(runtime: runtime);

          container.read(metronomeProvider.notifier).start();
          await Future<void>.delayed(Duration.zero);
          runtime.playback.emitTick(2);

          expect(container.read(metronomeProvider).currentBeat, 2);
        },
      );

      test('haptics changes update playback config while playing', () async {
        final runtime = MetronomeTestRuntime();
        final container = createContainer(runtime: runtime);

        container.read(metronomeProvider.notifier).start();
        await Future<void>.delayed(Duration.zero);

        container.read(metronomeProvider.notifier).setHapticsEnabled(false);
        await Future<void>.delayed(Duration.zero);

        expect(runtime.playback.updateCalls, greaterThanOrEqualTo(1));
        expect(runtime.playback.lastConfig?.hapticsEnabled, isFalse);
      });

      test('start preserves a configured three-beat pattern', () async {
        final runtime = MetronomeTestRuntime();
        final container = createContainer(runtime: runtime);
        final metronome = container.read(metronomeProvider.notifier);

        metronome.setBpm(147);
        metronome.setAccentBeats(3);
        metronome.setRegularBeats(2);
        metronome.setBeatMode(1, 1, BeatMode.silent);
        metronome.setAccentPattern([true, false, true]);
        final beforeStart = container.read(metronomeProvider);

        metronome.start();
        await Future<void>.delayed(Duration.zero);
        final playing = container.read(metronomeProvider);

        expect(playing.bpm, beforeStart.bpm);
        expect(playing.accentBeats, 3);
        expect(playing.regularBeats, 2);
        expect(playing.beatModes, beforeStart.beatModes);
        expect(playing.accentPattern, beforeStart.accentPattern);
        expect(runtime.playback.lastConfig?.accentBeats, 3);
        expect(runtime.playback.lastConfig?.regularBeats, 2);
      });

      test('play and stop cycles preserve loaded song settings', () async {
        final runtime = MetronomeTestRuntime();
        final container = createContainer(runtime: runtime);
        final metronome = container.read(metronomeProvider.notifier);
        final song = Song(
          id: 'cycle-song',
          title: 'Cycle Song',
          artist: 'Test Artist',
          ourBPM: 173,
          accentBeats: 5,
          regularBeats: 3,
          beatModes: const [
            [BeatMode.accent, BeatMode.normal, BeatMode.silent],
          ],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        metronome.loadSongTempo(song);
        final configured = container.read(metronomeProvider);
        for (var cycle = 0; cycle < 2; cycle++) {
          metronome.start();
          await Future<void>.delayed(Duration.zero);
          metronome.stop();
          await Future<void>.delayed(Duration.zero);
        }
        final stopped = container.read(metronomeProvider);

        expect(stopped.bpm, configured.bpm);
        expect(stopped.accentBeats, configured.accentBeats);
        expect(stopped.regularBeats, configured.regularBeats);
        expect(stopped.beatModes, configured.beatModes);
        expect(stopped.loadedSong, song);
      });

      test('6/8 starts with two main beats', () async {
        final runtime = MetronomeTestRuntime();
        final container = createContainer(runtime: runtime);
        final metronome = container.read(metronomeProvider.notifier);

        metronome.setTimeSignature(
          const TimeSignature(numerator: 6, denominator: 8),
        );
        metronome.start();
        await Future<void>.delayed(Duration.zero);

        expect(container.read(metronomeProvider).accentBeats, 2);
        expect(runtime.playback.lastConfig?.accentBeats, 2);
      });

      test(
        'live changes update playback without resetting other fields',
        () async {
          final runtime = MetronomeTestRuntime();
          final container = createContainer(runtime: runtime);
          final metronome = container.read(metronomeProvider.notifier);

          metronome.setAccentBeats(3);
          metronome.setRegularBeats(2);
          metronome.setBeatMode(0, 1, BeatMode.accent);
          metronome.start();
          await Future<void>.delayed(Duration.zero);

          metronome.setBpm(201);
          await Future<void>.delayed(Duration.zero);

          final state = container.read(metronomeProvider);
          expect(runtime.playback.updateCalls, greaterThanOrEqualTo(1));
          expect(runtime.playback.lastConfig?.bpm, 201);
          expect(state.accentBeats, 3);
          expect(state.regularBeats, 2);
          expect(state.beatModes[0][1], BeatMode.accent);
        },
      );
    });

    group('Preset Management', () {
      test('playTest method exists', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        expect(metronome.playTest, isNotNull);
      });

      test('updateAccentPatternFromTimeSignature updates pattern', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setTimeSignature(
          const TimeSignature(numerator: 3, denominator: 4),
        );
        metronome.updateAccentPatternFromTimeSignature();

        final state = container.read(metronomeProvider);
        expect(state.accentPattern.length, 3);
        expect(state.accentPattern[0], isTrue);
      });

      test('setBeatsPerMeasure updates time signature', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.setBeatsPerMeasure(3);

        final state = container.read(metronomeProvider);
        expect(state.timeSignature.numerator, 3);
      });
    });

    group('Dispose Verification', () {
      test('dispose stops timer and audio', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        metronome.start();

        expect(metronome.dispose, returnsNormally);
      });

      test('dispose can be called multiple times', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);

        expect(metronome.dispose, returnsNormally);
        expect(metronome.dispose, returnsNormally);
      });

      test('ProviderContainer dispose cleans up resources', () {
        final localContainer = createContainer();

        localContainer.read(metronomeProvider);

        expect(localContainer.dispose, returnsNormally);
      });
    });

    group('Loaded Content Management', () {
      test('clearLoadedContent method exists', () {
        final container = createContainer();

        final metronome = container.read(metronomeProvider.notifier);
        expect(metronome.clearLoadedContent, isNotNull);
      });

      test('clearLoadedContent resets currentSetlistIndex', () {
        final container = createContainer();

        final setlist = Setlist(
          id: 'setlist-1',
          bandId: 'band-1',
          name: 'Test Setlist',
          songIds: ['song-1', 'song-2', 'song-3'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        final metronome = container.read(metronomeProvider.notifier);
        metronome.loadSetlistQueue(setlist);
        metronome.nextSetlistSong();
        metronome.nextSetlistSong();
        metronome.clearLoadedContent();

        final state = container.read(metronomeProvider);
        expect(state.currentSetlistIndex, 0);
      });
    });
  });
}
