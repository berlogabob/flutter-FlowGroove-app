import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import '../models/live_session.dart';
import '../models/live_transport.dart';
import 'firestore_timeout.dart';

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
    final data = {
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
    };
    try {
      await withFirestoreTimeout('live session create', () => doc.set(data));
    } on WriteStillWaiting {
      // Nobody hosts it any more when it gets there.
      doc.delete().ignore();
      rethrow;
    }
    return doc.id;
  }

  Future<void> _update(String id, String label, Map<Object, Object?> data) =>
      withFirestoreTimeout(
        'live session $label',
        () => _db.collection('liveSessions').doc(id).update(data),
      );

  Future<void> updateTransport(String id, LiveTransport t) =>
      _update(id, 'transport', {'transport': t.toJson()});

  Future<void> changeSong(
    String id, {
    required LiveSong song,
    required int? index,
    required LiveTransport transport,
  }) => _update(id, 'song', {
    'song': song.toJson(),
    'setlist.index': ?index,
    'transport': transport.toJson(),
  });

  /// Tags a running session with a band, so band mates see it in "Live now".
  Future<void> setBand(String id, String bandId) =>
      _update(id, 'band', {'bandId': bandId});

  /// Tells followers the host is still there; see [LiveSession.hostGone].
  Future<void> heartbeat(String id) =>
      _update(id, 'heartbeat', {'heartbeatAt': FieldValue.serverTimestamp()});

  Future<void> end(String id) => _update(id, 'end', {'status': 'ended'});

  /// A state that does not parse is passed over: the last good one stays.
  /// Without a good one it is an error.
  Stream<LiveSession?> watch(String id) {
    LiveSession? last;
    return _db.collection('liveSessions').doc(id).snapshots().map((snapshot) {
      if (!snapshot.exists) return last = null;
      try {
        return last = LiveSession.fromJson(snapshot.id, snapshot.data()!);
      } catch (error) {
        if (last == null) rethrow;
        debugPrint('Unable to read live session: $error');
        return last;
      }
    });
  }

  /// The host's own part in a jam, kept on the session doc it already owns.
  Future<void> setHostRole(String id, String role) =>
      _update(id, 'role', {'hostRole': role});

  CollectionReference<Map<String, dynamic>> _players(String id) =>
      _db.collection('liveSessions').doc(id).collection('players');

  /// Adds or refreshes a follower on the jam roster.
  Future<void> setPlayer(
    String id, {
    required String uid,
    required String name,
    required String role,
  }) => withFirestoreTimeout(
    'live player',
    () => _players(id).doc(uid).set({
      'name': name,
      'role': role,
      'updatedAt': FieldValue.serverTimestamp(),
    }),
  );

  Future<void> removePlayer(String id, String uid) =>
      withFirestoreTimeout('live player', _players(id).doc(uid).delete);

  /// Everyone writes their own entry; one that does not parse is left out.
  Stream<List<LivePlayer>> watchPlayers(String id) =>
      _players(id)
          .snapshots()
          .map((snapshot) => [for (final doc in snapshot.docs) ?_player(doc)]);

  static LivePlayer? _player(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    try {
      return LivePlayer.fromJson(doc.id, doc.data());
    } catch (error) {
      debugPrint('Unable to read live player: $error');
      return null;
    }
  }
}
