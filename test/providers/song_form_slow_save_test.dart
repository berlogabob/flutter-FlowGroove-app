import 'dart:async';

import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/song_form_provider.dart';
import 'package:flowgroove/repositories/firestore_song_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_song_repository.dart';
import '../helpers/two_phones.dart';

const _catalogSong = SongSuggestion(
  id: 'canonical-1',
  title: 'Song One',
  artist: 'Artist One',
  source: SuggestionSource.canonical,
  type: SuggestionType.exact,
  canonicalSongId: 'canonical-1',
  album: 'Album One',
  durationMs: 1000,
  musicBrainzId: 'mb-1',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSongRepository repo;
  late FakeCatalogService catalog;
  late ProviderContainer container;
  late SongFormStateNotifier notifier;

  setUp(() {
    repo = FakeSongRepository();
    catalog = FakeCatalogService('canonical-mb');
    container = ProviderContainer(
      overrides: [
        canonicalSongFunctionServiceProvider.overrideWithValue(catalog),
      ],
    );
    notifier = container.read(songFormStateProvider.notifier);
  });
  tearDown(() => container.dispose());

  SongFormState form() => container.read(songFormStateProvider);
  Future<AutoSaveOutcome> autoSave() =>
      notifier.autoSave(songRepo: repo, uid: 'u1');
  Future<bool> save() => notifier.saveSong(songRepo: repo, uid: 'u1');

  group('text typed while a save is running', () {
    test('keeps the form not saved after an auto-save', () async {
      repo.gate = Completer();
      notifier.updateTitle('Song');
      final saving = autoSave();
      await pumpEventQueue();
      notifier.updateNotes('typed later');
      repo.gate!.complete();
      expect(await saving, AutoSaveOutcome.saved);

      expect(form().hasUnsavedChanges, isTrue);
      expect(form().isAutoSaving, isFalse);
      await autoSave();
      expect(repo.writes.last.notes, 'typed later');
      expect(repo.writes.last.id, repo.writes.first.id);
      expect(form().hasUnsavedChanges, isFalse);
    });

    test('keeps the form not saved after the Save button', () async {
      repo.gate = Completer();
      notifier.updateTitle('Song');
      final saving = save();
      await pumpEventQueue();
      notifier.updateNotes('typed later');
      repo.gate!.complete();
      expect(await saving, isTrue);

      expect(form().hasUnsavedChanges, isTrue);
      expect(form().isSaving, isFalse);
    });

    test('is stored when the user leaves before that save ends', () async {
      repo.gate = Completer();
      notifier.updateTitle('Song');
      final first = autoSave();
      await pumpEventQueue();
      notifier.updateNotes('typed later');
      final second = autoSave();
      // Another song is opened before either save has ended.
      notifier.reset();
      notifier.updateTitle('Other song');
      repo.gate!.complete();
      await Future.wait([first, second]);

      expect(repo.writes.map((s) => s.title), ['Song', 'Song']);
      expect(repo.writes.last.notes, 'typed later');
      expect(repo.writes.last.id, repo.writes.first.id);
      expect(form().formData.title, 'Other song');
      expect(form().hasUnsavedChanges, isTrue);
    });

    test('is not taken for a change made by someone else', () async {
      final opened = Song(
        id: 's1',
        title: 'A',
        artist: 'X',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      notifier.initFromSong(opened);
      repo.gate = Completer();
      notifier.updateTitle('AB');
      final first = notifier.autoSave(
        songRepo: repo,
        uid: 'u1',
        isEditing: true,
        existingSong: opened,
      );
      await pumpEventQueue();
      notifier.updateTitle('ABC');
      // The library already shows the first save.
      final second = notifier.saveSong(
        songRepo: repo,
        uid: 'u1',
        isEditing: true,
        existingSong: opened.copyWith(title: 'AB'),
      );
      await pumpEventQueue();
      repo.gate!.complete();
      await first;
      expect(await second, isTrue);
      expect(repo.writes.last.title, 'ABC');
    });
  });

  test('a failed save of a closed song leaves the next one alone', () async {
    repo
      ..gate = Completer()
      ..onWrite = (_) => throw ApiError.permission();
    notifier.updateTitle('Song');
    final saving = autoSave();
    await pumpEventQueue();
    notifier.reset();
    repo.gate!.complete();
    expect(await saving, AutoSaveOutcome.failed);
    expect(form().error, isNull);
  });

  group('auto-save of a picked catalog song', () {
    test('stores the link, album, duration and MusicBrainz id', () async {
      notifier.selectSuggestion(_catalogSong);
      expect(await autoSave(), AutoSaveOutcome.saved);

      final saved = repo.writes.last;
      expect(saved.canonicalSongId, 'canonical-1');
      expect(saved.album, 'Album One');
      expect(saved.durationMs, 1000);
      expect(saved.musicbrainzId, 'mb-1');
      expect(form().hasUnsavedChanges, isFalse);
    });

    test('stores the text first, before asking the catalog', () async {
      catalog.gate = Completer();
      notifier
        ..selectSuggestion(
          SongSuggestion.fromMusicBrainz(id: 'x', title: 'Song', artist: 'A'),
        )
        ..updateNotes('my notes');
      final saving = autoSave();
      await pumpEventQueue();
      expect(repo.writes.single.notes, 'my notes');
      expect(repo.writes.single.canonicalSongId, isNull);

      catalog.gate!.complete();
      expect(await saving, AutoSaveOutcome.saved);
      expect(repo.writes.last.canonicalSongId, 'canonical-mb');
      expect(repo.writes.last.notes, 'my notes');
    });

    test('offline the text waits to be sent and the link is retried', () async {
      repo.onWrite = (_) => throw ApiError.network();
      notifier.selectSuggestion(_catalogSong);
      expect(await autoSave(), AutoSaveOutcome.queued);
      expect(form().error, isNull);
      expect(form().hasUnsavedChanges, isTrue);

      repo.onWrite = null;
      expect(await autoSave(), AutoSaveOutcome.saved);
      expect(repo.writes.last.canonicalSongId, 'canonical-1');
      expect(form().hasUnsavedChanges, isFalse);
    });

    test('a slow link never puts older text over newer text', () async {
      catalog.gate = Completer();
      notifier.selectSuggestion(
        SongSuggestion.fromMusicBrainz(id: 'x', title: 'Song', artist: 'A'),
      );
      final first = autoSave();
      await pumpEventQueue();
      notifier.updateNotes('newer');
      final second = autoSave();
      await pumpEventQueue();
      catalog.gate!.complete();
      await Future.wait([first, second]);

      expect(repo.writes.last.notes, 'newer');
      expect(repo.writes.last.canonicalSongId, 'canonical-mb');
    });

    test('works with the real storage, on and off the catalog', () async {
      final server = FakeServer()
        ..put(
          'canonical_songs/canonical-1',
          CanonicalSong(
            id: 'canonical-1',
            title: 'Song One',
            artist: 'Artist One',
          ).toJson(),
        );
      final phone = FakePhone(server);
      final storage = FirestoreSongRepository(
        firestore: phone,
        auth: signedIn(),
      );
      Map<String, dynamic> stored() => server.docs.entries
          .singleWhere((e) => RegExp(r'^users/u1/songs/[^/]+$').hasMatch(e.key))
          .value;

      notifier
        ..selectSuggestion(_catalogSong)
        ..updateNotes('first');
      await notifier.autoSave(songRepo: storage, uid: 'u1');
      expect(stored()['canonicalSongId'], 'canonical-1');
      expect((stored()['materialized'] as Map)['notes'], 'first');

      notifier.updateNotes('second');
      await notifier.autoSave(songRepo: storage, uid: 'u1');
      expect(stored()['canonicalSongId'], 'canonical-1');
      expect((stored()['materialized'] as Map)['notes'], 'second');

      notifier.updateTitle('My own song');
      await notifier.autoSave(songRepo: storage, uid: 'u1');
      final song = Song.fromJson(stored());
      expect(song.title, 'My own song');
      expect(song.notes, 'second');
      expect(song.canonicalSongId, isNull);
      expect(song.album, isNull);
    });

    test('better album data found after an auto-save is saved too', () async {
      notifier.selectSuggestion(_catalogSong);
      await autoSave();
      notifier.refineSuggestionMetadata(album: 'Right Album');
      expect(form().hasUnsavedChanges, isTrue);
      await autoSave();
      expect(repo.writes.last.album, 'Right Album');
    });
  });
}
