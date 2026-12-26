// Two copies of the app on one account, against the Firebase emulators: what
// both save must be there in the end, also when one of them was offline.
//
//   firebase emulators:exec --project repsync-app-8685c \
//     --only auth,firestore \
//     "flutter test -d <device> integration_test/two_phones_test.dart"
@Tags(['firebase-emulator'])
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/repositories/doc_patch.dart' show EditClash;
import 'package:flowgroove/repositories/firestore_band_repository.dart';
import 'package:flowgroove/repositories/firestore_rehearsal_repository.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/repositories/firestore_song_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../test/helpers/firebase_emulator_harness.dart';

class _Phone {
  _Phone(this.firestore, FirebaseAuth auth)
    : bands = FirestoreBandRepository(firestore: firestore, auth: auth),
      songs = FirestoreSongRepository(firestore: firestore, auth: auth),
      setlists = FirestoreSetlistRepository(firestore: firestore, auth: auth),
      rehearsals = FirestoreRehearsalRepository(
        firestore: firestore,
        auth: auth,
      );

  final FirebaseFirestore firestore;
  final FirestoreBandRepository bands;
  final FirestoreSongRepository songs;
  final FirestoreSetlistRepository setlists;
  final FirestoreRehearsalRepository rehearsals;
}

/// A document type: how each phone changes it, and what must be stored then.
typedef _Case = ({
  String name,
  String path,
  Future<void> Function(_Phone phone) changeText,
  Future<void> Function(_Phone phone) changeSameText,
  Future<void> Function(_Phone phone) changeOther,
  String text,
  String other,
});

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  FirebaseApp? second;
  late _Phone one;
  late _Phone two;
  late String bandId;
  late List<_Case> cases;

  setUp(() async {
    final harness = await FirebaseEmulatorHarness.bootstrap();
    await harness.signOut();
    final email = harness.uniqueEmail();
    const password = 'Password123!';
    final user = await harness.createAndSeedUser(
      email: email,
      password: password,
    );
    final uid = user.user!.uid;

    // The second phone: an app instance with its own cache and connection.
    // One for all tests: on Android the first app stops working when another
    // one is deleted.
    if (second == null) {
      second = await Firebase.initializeApp(
        name: harness.uniqueId('phone'),
        options: harness.app.options,
      );
      await FirebaseAuth.instanceFor(app: second!)
          .useAuthEmulator('127.0.0.1', 9099);
      FirebaseFirestore.instanceFor(app: second!)
        ..useFirestoreEmulator('127.0.0.1', 8080)
        ..settings = const Settings(persistenceEnabled: false);
    }
    final auth = FirebaseAuth.instanceFor(app: second!);
    final firestore = FirebaseFirestore.instanceFor(app: second!);
    await auth.signInWithEmailAndPassword(email: email, password: password);

    one = _Phone(harness.firestore, harness.auth);
    two = _Phone(firestore, auth);
    addTearDown(() async {
      await one.firestore.enableNetwork();
      await harness.clearUserData(uid);
    });

    bandId = harness.uniqueId('band');
    final day = DateTime(2026);
    final band = Band(
      id: bandId,
      name: 'Band',
      description: 'Old',
      createdBy: uid,
      createdAt: day,
      members: [BandMember(uid: uid, role: BandMember.roleAdmin)],
      memberUids: [uid],
      adminUids: [uid],
    );
    final song = Song(
      id: 'song',
      title: 'Song',
      artist: 'Band',
      notes: 'Old',
      bandId: bandId,
      createdAt: day,
      updatedAt: day,
    );
    final setlist = Setlist(
      id: 'setlist',
      bandId: bandId,
      name: 'Gig',
      description: 'Old',
      createdAt: day,
      updatedAt: day,
    );
    final rehearsal = Rehearsal(
      id: 'rehearsal',
      bandId: bandId,
      createdBy: uid,
      title: 'Prep',
      notes: 'Old',
      candidateSlots: const [],
      createdAt: day,
      updatedAt: day,
    );
    await one.bands.saveBandToGlobal(band);
    await one.songs.saveBandSong(song, bandId);
    await one.setlists.saveBandSetlist(setlist, bandId);
    await one.rehearsals.saveRehearsal(rehearsal);

    Future<void> editBand(_Phone p, Band edited) =>
        p.bands.saveBandEdit(edited, original: band);
    Future<void> editSong(_Phone p, Song edited) =>
        p.songs.saveSongEdit(edited, original: song, bandId: bandId);
    Future<void> editSetlist(_Phone p, Setlist edited) =>
        p.setlists.saveSetlistEdit(edited, original: setlist);
    Future<void> editRehearsal(_Phone p, Rehearsal edited) =>
        p.rehearsals.saveRehearsalEdit(edited, original: rehearsal);

    cases = [
      (
        name: 'band',
        path: 'bands/$bandId',
        changeText: (p) => editBand(p, band.copyWith(description: 'First')),
        changeSameText: (p) =>
            editBand(p, band.copyWith(description: 'Second')),
        changeOther: (p) => editBand(p, band.copyWith(name: 'Other')),
        text: 'description',
        other: 'name',
      ),
      (
        name: 'song',
        path: 'bands/$bandId/songs/song',
        changeText: (p) => editSong(p, song.copyWith(notes: 'First')),
        changeSameText: (p) => editSong(p, song.copyWith(notes: 'Second')),
        changeOther: (p) => editSong(p, song.copyWith(title: 'Other')),
        text: 'notes',
        other: 'title',
      ),
      (
        name: 'setlist',
        path: 'bands/$bandId/setlists/setlist',
        changeText: (p) =>
            editSetlist(p, setlist.copyWith(description: 'First')),
        changeSameText: (p) =>
            editSetlist(p, setlist.copyWith(description: 'Second')),
        changeOther: (p) => editSetlist(p, setlist.copyWith(name: 'Other')),
        text: 'description',
        other: 'name',
      ),
      (
        name: 'rehearsal',
        path: 'bands/$bandId/rehearsals/rehearsal',
        changeText: (p) => editRehearsal(p, rehearsal.copyWith(notes: 'First')),
        changeSameText: (p) =>
            editRehearsal(p, rehearsal.copyWith(notes: 'Second')),
        changeOther: (p) =>
            editRehearsal(p, rehearsal.copyWith(title: 'Other')),
        text: 'notes',
        other: 'title',
      ),
    ];
  });

  Future<Map<String, dynamic>> stored(String path) async =>
      (await two.firestore
              .doc(path)
              .get(const GetOptions(source: Source.server)))
          .data()!;

  test('one offline, one online, different fields: both stay', () async {
    for (final c in cases) {
      // The offline phone has the document, as after looking at it.
      await one.firestore.doc(c.path).get();
      await one.firestore.disableNetwork();
      // The app stops waiting after some seconds; the edit stays queued.
      final queued = c.changeText(one).then<void>((_) {}, onError: (_) {});
      await Future<void>.delayed(const Duration(seconds: 7));
      await c.changeOther(two);
      await one.firestore.enableNetwork();
      await one.firestore.waitForPendingWrites();
      await queued;

      final now = await stored(c.path);
      expect(now[c.text], 'First', reason: c.name);
      expect(now[c.other], 'Other', reason: c.name);
      expect(now['rev'], 2, reason: c.name);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the same field: the late one is refused', () async {
    for (final c in cases) {
      await c.changeText(one);
      await expectLater(
        c.changeSameText(two),
        throwsA(isA<EditClash>()),
        reason: c.name,
      );
      expect((await stored(c.path))[c.text], 'First', reason: c.name);
    }
  }, timeout: const Timeout(Duration(minutes: 2)));
}
