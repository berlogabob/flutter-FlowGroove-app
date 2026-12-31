import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/song_form_provider.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/services/canonical_song_function_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SongFormStateNotifier library v2 saves', () {
    late ProviderContainer container;
    late _RecordingSongRepository repository;

    setUp(() {
      container = ProviderContainer();
      repository = _RecordingSongRepository();
    });

    tearDown(() {
      container.dispose();
    });

    test('saves canonical suggestions as linked songs', () async {
      final notifier = container.read(songFormStateProvider.notifier);
      notifier.selectSuggestion(
        const SongSuggestion(
          id: 'canonical-1',
          title: 'Song One',
          artist: 'Artist One',
          source: SuggestionSource.canonical,
          type: SuggestionType.exact,
          canonicalSongId: 'canonical-1',
        ),
      );

      final success = await notifier.saveSong(
        songRepo: repository,
        uid: 'user-1',
      );

      expect(success, isTrue);
      expect(repository.savedSong?.canonicalSongId, 'canonical-1');
      expect(repository.updatedSong, isNull);
    });

    test(
      'ensures MusicBrainz suggestions before saving linked songs',
      () async {
        final canonicalService = _FakeCanonicalSongFunctionService();
        final scopedContainer = ProviderContainer(
          overrides: [
            canonicalSongFunctionServiceProvider.overrideWithValue(
              canonicalService,
            ),
          ],
        );
        addTearDown(scopedContainer.dispose);

        final notifier = scopedContainer.read(songFormStateProvider.notifier);
        notifier.selectSuggestion(
          SongSuggestion.fromMusicBrainz(
            id: 'mb-recording-1',
            title: 'MB Song',
            artist: 'MB Artist',
            musicBrainzId: 'mb-recording-1',
            album: 'MB Album',
            durationMs: 123000,
          ),
        );

        final success = await notifier.saveSong(
          songRepo: repository,
          uid: 'user-1',
        );

        final saved = repository.savedSong;
        expect(success, isTrue);
        expect(
          canonicalService.ensuredSuggestion?.musicBrainzId,
          'mb-recording-1',
        );
        expect(saved, isNotNull);
        expect(saved!.canonicalSongId, 'canonical-from-musicbrainz');
        expect(saved.musicbrainzId, 'mb-recording-1');
        expect(saved.album, 'MB Album');
        expect(saved.durationMs, 123000);
        expect(saved.isFromMusicBrainz, isTrue);
      },
    );

    test('a second save is not refused while the library still shows the copy '
        'from before the first one', () async {
      Song stored() => Song(
        id: 'song-1',
        title: 'First title',
        artist: 'Artist',
        createdAt: DateTime(2026, 5),
        updatedAt: DateTime(2026, 5, 2),
      );
      final notifier = container.read(songFormStateProvider.notifier)
        ..initFromSong(stored());
      for (final title in ['Second title', 'Third title']) {
        notifier.updateTitle(title);
        final success = await notifier.saveSong(
          songRepo: repository,
          uid: 'user-1',
          isEditing: true,
          // Another song changed: the library sent every song again.
          existingSong: stored(),
        );
        expect(success, isTrue, reason: title);
        expect(repository.updatedSong?.title, title);
      }
    });

    test('updates existing linked songs without losing v2 metadata', () async {
      final existing = Song(
        id: 'song-1',
        title: 'Old Title',
        artist: 'Artist One',
        createdAt: DateTime(2026, 5),
        updatedAt: DateTime(2026, 5, 2),
        canonicalSongId: 'canonical-1',
        libraryBaseRevision: 3,
        latestCommitId: 'commit-2',
        originalOwnerId: 'owner-1',
        originalSongId: 'source-song-1',
        isCopy: true,
        musicbrainzId: 'mb-1',
        album: 'Album One',
      );

      final notifier = container.read(songFormStateProvider.notifier)
        ..initFromSong(existing)
        ..updateTitle('New Title');

      final success = await notifier.saveSong(
        songRepo: repository,
        uid: 'user-1',
        isEditing: true,
        existingSong: existing,
      );

      final updated = repository.updatedSong;
      expect(success, isTrue);
      expect(repository.savedSong, isNull);
      expect(updated, isNotNull);
      expect(updated!.title, 'New Title');
      expect(updated.canonicalSongId, 'canonical-1');
      expect(updated.libraryBaseRevision, 3);
      expect(updated.latestCommitId, 'commit-2');
      expect(updated.originalOwnerId, 'owner-1');
      expect(updated.originalSongId, 'source-song-1');
      expect(updated.isCopy, isTrue);
      expect(updated.musicbrainzId, 'mb-1');
      expect(updated.album, 'Album One');
    });

    test(
      'clears stale canonical metadata when relinking to a different song',
      () async {
        final existing = Song(
          id: 'song-1',
          title: 'Old Title',
          artist: 'Artist One',
          createdAt: DateTime(2026, 5),
          updatedAt: DateTime(2026, 5, 2),
          canonicalSongId: 'canonical-1',
          libraryBaseRevision: 3,
          latestCommitId: 'commit-2',
          musicbrainzId: 'mb-1',
          album: 'Old Album',
        );

        final notifier = container.read(songFormStateProvider.notifier)
          ..initFromSong(existing)
          ..selectSuggestion(
            const SongSuggestion(
              id: 'canonical-2',
              title: 'New Canonical',
              artist: 'New Artist',
              source: SuggestionSource.canonical,
              type: SuggestionType.exact,
              canonicalSongId: 'canonical-2',
            ),
          );

        final success = await notifier.saveSong(
          songRepo: repository,
          uid: 'user-1',
          isEditing: true,
          existingSong: existing,
        );

        final updated = repository.updatedSong;
        expect(success, isTrue);
        expect(updated, isNotNull);
        expect(updated!.canonicalSongId, 'canonical-2');
        expect(updated.libraryBaseRevision, isNull);
        expect(updated.latestCommitId, isNull);
        expect(updated.musicbrainzId, isNull);
        expect(updated.album, isNull);
      },
    );

    test(
      'editing a band song updates the band copy, not the library',
      () async {
        final existing = Song(
          id: 'band-song-1',
          title: 'Wonderwall',
          artist: 'Oasis',
          ourBPM: 87,
          bandId: 'band-1',
          isCopy: true,
          createdAt: DateTime(2026, 5),
          updatedAt: DateTime(2026, 5, 2),
        );

        final notifier = container.read(songFormStateProvider.notifier)
          ..initFromSong(existing)
          ..updateOurBpm('140');

        final success = await notifier.saveSong(
          songRepo: repository,
          uid: 'user-1',
          bandId: 'band-1',
          isEditing: true,
          existingSong: existing,
        );

        expect(success, isTrue);
        expect(repository.updatedBandSong, isNotNull);
        expect(repository.updatedBandSong!.id, 'band-song-1');
        expect(repository.updatedBandSong!.ourBPM, 140);
        // The personal library must not be touched.
        expect(repository.updatedSong, isNull);
        expect(repository.savedSong, isNull);
      },
    );
  });

  group('a bandmate saves while the form is open', () {
    late ProviderContainer container;
    late _RecordingSongRepository repository;
    late SongFormStateNotifier notifier;

    final opened = Song(
      id: 'song-1',
      title: 'Title',
      artist: 'Artist',
      ourBPM: 100,
      notes: 'old',
      bandId: 'band-1',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

    setUp(() {
      container = ProviderContainer();
      repository = _RecordingSongRepository();
      notifier = container.read(songFormStateProvider.notifier)
        ..initFromSong(opened);
    });
    tearDown(() => container.dispose());

    Future<bool> save(Song live) => notifier.saveSong(
      songRepo: repository,
      uid: 'user-1',
      bandId: 'band-1',
      isEditing: true,
      existingSong: live,
    );

    test('their change to another field survives', () async {
      notifier.updateTitle('My title');
      expect(await save(opened.copyWith(ourBPM: 140)), isTrue);

      expect(repository.updatedBandSong!.title, 'My title');
      expect(repository.updatedBandSong!.ourBPM, 140);
    });

    test('a capo set here is saved, one a bandmate set survives', () async {
      notifier.updateTitle('My title');
      expect(await save(opened.copyWith(capo: 4)), isTrue);
      expect(repository.updatedBandSong!.capo, 4);

      notifier.initFromSong(opened);
      notifier.updateCapo(2);
      expect(await save(opened), isTrue);
      expect(repository.updatedBandSong!.capo, 2);
    });

    test(
      'the same field changed by both is refused, not overwritten',
      () async {
        notifier.updateNotes('mine');
        expect(await save(opened.copyWith(notes: 'theirs')), isFalse);

        expect(repository.updatedBandSong, isNull);
        final state = container.read(songFormStateProvider);
        expect(state.error?.message, contains('changed in another session'));
        expect(state.hasUnsavedChanges, isTrue);
        expect(state.formData.notes, 'mine');
      },
    );

    test('a second save keeps the first one and their later change', () async {
      notifier.updateTitle('My title');
      await save(opened.copyWith(ourBPM: 140));
      final stored = repository.updatedBandSong!;

      notifier.updateArtist('My artist');
      await save(stored.copyWith(notes: 'theirs'));

      final second = repository.updatedBandSong!;
      expect(second.title, 'My title');
      expect(second.artist, 'My artist');
      expect(second.ourBPM, 140);
      expect(second.notes, 'theirs');
    });

    test('a second save before the stream updates keeps the first', () async {
      final live = opened.copyWith(ourBPM: 140);
      notifier.updateTitle('My title');
      await save(live);
      notifier.updateArtist('My artist');
      await save(live);

      expect(repository.updatedBandSong!.title, 'My title');
      expect(repository.updatedBandSong!.artist, 'My artist');
      expect(repository.updatedBandSong!.ourBPM, 140);
    });
  });

  group('new-song draft id (issue #78 duplicates)', () {
    late ProviderContainer container;
    late _RecordingSongRepository repository;

    setUp(() {
      container = ProviderContainer();
      repository = _RecordingSongRepository();
    });

    tearDown(() {
      container.dispose();
    });

    test('autoSave reuses the same song id across calls', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Hit the Lights');
      await notifier.autoSave(songRepo: repository, uid: 'user-1');

      notifier.updateArtist('Metallica');
      await notifier.autoSave(songRepo: repository, uid: 'user-1');

      expect(repository.savedSongs, hasLength(2));
      expect(repository.savedSongs[0].id, repository.savedSongs[1].id);
    });

    test('manual save after autoSave keeps the autosaved id', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Hit the Lights');
      await notifier.autoSave(songRepo: repository, uid: 'user-1');

      notifier.updateArtist('Metallica');
      await notifier.saveSong(songRepo: repository, uid: 'user-1');

      expect(repository.savedSongs, hasLength(2));
      expect(repository.savedSongs[0].id, repository.savedSongs[1].id);
    });

    test('reset starts a fresh draft id', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Song A');
      await notifier.autoSave(songRepo: repository, uid: 'user-1');

      notifier.reset();
      notifier.updateTitle('Song B');
      await notifier.autoSave(songRepo: repository, uid: 'user-1');

      expect(repository.savedSongs, hasLength(2));
      expect(repository.savedSongs[0].id, isNot(repository.savedSongs[1].id));
    });
  });

  group('autoSave outcomes (honest save feedback)', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer();
    });

    tearDown(() {
      container.dispose();
    });

    test('clean form is a noOp', () async {
      final notifier = container.read(songFormStateProvider.notifier);
      final outcome = await notifier.autoSave(
        songRepo: _RecordingSongRepository(),
        uid: 'user-1',
      );
      expect(outcome, AutoSaveOutcome.noOp);
    });

    test('successful write is saved and clears dirty state', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Song');
      final outcome = await notifier.autoSave(
        songRepo: _RecordingSongRepository(),
        uid: 'user-1',
      );
      expect(outcome, AutoSaveOutcome.saved);
      expect(container.read(songFormStateProvider).hasUnsavedChanges, isFalse);
    });

    test('permission error is failed and surfaces state.error', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Song');
      final outcome = await notifier.autoSave(
        songRepo: _ThrowingSongRepository(ApiError.permission()),
        uid: 'user-1',
      );
      expect(outcome, AutoSaveOutcome.failed);
      final state = container.read(songFormStateProvider);
      expect(state.error, isNotNull);
      expect(state.isAutoSaving, isFalse);
      // Still dirty: the data was rejected, not stored anywhere.
      expect(state.hasUnsavedChanges, isTrue);
    });

    test('network timeout is queued, NOT failed (offline queue)', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Song');
      final outcome = await notifier.autoSave(
        songRepo: _ThrowingSongRepository(ApiError.network()),
        uid: 'user-1',
      );
      expect(outcome, AutoSaveOutcome.queued);
      final state = container.read(songFormStateProvider);
      // No error banner, no retry loop: Firestore's persistent queue has it.
      expect(state.error, isNull);
      expect(state.hasUnsavedChanges, isFalse);
    });

    test('the save button tells a waiting save from a failed one', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Song');
      final offline = _ThrowingSongRepository(ApiError.network());
      expect(await notifier.saveSong(songRepo: offline, uid: 'user-1'), isTrue);
      expect(notifier.savedOffline, isTrue);
      expect(container.read(songFormStateProvider).error, isNull);

      final online = _RecordingSongRepository();
      await notifier.saveSong(songRepo: online, uid: 'user-1');
      expect(notifier.savedOffline, isFalse);
    });

    test('offline, a new linked song is failed: nothing is queued', () async {
      final notifier = container.read(songFormStateProvider.notifier)
        ..selectSuggestion(
          const SongSuggestion(
            id: 'canonical-1',
            title: 'Song One',
            artist: 'Artist One',
            source: SuggestionSource.canonical,
            type: SuggestionType.exact,
            canonicalSongId: 'canonical-1',
          ),
        );
      final offline = _ThrowingSongRepository(ApiError.network());
      expect(
        await notifier.saveSong(songRepo: offline, uid: 'user-1'),
        isFalse,
      );
      final state = container.read(songFormStateProvider);
      expect(state.error, isNotNull);
      expect(state.hasUnsavedChanges, isTrue);
    });

    test('offline edit to a linked song is failed and stays dirty', () async {
      // Linked songs are updated in a transaction, which is never queued
      // offline: saying "queued" here lost the edit.
      final existing = Song(
        id: 'song-1',
        title: 'Song',
        artist: 'Artist',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        canonicalSongId: 'canonical-1',
      );
      final notifier = container.read(songFormStateProvider.notifier)
        ..initFromSong(existing)
        ..updateTitle('Song (edited)');
      final outcome = await notifier.autoSave(
        songRepo: _ThrowingSongRepository(ApiError.network()),
        uid: 'user-1',
        isEditing: true,
        existingSong: existing,
      );
      expect(outcome, AutoSaveOutcome.failed);
      final state = container.read(songFormStateProvider);
      expect(state.error?.isNetwork, isTrue);
      expect(state.isAutoSaving, isFalse);
      expect(state.hasUnsavedChanges, isTrue);
    });

    test('a form save keeps the song tuning preset', () async {
      final existing = Song(
        id: 'song-1',
        title: 'Song',
        artist: 'Artist',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        defaultTuningPresetId: 'drop-d',
      );
      final repository = _RecordingSongRepository();
      final notifier = container.read(songFormStateProvider.notifier)
        ..initFromSong(existing)
        ..updateTitle('Song (edited)');
      await notifier.autoSave(
        songRepo: repository,
        uid: 'user-1',
        isEditing: true,
        existingSong: existing,
      );
      expect(repository.updatedSong?.defaultTuningPresetId, 'drop-d');
    });

    test('setters no-op on identical values (resume re-sync)', () {
      final notifier = container.read(songFormStateProvider.notifier)
        ..updateTitle('Song');
      notifier.clearUnsavedChanges();

      // App-resume re-copies unchanged controller text through the setters;
      // that must not look like an edit (it retried failed saves forever).
      notifier
        ..updateTitle('Song')
        ..updateArtist('')
        ..updateNotes('');
      expect(container.read(songFormStateProvider).hasUnsavedChanges, isFalse);

      notifier.updateTitle('Song (edited)');
      expect(container.read(songFormStateProvider).hasUnsavedChanges, isTrue);
    });
  });
}

class _ThrowingSongRepository extends _RecordingSongRepository {
  _ThrowingSongRepository(this.error);
  final Object error;

  @override
  Future<void> saveSong(Song song, {String? uid}) async => throw error;

  @override
  Future<void> updateSong(Song song, {String? uid}) async => throw error;

  @override
  Future<void> saveSongEdit(
    Song edited, {
    required Song original,
    String? uid,
    String? bandId,
  }) async => throw error;
}

class _FakeCanonicalSongFunctionService
    implements CanonicalSongFunctionService {
  SongSuggestion? ensuredSuggestion;

  @override
  Future<EnsureCanonicalSongResult> ensureCanonicalSong({
    required String title,
    required String artist,
    String? musicBrainzId,
    String? isrc,
    String? spotifyId,
    String? album,
    int? durationMs,
  }) async {
    return const EnsureCanonicalSongResult(
      canonicalSongId: 'canonical-from-musicbrainz',
      canonicalRevision: 1,
    );
  }

  @override
  Future<EnsureCanonicalSongResult> ensureFromSuggestion(
    SongSuggestion suggestion,
  ) async {
    ensuredSuggestion = suggestion;
    return ensureCanonicalSong(
      title: suggestion.title,
      artist: suggestion.artist,
      musicBrainzId: suggestion.musicBrainzId,
      album: suggestion.album,
      durationMs: suggestion.durationMs,
    );
  }
}

class _RecordingSongRepository implements SongRepository {
  Song? savedSong;
  Song? updatedSong;
  Song? savedBandSong;
  Song? updatedBandSong;
  final savedSongs = <Song>[];

  @override
  Future<void> addSongToBand({
    required Song song,
    required String bandId,
    String? contributorId,
    String? contributorName,
  }) async {}

  @override
  Future<void> addSongToBandById(String songId, String bandId) async {}

  @override
  Future<void> deleteBandSong(String bandId, String songId) async {}

  @override
  Future<void> deleteSong(String songId, {String? uid}) async {}

  @override
  Future<List<Song>> getBandSongs(String bandId) async => [];

  @override
  Future<List<Song>> getSongs(String uid) async => [];

  @override
  Future<void> revertBandSongToCanonical(Song song, String bandId) async {}

  @override
  Future<void> revertSongToCanonical(Song song, {String? uid}) async {}

  @override
  Future<void> saveBandSong(Song song, String bandId) async {
    savedBandSong = song;
  }

  @override
  Future<void> saveSong(Song song, {String? uid}) async {
    savedSong = song;
    savedSongs.add(song);
  }

  @override
  Future<void> updateBandSong(Song song, String bandId) async {
    updatedBandSong = song;
  }

  @override
  Future<void> updateSong(Song song, {String? uid}) async {
    updatedSong = song;
  }

  @override
  Future<void> saveSongEdit(
    Song edited, {
    required Song original,
    String? uid,
    String? bandId,
  }) async {
    if (bandId != null) {
      updatedBandSong = edited;
    } else {
      updatedSong = edited;
    }
  }

  @override
  Future<bool> updateSongFields(
    String songId, {
    Map<String, dynamic> fields = const {},
    List<String> addTags = const [],
    String? uid,
    String? bandId,
  }) async => false;

  @override
  Stream<List<Song>> watchBandSongs(String bandId) => const Stream.empty();

  @override
  Stream<List<Song>> watchSongs(String uid) => const Stream.empty();
}
