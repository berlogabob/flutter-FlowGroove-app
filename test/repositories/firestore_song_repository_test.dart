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
  });
}
