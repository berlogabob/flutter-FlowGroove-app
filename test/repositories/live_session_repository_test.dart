import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/repositories/firestore_timeout.dart';
import 'package:flowgroove/repositories/live_session_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/two_phones.dart';

const _transport = LiveTransport(
  playing: true,
  bpm: 120,
  beatsPerBar: 4,
  anchorBar: 0,
  anchorServerMs: 1000,
);
const _song = LiveSong(
  title: 'Song',
  artist: '',
  bpm: 120,
  beatsPerBar: 4,
  sections: [],
  spans: [],
);

/// Plays the given documents, one snapshot after the other.
// ignore: subtype_of_sealed_class
class _Snapshots extends Fake implements FirebaseFirestore {
  _Snapshots({this.session = const [], this.players = const {}});

  final List<Map<String, dynamic>> session;
  final Map<String, Map<String, dynamic>> players;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _Collection(this);
}

// ignore: subtype_of_sealed_class
class _Collection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _Collection(this.db);
  final _Snapshots db;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _Doc(db);

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) => Stream.value(_Query(db.players));
}

// ignore: subtype_of_sealed_class
class _Doc extends Fake implements DocumentReference<Map<String, dynamic>> {
  _Doc(this.db);
  final _Snapshots db;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _Collection(db);

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) => Stream.fromIterable([for (final data in db.session) _Snap('s', data)]);
}

// ignore: subtype_of_sealed_class
class _Query extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  _Query(this.players);
  final Map<String, Map<String, dynamic>> players;

  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => [
    for (final MapEntry(:key, :value) in players.entries) _Snap(key, value),
  ];
}

// ignore: subtype_of_sealed_class
class _Snap extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _Snap(this.id, this._data);
  @override
  final String id;
  final Map<String, dynamic> _data;
  @override
  bool get exists => true;
  @override
  Map<String, dynamic> data() => _data;
}

void main() {
  testWidgets('going live without network ends with an error, not never', (
    tester,
  ) async {
    final server = FakeServer();
    final phone = FakePhone(server)..online = false;
    Object? error;
    unawaited(
      LiveSessionRepository(phone)
          .create(hostUid: 'host', song: _song, transport: _transport)
          .then<void>((_) {}, onError: (Object e) => error = e),
    );
    await tester.pump(firestoreTimeout + const Duration(seconds: 1));
    expect(error, isA<WriteStillWaiting>());
    // Back online no session is left that nobody hosts.
    expect(phone.local, isEmpty);
  });

  testWidgets('every other write stops waiting too', (tester) async {
    final phone = FakePhone(FakeServer())..online = false;
    final repository = LiveSessionRepository(phone);
    final errors = <Object>[];
    for (final write in [
      () => repository.updateTransport('s', _transport),
      () => repository.changeSong(
        's',
        song: _song,
        index: 1,
        transport: _transport,
      ),
      () => repository.setBand('s', 'b'),
      () => repository.heartbeat('s'),
      () => repository.end('s'),
      () => repository.setHostRole('s', 'Keys'),
      () => repository.setPlayer('s', uid: 'u', name: 'N', role: 'Bass'),
      () => repository.removePlayer('s', 'u'),
    ]) {
      unawaited(write().then((_) {}, onError: errors.add));
    }
    await tester.pump(firestoreTimeout + const Duration(seconds: 1));
    expect(errors, hasLength(8));
  });

  test('one wrong player leaves the others on the roster', () async {
    final players = await LiveSessionRepository(
      _Snapshots(
        players: {
          'a': {'name': 'Amy', 'role': 'Drums'},
          'b': {'name': 7, 'role': 'Bass'},
          'c': {'name': 'Cy', 'role': 'Keys'},
        },
      ),
    ).watchPlayers('s').first;
    expect(players.map((p) => p.name), ['Amy', 'Cy']);
  });

  test('a state that cannot be read leaves the last one standing', () async {
    final good = {
      'hostUid': 'host',
      'status': 'live',
      'song': _song.toJson(),
      'transport': _transport.toJson(),
    };
    final seen = await LiveSessionRepository(
      _Snapshots(
        session: [
          good,
          {...good, 'transport': 'fast'},
          {...good, 'status': 'ended'},
        ],
      ),
    ).watch('s').toList();
    expect(seen.map((s) => s?.status), ['live', 'live', 'ended']);
  });
}
