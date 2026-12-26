// Two people have the same song, setlist, rehearsal or band open. Different
// parts: both stay. The same text: the second one is asked first.

import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/repositories/doc_patch.dart' show EditClash;
import 'package:flowgroove/repositories/firestore_band_repository.dart';
import 'package:flowgroove/repositories/firestore_rehearsal_repository.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/repositories/firestore_song_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/two_phones.dart';

const _band = 'bands/b1';
const _song = 'bands/b1/songs/s1';
const _setlist = 'bands/b1/setlists/l1';
const _rehearsal = 'bands/b1/rehearsals/r1';

Json _firstSection(FakeServer server) =>
    (server.docs[_song]!['sections'] as List).first as Json;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final day = DateTime(2026);
  final band = Band(
    id: 'b1',
    name: 'Old name',
    description: 'Old text',
    createdBy: 'u1',
    createdAt: day,
    tags: const ['rock'],
    members: [BandMember(uid: 'u1', role: BandMember.roleAdmin)],
  );
  final song = Song(
    id: 's1',
    title: 'Blue',
    artist: 'Us',
    bandId: 'b1',
    notes: 'Old notes',
    sections: [
      Section(id: 'v', name: 'Verse'),
      Section(id: 'c', name: 'Chorus'),
    ],
    createdAt: day,
    updatedAt: day,
  );
  final setlist = Setlist(
    id: 'l1',
    bandId: 'b1',
    name: 'Gig',
    createdAt: day,
    updatedAt: day,
  );
  final rehearsal = Rehearsal(
    id: 'r1',
    bandId: 'b1',
    createdBy: 'u1',
    title: 'Prep',
    notes: 'Old notes',
    candidateSlots: const [],
    createdAt: day,
    updatedAt: day,
  );

  late FakeServer server;
  late FakePhone anna;
  late FakePhone ben;

  setUp(() {
    deviceNetwork('wifi');
    server = FakeServer()
      ..put(_band, band.toJson())
      ..put(_song, song.toJson())
      ..put(_setlist, setlist.toJsonForSave())
      ..put(_rehearsal, rehearsal.toJson());
    anna = FakePhone(server);
    ben = FakePhone(server);
  });

  Future<void> editSong(FakePhone phone, Song edited) =>
      FirestoreSongRepository(
        firestore: phone,
        auth: signedIn(),
      ).saveSongEdit(edited, original: song, bandId: 'b1');
  Future<void> editBand(FakePhone phone, Band edited, {Band? original}) =>
      FirestoreBandRepository(
        firestore: phone,
        auth: signedIn(),
      ).saveBandEdit(edited, original: original ?? band);
  Future<void> editSetlist(FakePhone phone, Setlist edited) =>
      FirestoreSetlistRepository(
        firestore: phone,
        auth: signedIn(),
      ).saveSetlistEdit(edited, original: setlist);
  Future<void> editRehearsal(FakePhone phone, Rehearsal edited) =>
      FirestoreRehearsalRepository(
        firestore: phone,
        auth: signedIn(),
      ).saveRehearsalEdit(edited, original: rehearsal);

  group('different parts both stay:', () {
    test('song', () async {
      await editSong(anna, song.copyWith(ourKey: 'Am'));
      await editSong(ben, song.copyWith(notes: 'New notes'));
      expect(server.docs[_song]!['ourKey'], 'Am');
      expect(server.docs[_song]!['notes'], 'New notes');
    });
    test('band', () async {
      await editBand(anna, band.copyWith(name: 'New name'));
      await editBand(ben, band.copyWith(description: 'New text'));
      expect(server.docs[_band]!['name'], 'New name');
      expect(server.docs[_band]!['description'], 'New text');
    });
  });

  group('the same text asks the second one:', () {
    test('setlist', () async {
      await editSetlist(anna, setlist.copyWith(name: 'Hers'));
      await expectLater(
        editSetlist(ben, setlist.copyWith(name: 'His')),
        throwsException,
      );
      expect(server.docs[_setlist]!['name'], 'Hers');
    });
    test('rehearsal', () async {
      await editRehearsal(anna, rehearsal.copyWith(notes: 'Hers'));
      await expectLater(
        editRehearsal(ben, rehearsal.copyWith(notes: 'His')),
        throwsException,
      );
      expect(server.docs[_rehearsal]!['notes'], 'Hers');
    });
    test('band, and saving again replaces it', () async {
      await editBand(anna, band.copyWith(description: 'Hers'));
      final his = band.copyWith(description: 'His');
      await expectLater(editBand(ben, his), throwsA(isA<EditClash>()));
      expect(server.docs[_band]!['description'], 'Hers');
      await editBand(ben, his);
      expect(server.docs[_band]!['description'], 'His');
    });
    test('song: refused, also when saved again by itself', () async {
      await editSong(anna, song.copyWith(notes: 'Hers'));
      for (var i = 0; i < 2; i++) {
        await expectLater(
          editSong(ben, song.copyWith(notes: 'His')),
          throwsA(isA<EditClash>()),
        );
      }
      expect(server.docs[_song]!['notes'], 'Hers');
    });
    test('song: the same words of one section', () async {
      Song withWords(String words) => song.copyWith(
        sections: [
          song.sections.first.copyWith(notes: words),
          song.sections.last,
        ],
      );
      await editSong(anna, withWords('Hers'));
      await expectLater(
        editSong(ben, withWords('His')),
        throwsA(isA<EditClash>()),
      );
      expect(_firstSection(server)['notes'], 'Hers');
    });
  });

  // The screen still shows the copy from before the first save: the library
  // has not received it yet.
  group('one person saving twice from the same old copy is never asked:', () {
    test('song', () async {
      await editSong(anna, song.copyWith(notes: 'First'));
      await editSong(anna, song.copyWith(notes: 'Second'));
      expect(server.docs[_song]!['notes'], 'Second');
    });
    test('a section of a song', () async {
      for (final words in ['First', 'Second']) {
        await editSong(
          anna,
          song.copyWith(
            sections: [
              song.sections.first.copyWith(notes: words),
              song.sections.last,
            ],
          ),
        );
      }
      expect(_firstSection(server)['notes'], 'Second');
    });
    test('band', () async {
      await editBand(anna, band.copyWith(name: 'First'));
      await editBand(anna, band.copyWith(name: 'Second'));
      expect(server.docs[_band]!['name'], 'Second');
    });
    test('setlist', () async {
      await editSetlist(anna, setlist.copyWith(name: 'First'));
      await editSetlist(anna, setlist.copyWith(name: 'Second'));
      expect(server.docs[_setlist]!['name'], 'Second');
    });
    test('setlist, with the first one still in the queue', () async {
      anna.online = false;
      final saves = [
        for (final name in ['First', 'Second'])
          editSetlist(anna, setlist.copyWith(name: name)),
      ];
      await pumpEventQueue();
      anna.reconnect();
      await Future.wait(saves);
      expect(server.docs[_setlist]!['name'], 'Second');
    });
    test('but is asked when someone else wrote after the first', () async {
      await editSetlist(anna, setlist.copyWith(name: 'First'));
      server.docs[_setlist]!['name'] = 'His';
      await expectLater(
        editSetlist(anna, setlist.copyWith(name: 'Second')),
        throwsA(isA<EditClash>()),
      );
      expect(server.docs[_setlist]!['name'], 'His');
    });
  });

  group('documents of older app versions:', () {
    test('no number, and a text stored empty or not at all', () async {
      server.docs[_setlist]!['description'] = '';
      server.docs[_band]!.remove('name');
      await editSetlist(anna, setlist.copyWith(description: 'New'));
      await editBand(
        anna,
        Band.fromJson(server.docs[_band]!).copyWith(name: 'New'),
        original: Band.fromJson(server.docs[_band]!),
      );
      expect(server.docs[_setlist]!['description'], 'New');
      expect(server.docs[_band]!['name'], 'New');
      expect(server.docs[_band]!['rev'], 1);
    });
    test(
      'a whole save by an old app in between clashes with nothing',
      () async {
        await editSetlist(anna, setlist.copyWith(name: 'Hers'));
        // It read the new name, changed the venue and dropped the number.
        server.put(
          _setlist,
          setlist.copyWith(name: 'Hers', eventLocation: 'Club').toJsonForSave(),
        );
        await editSetlist(anna, setlist.copyWith(description: 'New'));
        expect(server.docs[_setlist]!['eventLocation'], 'Club');
        expect(server.docs[_setlist]!['description'], 'New');
        expect(server.docs[_setlist]!['rev'], 1);
      },
    );
  });

  // The rules let a guest of one event change the named fields only.
  test('a guest who still has an old copy writes no number', () async {
    ben
      ..readsRefused = true
      ..keepsOldCopy = true;
    await editSetlist(ben, setlist.copyWith(eventLocation: 'Club'));
    expect(ben.writes.single.keys, {'eventLocation', 'updatedAt'});
  });

  test('every edit counts the revision number up', () async {
    await editSetlist(anna, setlist.copyWith(name: 'New'));
    expect(server.docs[_setlist]!['rev'], 1);
  });
}
