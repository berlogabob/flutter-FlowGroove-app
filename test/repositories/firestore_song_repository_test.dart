// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/link.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/repositories/doc_patch.dart' show EditClash;
import 'package:flowgroove/repositories/firestore_song_repository.dart';
import 'package:flowgroove/repositories/firestore_timeout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../helpers/fake_firestore.dart';
import '../helpers/mocks.mocks.dart';

const _path = 'users/u1/songs/s1';

void main() {
  late FakeFirestore firestore;
  late FirestoreSongRepository repo;

  setUp(() {
    firestore = FakeFirestore();
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    final auth = MockFirebaseAuth();
    when(auth.currentUser).thenReturn(user);
    repo = FirestoreSongRepository(firestore: firestore, auth: auth);
    firestore.docs['canonical_songs/c1'] = CanonicalSong(
      id: 'c1',
      title: 'Catalog title',
      artist: 'Catalog artist',
      baseKey: 'C',
      baseBpm: 100,
    ).toJson();
  });

  Song song({String? canonicalSongId = 'c1'}) => Song(
    id: 's1',
    title: 'Catalog title',
    artist: 'Catalog artist',
    originalKey: 'C',
    originalBPM: 100,
    ourKey: 'C',
    ourBPM: 100,
    canonicalSongId: canonicalSongId,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Future<Song> stored() async => (await repo.getSongs('u1')).single;

  group('updateSongFields', () {
    test('of a linked song changes only those fields, with a history '
        'entry', () async {
      await repo.saveSong(song().copyWith(notes: 'Slow', tags: ['ready']));
      final before = firestore.docs[_path]!;
      final parent = before['latestCommitId'];
      (before['materialized'] as Map)['title'] = 'Only in the stored copy';

      final waits = await repo.updateSongFields(
        's1',
        fields: {'defaultTuningPresetId': 'guitar:drop_d'},
        addTags: ['live', 'ready'],
      );

      expect(waits, isFalse);
      final read = await stored();
      expect(read.tags, ['ready', 'live']);
      expect(read.defaultTuningPresetId, 'guitar:drop_d');
      expect(read.notes, 'Slow');
      final after = firestore.docs[_path]!;
      final materialized = after['materialized'] as Map;
      expect(materialized['title'], 'Only in the stored copy');
      expect(materialized['tags'], ['ready', 'live']);
      expect(materialized['defaultTuningPresetId'], 'guitar:drop_d');
      final commit =
          firestore.docs['$_path/commits/${after['latestCommitId']}']!;
      expect(commit['parentCommitId'], parent);
      expect(commit['authorId'], 'u1');
      expect((commit['delta'] as Map)['notes'], 'Slow');
      expect((commit['delta'] as Map)['tags'], ['ready', 'live']);
    });

    test('writes a band song to the band', () async {
      const path = 'bands/b1/songs/s1';
      firestore.docs[path] = song(canonicalSongId: null).toJson();
      await repo.updateSongFields('s1', addTags: ['live'], bandId: 'b1');
      expect(firestore.docs[path]!['tags'], ['live']);
      expect(firestore.docs[_path], isNull);
    });

    test(
      'stores a song linked by an old version in the current shape',
      () async {
        firestore.docs[_path] = song().copyWith(notes: 'Slow').toJson();
        await repo.updateSongFields('s1', addTags: ['live']);
        expect(firestore.docs[_path]!['schemaVersion'], 2);
        final read = await stored();
        expect(read.notes, 'Slow');
        expect(read.tags, ['live']);
      },
    );

    test('of a linked song waits on the phone without a connection', () {
      fakeAsync((async) {
        repo.saveSong(song());
        async.flushMicrotasks();
        firestore.offline = true;
        bool? waits;
        repo.updateSongFields('s1', addTags: ['live']).then((w) => waits = w);
        async.elapse(const Duration(seconds: 11));
        expect(waits, isTrue);
        expect((firestore.docs[_path]!['delta'] as Map)['tags'], ['live']);
      });
    });

    test('does not bring a deleted song back', () async {
      final notFound = throwsA(
        isA<ApiError>().having((e) => e.isNotFound, 'not found', true),
      );
      await expectLater(
        repo.updateSongFields('s1', addTags: ['live']),
        notFound,
      );
      await repo.saveSong(song());
      await repo.deleteSong('s1');
      await expectLater(
        repo.updateSongFields('s1', addTags: ['live']),
        notFound,
      );
    });

    test('refuses a field that songs do not have', () async {
      await expectLater(
        repo.updateSongFields('s1', fields: {'ownerId': 'u2'}),
        throwsArgumentError,
      );
    });
  });

  group('a song linked to the catalog', () {
    test('two edits from the same old copy are both saved, and someone '
        "else's text is not replaced", () async {
      await repo.saveSong(song().copyWith(notes: 'Slow'));
      final opened = await stored();
      Future<void> edit(Song edited) =>
          repo.saveSongEdit(edited, original: opened);

      await edit(opened.copyWith(notes: null, ourKey: 'D'));
      await edit(opened.copyWith(notes: 'Fast', ourKey: 'E'));
      expect((await stored()).notes, 'Fast');
      expect((await stored()).ourKey, 'E');

      await repo.updateSongFields('s1', fields: {'notes': 'Theirs'});
      await expectLater(
        edit(opened.copyWith(notes: 'Mine')),
        throwsA(isA<EditClash>()),
      );
      await edit(opened.copyWith(ourBPM: 90));
      expect((await stored()).notes, 'Theirs');
      expect((await stored()).ourBPM, 90);
    });

    test('keeps the fields the user edited after save and reload', () async {
      await repo.saveSong(song());
      await repo.updateSong(
        (await stored()).copyWith(
          title: 'My title',
          artist: 'My artist',
          originalKey: 'Em',
          originalBPM: 91,
          spotifyUrl: 'https://open.spotify.com/track/1',
          deezerId: 'd1',
          variantType: 'live',
          variantOf: 's0',
          links: [Link(type: Link.typeOther, url: 'https://example.com')],
        ),
      );
      // Another save must not put the catalog's values back.
      await repo.updateSong((await stored()).copyWith(notes: 'Slow'));

      final read = await stored();
      expect(read.title, 'My title');
      expect(read.artist, 'My artist');
      expect(read.originalKey, 'Em');
      expect(read.originalBPM, 91);
      expect(read.spotifyUrl, 'https://open.spotify.com/track/1');
      expect(read.deezerId, 'd1');
      expect(read.variantType, 'live');
      expect(read.variantOf, 's0');
      expect(read.links.single.url, 'https://example.com');
      expect(read.notes, 'Slow');
      final materialized = firestore.docs[_path]!['materialized'] as Map;
      expect(materialized['title'], 'My title');
    });

    test('saveSong refuses to replace a newer edit', () async {
      await repo.saveSong(song());
      final opened = await stored();
      // Another device saves in the meantime.
      await repo.updateSong(opened.copyWith(notes: 'Newer notes'));

      await expectLater(
        repo.saveSong(opened.copyWith(ourBPM: 120)),
        throwsA(
          isA<ApiError>().having((e) => e.isValidation, 'conflict', true),
        ),
      );
      expect((await stored()).notes, 'Newer notes');
    });

    test('saving an existing song keeps fields this build does not know '
        'and continues its history', () async {
      await repo.saveSong(song());
      final doc = firestore.docs[_path]!;
      final firstCommit = doc['latestCommitId'];
      doc['fromNewerApp'] = 1;
      (doc['delta'] as Map)['fromNewerApp'] = 2;
      (doc['materialized'] as Map)['fromNewerApp'] = 3;

      await repo.saveSong((await stored()).copyWith(notes: 'Slow'));

      final after = firestore.docs[_path]!;
      expect(after['fromNewerApp'], 1);
      expect((after['delta'] as Map)['fromNewerApp'], 2);
      expect((after['materialized'] as Map)['fromNewerApp'], 3);
      expect((await stored()).notes, 'Slow');
      final commit =
          firestore.docs['$_path/commits/${after['latestCommitId']}'];
      expect(commit!['operation'], 'update');
      expect(commit['parentCommitId'], firstCommit);
    });

    test(
      'a value taken back to the catalog leaves the saved changes',
      () async {
        await repo.saveSong(song().copyWith(ourBPM: 120));
        await repo.saveSong((await stored()).copyWith(ourBPM: 100));
        expect(firestore.docs[_path]!['delta'], isEmpty);
      },
    );

    test('saveSong brings a deleted song back (Undo)', () async {
      await repo.saveSong(song().copyWith(notes: 'Slow'));
      final before = await stored();
      await repo.deleteSong('s1');
      expect(await repo.getSongs('u1'), isEmpty);

      await repo.saveSong(before);
      expect((await stored()).notes, 'Slow');
    });

    test('a new one still waits on the phone without a connection', () {
      fakeAsync((async) {
        firestore.offline = true;
        Object? error;
        repo.saveSong(song()).catchError((Object e) => error = e);
        async.elapse(const Duration(seconds: 31));
        expect(error, isA<WriteStillWaiting>());
        expect((error! as ApiError).isNetwork, isTrue);
        expect(firestore.docs[_path], isNotNull);
      });
    });
  });
}
