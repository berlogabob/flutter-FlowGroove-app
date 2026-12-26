// Two phones change one song, one of them without a connection: a plain song,
// a band song and a song linked to the catalog.

import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/repositories/firestore_song_repository.dart';
import 'package:flowgroove/utils/confirmed_write.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart' show when;

import '../helpers/two_phones.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeServer server;
  late FakePhone anna;
  late FakePhone ben;

  FirestoreSongRepository songs(FakePhone phone) =>
      FirestoreSongRepository(firestore: phone, auth: signedIn());

  setUp(() {
    deviceNetwork('wifi');
    server = FakeServer()
      ..put(
        'canonical_songs/c1',
        CanonicalSong(
          id: 'c1',
          title: 'Catalog title',
          artist: 'Catalog artist',
          baseKey: 'C',
          baseBpm: 100,
        ).toJson(),
      );
    anna = FakePhone(server);
    ben = FakePhone(server);
  });

  for (final (name, bandId, canonicalSongId) in [
    ('a plain song', null, null),
    ('a band song', 'b1', null),
    ('a catalog song', null, 'c1'),
    ('a catalog song of a band', 'b1', 'c1'),
  ]) {
    group('$name:', () {
      final path = bandId == null ? 'users/u1/songs/s1' : 'bands/b1/songs/s1';
      final song = Song(
        id: 's1',
        title: 'Catalog title',
        artist: 'Catalog artist',
        originalKey: 'C',
        originalBPM: 100,
        ourKey: 'D',
        ourBPM: 100,
        notes: 'Old',
        tags: const ['old'],
        canonicalSongId: canonicalSongId,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      );
      late Song opened;

      /// The song as the server has it, read the way the app reads it.
      Future<Song> stored() async {
        final doc = server.docs[path]!;
        if (canonicalSongId == null) return Song.fromJson(doc);
        expect(doc['deletedAt'], isNull);
        return Song.fromJson({
          ...(doc['materialized'] as Map).cast<String, dynamic>(),
          'latestCommitId': doc['latestCommitId'],
        });
      }

      setUp(() async {
        await (bandId == null
            ? songs(anna).saveSong(song)
            : songs(anna).saveBandSong(song, bandId));
        anna.sync();
        ben.sync();
        opened = song.copyWith(
          bandId: bandId,
          latestCommitId: server.docs[path]!['latestCommitId'],
          libraryBaseRevision: canonicalSongId == null ? null : 1,
        );
      });

      Future<void> offlineThenOnline(
        Future<void> Function(FirestoreSongRepository songs) change,
      ) async {
        anna.online = false;
        final write = change(songs(anna));
        expect(
          await awaitServerAck(
            write,
            deadline: const Duration(milliseconds: 200),
          ),
          WriteAck.queued,
        );
        await songs(ben).saveSongEdit(
          opened.copyWith(notes: 'Hers', ourBPM: 90),
          original: opened,
          bandId: bandId,
        );
        anna.reconnect();
        await write;
      }

      test('a tag and a tuning from the list or the tuner', () async {
        await offlineThenOnline(
          (songs) => songs.updateSongFields(
            's1',
            fields: {'defaultTuningPresetId': 'drop_d'},
            addTags: ['live'],
            bandId: bandId,
          ),
        );
        final now = await stored();
        expect(now.defaultTuningPresetId, 'drop_d');
        expect(now.tags, ['old', 'live']);
        expect(now.notes, 'Hers');
        expect(now.ourBPM, 90);
      });

      test('an edit on the song page', () async {
        await offlineThenOnline(
          (songs) => songs.saveSongEdit(
            opened.copyWith(ourKey: 'C', title: 'Mine'),
            original: opened,
            bandId: bandId,
          ),
        );
        final now = await stored();
        expect(now.ourKey, 'C');
        expect(now.title, 'Mine');
        expect(now.notes, 'Hers');
        expect(now.ourBPM, 90);
        if (canonicalSongId == null) return;
        final doc = server.docs[path]!;
        // C is the catalog's key, so it is no change of this song any more.
        expect((doc['delta'] as Map).keys, isNot(contains('ourKey')));
        expect((doc['delta'] as Map)['ourBPM'], 90);
        final commit = server.docs['$path/commits/${doc['latestCommitId']}'];
        expect(commit!['operation'], 'update');
      });

      test('deleted without a connection, and Undo', () async {
        final repo = songs(anna);
        anna.online = false;
        Future<WriteAck> quick(Future<void> write) =>
            awaitServerAck(write, deadline: const Duration(milliseconds: 200));
        expect(
          await quick(
            bandId == null
                ? repo.deleteSong('s1')
                : repo.deleteBandSong(bandId, 's1'),
          ),
          WriteAck.queued,
        );
        final local = anna.local[path];
        expect(local == null || local['deletedAt'] != null, isTrue);
        expect(
          await quick(
            bandId == null
                ? repo.saveSong(opened)
                : repo.saveBandSong(opened, bandId),
          ),
          WriteAck.queued,
        );
        anna.reconnect();
        expect((await stored()).notes, 'Old');
      });
    });
  }

  group('a band copy names who added it, never an e-mail address:', () {
    for (final (given, displayName, stored) in [
      (null, null, 'Unknown'),
      (null, 'Anna', 'Anna'),
      ('anna@example.com', null, 'Unknown'),
      (null, 'anna@example.com', 'Unknown'),
      (' ', null, 'Unknown'),
      ('Ben', 'Anna', 'Ben'),
    ]) {
      test('$given, $displayName', () async {
        final auth = signedIn();
        final user = auth.currentUser!;
        when(user.displayName).thenReturn(displayName);
        when(user.email).thenReturn('anna@example.com');
        await FirestoreSongRepository(
          firestore: anna,
          auth: auth,
        ).addSongToBand(
          song: Song(
            id: 's1',
            title: 'Blue',
            artist: 'Us',
            createdAt: DateTime(2026),
            updatedAt: DateTime(2026),
          ),
          bandId: 'b1',
          contributorName: given,
        );
        final copy = server.docs.entries.singleWhere(
          (e) => e.key.startsWith('bands/b1/songs/'),
        );
        expect(copy.value['contributedBy'], stored);
        expect('${copy.value}', isNot(contains('example.com')));
      });
    }
  });
}
