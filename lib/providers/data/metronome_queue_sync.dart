import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/beat_mode.dart';
import '../../models/metronome_runtime_state.dart';
import '../../models/metronome_state.dart';
import '../../models/setlist.dart';
import '../../models/song.dart';
import 'data_providers.dart';

class MetronomeQueueSync {
  MetronomeQueueSync({
    required this.ref,
    required this.readState,
    required this.writeState,
    required this.resolveQueue,
    required this.applySongSettings,
  });

  final Ref ref;
  final MetronomeState Function() readState;
  final void Function(MetronomeState) writeState;
  final List<Song>? Function(Setlist, List<Song>?) resolveQueue;
  final void Function(Song) applySongSettings;

  MetronomeState get state => readState();

  /// Fresh setlist+songs waiting to be applied. Set when a live update arrives
  /// while the metronome is playing; consumed on stop / next / prev so the queue
  /// doesn't reshuffle mid-rehearsal. See [syncLoadedSetlist].
  (Setlist, List<Song>)? _pendingSync;

  /// Live subscriptions to the source setlist/song providers for the loaded
  /// setlist, so reorders and tempo-map edits propagate into the loaded queue.
  ProviderSubscription<AsyncValue<List<Setlist>>>? _setlistSub;
  ProviderSubscription<AsyncValue<List<Song>>>? _songsSub;

  void clearPending() => _pendingSync = null;

  void syncLoadedSetlist(Setlist freshSetlist, List<Song> freshSongs) {
    final current = state.loadedSetlist;
    if (current == null || current.id != freshSetlist.id) return;
    // Don't replace a working queue with invalid/incomplete data.
    if (resolveQueue(freshSetlist, freshSongs) == null) return;
    if (state.isPlaying) {
      _pendingSync = (freshSetlist, freshSongs);
      return;
    }
    _applySync(freshSetlist, freshSongs);
  }

  /// Subscribe to the live setlist/song providers for [bandId] (null = personal)
  /// so changes flow into the loaded queue via [syncLoadedSetlist]. Replaces any
  /// existing subscriptions.
  void watchLiveSources(String? bandId) {
    cancelLiveSources();
    _setlistSub = ref.listen(
      bandId == null ? setlistsProvider : bandSetlistsProvider(bandId),
      (_, _) => _syncFromLiveSources(),
    );
    _songsSub = ref.listen(
      bandId == null ? songsProvider : bandSongsProvider(bandId),
      (_, _) => _syncFromLiveSources(),
    );
  }

  void cancelLiveSources() {
    _setlistSub?.close();
    _songsSub?.close();
    _setlistSub = null;
    _songsSub = null;
  }

  void _syncFromLiveSources() {
    final loaded = state.loadedSetlist;
    if (loaded == null) return;
    final bandId = state.sourceBandId;
    final setlists =
        (bandId == null
                ? ref.read(setlistsProvider)
                : ref.read(bandSetlistsProvider(bandId)))
            .value;
    final songs =
        (bandId == null
                ? ref.read(songsProvider)
                : ref.read(bandSongsProvider(bandId)))
            .value;
    if (setlists == null || songs == null) return;
    final fresh = setlists.where((s) => s.id == loaded.id).firstOrNull;
    if (fresh == null) return;
    syncLoadedSetlist(fresh, songs);
  }

  void applyPendingSyncIfAny() {
    final pending = _pendingSync;
    if (pending == null) return;
    _pendingSync = null;
    _applySync(pending.$1, pending.$2);
  }

  void _applySync(Setlist freshSetlist, List<Song> freshSongs) {
    final resolved = resolveQueue(freshSetlist, freshSongs);
    if (resolved == null) return;

    final currentId = state.currentSetlistSong?.id;
    var index = currentId == null
        ? state.currentSetlistIndex
        : resolved.indexWhere((song) => song.id == currentId);
    if (index < 0) index = state.currentSetlistIndex;
    index = index.clamp(0, resolved.length - 1);

    // Nothing changed (same order, same per-song settings, same position).
    if (index == state.currentSetlistIndex &&
        _queueEquals(state.loadedSetlistSongs, resolved)) {
      // The click is the same: show a new name (#91), key, title or sections
      // without resetting it.
      if (state.loadedSetlist?.name != freshSetlist.name ||
          !_sameDetails(state.loadedSetlistSongs, resolved)) {
        writeState(
          state.copyWith(
            loadedSetlist: freshSetlist,
            loadedSetlistSongs: List.unmodifiable(resolved),
          ),
        );
      }
      return;
    }

    writeState(
      state.copyWith(
        loadedSetlist: freshSetlist,
        loadedSetlistSongs: List.unmodifiable(resolved),
        currentSetlistIndex: index,
        bpmSource: BpmSource.setlist,
      ),
    );
    applySongSettings(resolved[index]);
  }

  bool _queueEquals(List<Song> a, List<Song> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.id != y.id ||
          x.ourBPM != y.ourBPM ||
          x.originalBPM != y.originalBPM ||
          x.accentBeats != y.accentBeats ||
          x.regularBeats != y.regularBeats ||
          !_beatModesEqual(x.beatModes, y.beatModes)) {
        return false;
      }
    }
    return true;
  }

  /// What is shown of a song but does not change the click. Both lists have
  /// the same songs in the same order.
  bool _sameDetails(List<Song> a, List<Song> b) {
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.title != y.title ||
          x.ourKey != y.ourKey ||
          x.originalKey != y.originalKey ||
          x.updatedAt != y.updatedAt ||
          !listEquals(_sections(x), _sections(y))) {
        return false;
      }
    }
    return true;
  }

  List<String> _sections(Song song) => [
    for (final section in song.sections) jsonEncode(section.toJson()),
  ];

  bool _beatModesEqual(List<List<BeatMode>> a, List<List<BeatMode>> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!listEquals(a[i], b[i])) return false;
    }
    return true;
  }
}
