import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/live_session.dart';
import '../models/live_transport.dart';

class LiveSessionRepository {
  LiveSessionRepository(this._db);

  final FirebaseFirestore _db;

  Future<String> create({
    required String hostUid,
    required LiveSong song,
    required LiveTransport transport,
    LiveSetlist? setlist,
    String hostName = '',
    String? bandId,
  }) async {
    final doc = _db.collection('liveSessions').doc();
    final now = DateTime.now();
    await doc.set({
      'hostUid': hostUid,
      'status': 'live',
      'song': song.toJson(),
      'transport': transport.toJson(),
      if (setlist != null) 'setlist': setlist.toJson(),
      if (hostName.isNotEmpty) 'hostName': hostName,
      // Lets the host's band mates find a one-song session in "Live now".
      if (bandId != null && bandId.isNotEmpty) 'bandId': bandId,
      'createdAt': FieldValue.serverTimestamp(),
      'heartbeatAt': FieldValue.serverTimestamp(),
      'expiresAt': Timestamp.fromDate(now.add(const Duration(hours: 24))),
    });
    return doc.id;
  }

  Future<void> updateTransport(String id, LiveTransport t) =>
      _db.collection('liveSessions').doc(id).update({'transport': t.toJson()});

  Future<void> changeSong(
    String id, {
    required LiveSong song,
    required int? index,
    required LiveTransport transport,
  }) => _db.collection('liveSessions').doc(id).update({
    'song': song.toJson(),
    'setlist.index': ?index,
    'transport': transport.toJson(),
  });

  /// Tags a running session with a band, so band mates see it in "Live now".
  Future<void> setBand(String id, String bandId) =>
      _db.collection('liveSessions').doc(id).update({'bandId': bandId});

  /// Tells followers the host is still there; see [LiveSession.hostGone].
  Future<void> heartbeat(String id) => _db
      .collection('liveSessions')
      .doc(id)
      .update({'heartbeatAt': FieldValue.serverTimestamp()});

  Future<void> end(String id) =>
      _db.collection('liveSessions').doc(id).update({'status': 'ended'});

  Stream<LiveSession?> watch(String id) => _db
      .collection('liveSessions')
      .doc(id)
      .snapshots()
      .map(
        (snapshot) => snapshot.exists
            ? LiveSession.fromJson(snapshot.id, snapshot.data()!)
            : null,
      );

  /// The host's own part in a jam, kept on the session doc it already owns.
  Future<void> setHostRole(String id, String role) =>
      _db.collection('liveSessions').doc(id).update({'hostRole': role});

  CollectionReference<Map<String, dynamic>> _players(String id) =>
      _db.collection('liveSessions').doc(id).collection('players');

  /// Adds or refreshes a follower on the jam roster.
  Future<void> setPlayer(
    String id, {
    required String uid,
    required String name,
    required String role,
  }) => _players(id).doc(uid).set({
    'name': name,
    'role': role,
    'updatedAt': FieldValue.serverTimestamp(),
  });

  Future<void> removePlayer(String id, String uid) =>
      _players(id).doc(uid).delete();

  Stream<List<LivePlayer>> watchPlayers(String id) => _players(id)
      .snapshots()
      .map(
        (snapshot) => [
          for (final doc in snapshot.docs)
            LivePlayer.fromJson(doc.id, doc.data()),
        ],
      );
}
