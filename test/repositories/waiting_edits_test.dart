// An edit waits on the phone, the app is closed, someone else saves, and the
// app starts again: nobody hears that the server refused the edit.

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/repositories/doc_patch.dart' show savePatch;
import 'package:flowgroove/repositories/firestore_rehearsal_repository.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/repositories/firestore_song_repository.dart';
import 'package:flowgroove/repositories/waiting_edits.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/two_phones.dart';

const _song = 'bands/b1/songs/s1';
const _setlist = 'bands/b1/setlists/l1';
const _rehearsal = 'bands/b1/rehearsals/r1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final day = DateTime(2026);
  final song = Song(
    id: 's1',
    title: 'Blue',
    artist: 'Us',
    bandId: 'b1',
    notes: 'Old',
    tags: const ['old'],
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
    items: const [
      SetlistItem(id: 'a', songId: 's1'),
      SetlistItem(id: 'b', songId: 's2'),
    ],
    createdAt: day,
    updatedAt: day,
  );
  final rehearsal = Rehearsal(
    id: 'r1',
    bandId: 'b1',
    createdBy: 'u1',
    title: 'Prep',
    candidateSlots: [
      for (final id in ['x', 'y'])
        CandidateSlot(id: id, startTime: day, endTime: day),
    ],
    createdAt: day,
    updatedAt: day,
  );

  late FakeServer server;
  late FakePhone anna;
  late FakePhone ben;
  late List<({String id, String what, String text})> handed;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    deviceNetwork('wifi');
    server = FakeServer()
      ..checksRevision = true
      ..put(_song, {...song.toJson(), 'rev': 1})
      ..put(_setlist, {...setlist.toJsonForSave(), 'rev': 1})
      ..put(_rehearsal, {...rehearsal.toJson(), 'rev': 1});
    anna = FakePhone(server);
    ben = FakePhone(server);
    handed = [];
  });

  Future<void> editSong(FakePhone phone, Song edited, {Song? original}) =>
      FirestoreSongRepository(
        firestore: phone,
        auth: signedIn(),
      ).saveSongEdit(edited, original: original ?? song, bandId: 'b1');
  Future<void> editSetlist(FakePhone phone, Setlist edited, {Setlist? was}) =>
      FirestoreSetlistRepository(
        firestore: phone,
        auth: signedIn(),
      ).saveSetlistEdit(edited, original: was ?? setlist);
  Future<void> editRehearsal(FakePhone phone, Rehearsal edited) =>
      FirestoreRehearsalRepository(
        firestore: phone,
        auth: signedIn(),
      ).saveRehearsalEdit(edited, original: rehearsal);

  Future<Set<String>> kept() async =>
      (await SharedPreferences.getInstance()).getKeys();

  Future<void> check({String account = 'u1', bool signedIn = true}) =>
      resendWaitingEdits(
        account: account,
        firestore: () => anna,
        signedIn: () => signedIn,
        handOver: ({required id, required what, required text}) async =>
            handed.add((id: id, what: what, text: text)),
      );

  /// Anna edits offline and closes the app; it starts again without network.
  Future<void> closeAfter(List<Future<void> Function()> edits) async {
    anna.online = false;
    for (final edit in edits) {
      unawaited(edit());
      await pumpEventQueue();
    }
    anna = anna.restarted();
    WaitingEdit.restart();
  }

  Future<void> start() async {
    anna.reconnect();
    await check();
    await pumpEventQueue();
    expect(await kept(), isEmpty);
  }

  Json stored(String path) => server.docs[path]!;
  List<String> ids(String path, String field) => [
    for (final entry in stored(path)[field] as List) '${(entry as Json)['id']}',
  ];

  test('answered while the app runs: nothing is kept', () async {
    anna.online = false;
    final save = editSong(anna, song.copyWith(notes: 'Mine'));
    await pumpEventQueue();
    expect(await kept(), hasLength(1));
    await check();
    expect(await kept(), hasLength(1), reason: 'still waiting');
    anna.reconnect();
    await save;
    await pumpEventQueue();
    expect(await kept(), isEmpty);
  });

  test('taken by the server: dropped, also several of one text', () async {
    await closeAfter([
      () => editSong(anna, song.copyWith(notes: 'First')),
      () => editSong(anna, song.copyWith(notes: 'Second')),
    ]);
    anna.reconnect();
    final rev = stored(_song)['rev'];
    await start();
    expect(stored(_song)['notes'], 'Second');
    expect(stored(_song)['rev'], rev);
    expect(handed, isEmpty);
  });

  test('refused, but nobody else touched it: made again', () async {
    await closeAfter([
      () => editSong(anna, song.copyWith(notes: 'First', tags: const [])),
      () => editSong(
        anna,
        song.copyWith(notes: 'Second'),
        original: song.copyWith(notes: 'First'),
      ),
    ]);
    await editSong(ben, song.copyWith(ourKey: 'Am'));
    await start();
    expect(stored(_song)['notes'], 'Second');
    expect(stored(_song)['tags'], isEmpty);
    expect(stored(_song)['ourKey'], 'Am');
    expect(handed, isEmpty);
  });

  test('the same text: theirs stays, mine is handed over', () async {
    await closeAfter([
      () => editSong(anna, song.copyWith(notes: 'Mine', ourKey: 'D')),
    ]);
    await editSong(ben, song.copyWith(notes: 'His'));
    await start();
    expect(stored(_song)['notes'], 'His');
    expect(stored(_song)['ourKey'], 'D');
    expect(handed.single.what, 'Song "Blue"');
    expect(handed.single.text, 'notes: Mine');
  });

  test('lists are joined', () async {
    Setlist plus(String id) => setlist.copyWith(
      items: [
        ...setlist.items,
        SetlistItem(id: id, songId: 'song-$id'),
      ],
    );
    await closeAfter([
      () => editSetlist(anna, plus('mine')),
      () => editSong(anna, song.copyWith(tags: const ['old', 'mine'])),
    ]);
    await editSetlist(ben, plus('his'));
    await editSong(ben, song.copyWith(tags: const ['old', 'his']));
    await start();
    expect(ids(_setlist, 'items').toSet(), {'a', 'b', 'mine', 'his'});
    expect((stored(_setlist)['songIds'] as List).toSet(), {
      's1',
      's2',
      'song-mine',
      'song-his',
    });
    expect(stored(_song)['tags'], ['old', 'his', 'mine']);
    expect(handed, isEmpty);
  });

  test('a list with the same words changed, or a part taken away', () async {
    Song words(String text) => song.copyWith(
      sections: [
        song.sections.first.copyWith(notes: text),
        song.sections.last,
      ],
    );
    await closeAfter([() => editSong(anna, words('Mine'))]);
    await editSong(ben, words('His'));
    await start();
    expect(((stored(_song)['sections'] as List).first as Json)['notes'], 'His');
    expect(handed.single.text, contains('Mine'));

    handed.clear();
    final now = Song.fromJson(stored(_song));
    await closeAfter([
      () => editSong(
        anna,
        now.copyWith(sections: [now.sections.last]),
        original: now,
      ),
    ]);
    await editSong(
      ben..sync(),
      now.copyWith(
        sections: [
          now.sections.first.copyWith(notes: 'New'),
          now.sections.last,
        ],
      ),
      original: now,
    );
    await start();
    expect(ids(_song, 'sections'), ['v', 'c']);
    expect(handed, hasLength(1));
  });

  test('a time confirmed meanwhile is not taken away', () async {
    await closeAfter([
      () => editRehearsal(
        anna,
        rehearsal.copyWith(candidateSlots: [rehearsal.candidateSlots.last]),
      ),
    ]);
    await editRehearsal(
      ben,
      rehearsal.copyWith(status: 'confirmed', confirmedSlotId: 'x'),
    );
    await start();
    expect(ids(_rehearsal, 'candidateSlots'), ['x', 'y']);
    expect(handed, hasLength(1));
  });

  test('a song linked to the catalog, with its history', () async {
    const path = 'bands/b1/songs/s2';
    server.put(
      'canonical_songs/c1',
      CanonicalSong(
        id: 'c1',
        title: 'Blue',
        artist: 'Us',
        baseKey: 'C',
        baseBpm: 100,
      ).toJson(),
    );
    final linked = song.copyWith(id: 's2', canonicalSongId: 'c1', ourKey: 'D');
    anna.sync();
    await FirestoreSongRepository(
      firestore: anna,
      auth: signedIn(),
    ).saveBandSong(linked, 'b1');
    anna.sync();
    ben.sync();
    await closeAfter([
      () => FirestoreSongRepository(firestore: anna, auth: signedIn())
          .updateSongFields(
            's2',
            fields: {'ourKey': 'C'},
            addTags: ['live'],
            bandId: 'b1',
          )
          .then((_) {}),
      () => editSong(anna, linked.copyWith(notes: 'Mine'), original: linked),
    ]);
    await editSong(
      ben,
      linked.copyWith(notes: 'His', tags: const ['old', 'his']),
      original: linked,
    );
    await start();
    final materialized = stored(path)['materialized'] as Json;
    final delta = stored(path)['delta'] as Json;
    expect(materialized['notes'], 'His');
    expect(delta['notes'], 'His');
    expect(materialized['ourKey'], 'C');
    expect(materialized['tags'], ['old', 'his', 'live']);
    expect(delta['tags'], ['old', 'his', 'live']);
    expect(
      server.docs,
      contains('$path/commits/${stored(path)['latestCommitId']}'),
    );
    expect(handed.single.text, 'notes: Mine');
  });

  test('deleted meanwhile: everything is handed over', () async {
    await closeAfter([
      () => editSong(anna, song.copyWith(notes: 'Mine', ourKey: 'D')),
    ]);
    server.docs.remove(_song);
    await start();
    expect(server.docs, isNot(contains(_song)));
    expect(handed.single.text, 'our key: D\nnotes: Mine');
  });

  test('no longer in the band: everything is handed over', () async {
    await closeAfter([
      () => editSetlist(anna, setlist.copyWith(name: 'My gig')),
    ]);
    await editSetlist(ben, setlist.copyWith(description: 'His'));
    anna.readsRefused = true;
    await start();
    expect(stored(_setlist)['name'], 'Gig');
    expect(handed.single.text, 'name: My gig');
  });

  test('without a connection it is kept for later', () async {
    await closeAfter([() => editSong(anna, song.copyWith(notes: 'Mine'))]);
    var ended = false;
    check().whenComplete(() => ended = true).ignore();
    await pumpEventQueue();
    expect(ended, isFalse);
    await editSong(ben, song.copyWith(ourKey: 'Am'));
    // The queue was answered, then the connection went again.
    anna
      ..reconnect()
      ..online = false;
    await expectLater(check(), throwsA(isA<FirebaseException>()));
    expect(await kept(), hasLength(1));
    await start();
    expect(stored(_song)['notes'], 'Mine');
  });

  test('another account, or signed out: nothing is sent', () async {
    await closeAfter([() => editSong(anna, song.copyWith(notes: 'Mine'))]);
    await editSong(ben, song.copyWith(ourKey: 'Am'));
    anna.reconnect();
    await check(account: 'u2');
    await check(signedIn: false);
    expect(stored(_song)['notes'], 'Old');
    expect(await kept(), hasLength(1));
    await start();
    expect(stored(_song)['notes'], 'Mine');
  });

  test('times survive; a value JSON does not know is handed over', () async {
    const path = 'things/t1';
    final was = Timestamp(5, 7);
    final now = Timestamp(9, 7);
    // The fake server stores plain JSON, so the documents are set by hand.
    final phone = _RawPhone({'at': was, 'where': const GeoPoint(1, 2)});
    unawaited(
      savePatch(
        doc: phone.doc(path),
        account: 'u1',
        changes: (_) => {'at': now, 'where': const GeoPoint(3, 4)},
      ),
    );
    await pumpEventQueue();
    WaitingEdit.restart();
    phone.queued = false;
    await resendWaitingEdits(
      account: 'u1',
      firestore: () => phone,
      signedIn: () => true,
      handOver: ({required id, required what, required text}) async =>
          handed.add((id: id, what: what, text: text)),
    );
    expect(phone.written, containsPair('at', now));
    expect(handed.single.text, startsWith('where: '));
  });
}

/// One document with values that are not plain JSON.
class _RawPhone extends Fake implements FirebaseFirestore {
  _RawPhone(this.data);

  final Json data;
  Json written = {};
  bool queued = true;

  @override
  DocumentReference<Json> doc(String documentPath) =>
      _RawDocument(this, documentPath);

  @override
  Future<void> waitForPendingWrites() async {}

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => transactionHandler(_RawTransaction(this));
}

// ignore: subtype_of_sealed_class
class _RawDocument extends Fake implements DocumentReference<Json> {
  _RawDocument(this.firestore, this.path);

  @override
  final _RawPhone firestore;
  @override
  final String path;

  @override
  Future<DocumentSnapshot<Json>> get([GetOptions? options]) async =>
      _RawSnapshot({
        ...firestore.data,
        if (options?.source == Source.cache) ...firestore.written,
      }, waiting: firestore.queued);

  @override
  Future<void> update(Map<Object, Object?> data) {
    firestore.written = {...data.cast<String, dynamic>()};
    return Completer<void>().future;
  }
}

class _RawTransaction extends Fake implements Transaction {
  _RawTransaction(this.phone);

  final _RawPhone phone;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async => _RawSnapshot(phone.data) as DocumentSnapshot<T>;

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    phone.written = data.cast<String, dynamic>();
    return this;
  }
}

// ignore: subtype_of_sealed_class
class _RawSnapshot extends Fake implements DocumentSnapshot<Json> {
  _RawSnapshot(this._data, {this.waiting = false});

  final Json _data;
  final bool waiting;

  @override
  bool get exists => true;
  @override
  Json data() => _data;
  @override
  SnapshotMetadata get metadata => _RawMetadata(waiting);
}

class _RawMetadata extends Fake implements SnapshotMetadata {
  _RawMetadata(this.hasPendingWrites);

  @override
  final bool hasPendingWrites;
}
