// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/link.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/repositories/firestore_song_repository.dart';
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

  group('a song linked to the catalog', () {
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
        async.elapse(const Duration(seconds: 11));
        expect((error! as ApiError).isNetwork, isTrue);
        expect(firestore.docs[_path], isNotNull);
      });
    });
  });
}
