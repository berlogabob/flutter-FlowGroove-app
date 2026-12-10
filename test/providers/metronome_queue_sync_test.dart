import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/data/metronome_queue_sync.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defers updates while playing and skips unchanged queues', () {
    final now = DateTime(2024);
    Song song(String id, int bpm) => Song(
      id: id,
      title: id,
      artist: '',
      ourBPM: bpm,
      createdAt: now,
      updatedAt: now,
    );
    final setlist = Setlist(
      id: 'setlist',
      bandId: 'band',
      name: 'Setlist',
      songIds: ['one', 'two'],
      createdAt: now,
      updatedAt: now,
    );
    final original = [song('one', 100), song('two', 120)];
    var state = MetronomeState.initial().copyWith(
      loadedSetlist: setlist,
      loadedSetlistSongs: original,
      isPlaying: true,
    );
    var applied = 0;
    final provider = Provider(
      (ref) => MetronomeQueueSync(
        ref: ref,
        readState: () => state,
        writeState: (value) => state = value,
        resolveQueue: (setlist, songs) {
          final byId = {for (final song in songs!) song.id: song};
          final queue = [
            for (final item in setlist.effectiveItems) ?byId[item.songId],
          ];
          return queue.isEmpty ? null : queue;
        },
        applySongSettings: (_) => applied++,
      ),
    );
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final sync = container.read(provider);

    sync.syncLoadedSetlist(setlist, [song('one', 150), song('two', 120)]);
    expect(state.loadedSetlistSongs.first.ourBPM, 100);
    expect(applied, 0);

    state = state.copyWith(isPlaying: false);
    sync.applyPendingSyncIfAny();
    expect(state.loadedSetlistSongs.first.ourBPM, 150);
    expect(applied, 1);

    sync.syncLoadedSetlist(setlist, [song('one', 150), song('two', 120)]);
    expect(applied, 1);
  });
}
