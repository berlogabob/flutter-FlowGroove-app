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
  }) async {
    final doc = _db.collection('liveSessions').doc();
    final now = DateTime.now();
    await doc.set({
      'hostUid': hostUid,
      'status': 'live',
      'song': song.toJson(),
      'transport': transport.toJson(),
      if (setlist != null) 'setlist': setlist.toJson(),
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
}
