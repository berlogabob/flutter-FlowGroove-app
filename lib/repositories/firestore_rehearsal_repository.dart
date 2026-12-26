import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../models/api_error.dart';
import '../models/rehearsal.dart';
import 'doc_patch.dart';
import 'rehearsal_repository.dart';

class FirestoreRehearsalRepository implements RehearsalRepository {
  FirestoreRehearsalRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance;

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  void _requireAuth() {
    if (_auth.currentUser == null) {
      throw ApiError.auth(message: 'Authentication required');
    }
  }

  CollectionReference<Map<String, dynamic>> _col(String bandId) =>
      _firestore.collection('bands').doc(bandId).collection('rehearsals');

  @override
  Stream<List<Rehearsal>> watchRehearsals(String bandId) {
    return _col(bandId)
        .snapshots()
        .map((snap) {
          return snap.docs
              .map((doc) {
                try {
                  return Rehearsal.fromJson({...doc.data(), 'id': doc.id});
                } catch (e) {
                  debugPrint('❌ Failed to parse rehearsal ${doc.id}: $e');
                  return null;
                }
              })
              .whereType<Rehearsal>()
              .toList();
        })
        .handleError((Object error, StackTrace stackTrace) {
          debugPrint('❌ watchRehearsals stream error: $error');
          throw ApiError.fromException(error, stackTrace: stackTrace);
        });
  }

  @override
  Stream<Rehearsal?> watchRehearsal(String bandId, String rehearsalId) {
    return _col(bandId)
        .doc(rehearsalId)
        .snapshots()
        .map((doc) {
          if (!doc.exists) return null;
          return Rehearsal.fromJson({...doc.data()!, 'id': doc.id});
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw ApiError.fromException(error, stackTrace: stackTrace);
        });
  }

  @override
  Stream<Map<String, RehearsalVote>> watchVotes(
    String bandId,
    String rehearsalId,
  ) {
    return _col(bandId)
        .doc(rehearsalId)
        .collection('votes')
        .snapshots()
        .map((snap) {
          final votes = <String, RehearsalVote>{};
          for (final doc in snap.docs) {
            try {
              votes[doc.id] = RehearsalVote.fromJson({
                ...doc.data(),
                'uid': doc.id,
              });
            } catch (e) {
              debugPrint('❌ Failed to parse vote ${doc.id}: $e');
            }
          }
          return votes;
        })
        .handleError((Object error, StackTrace stackTrace) {
          throw ApiError.fromException(error, stackTrace: stackTrace);
        });
  }

  @override
  Future<void> saveRehearsal(Rehearsal rehearsal) async {
    try {
      _requireAuth();
      await _col(rehearsal.bandId)
          .doc(rehearsal.id)
          .set(rehearsal.toJson(), SetOptions(merge: true));
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<Set<String>> saveRehearsalEdit(
    Rehearsal edited, {
    required Rehearsal original,
  }) async {
    final before = original.toJson();
    final after = edited.toJson();
    var clashes = const <String>{};

    Map<String, Object?> changes(Json? current) {
      final fields = changedFields(before, after)
        ..['updatedAt'] = after['updatedAt'];
      if (current == null) return fields;
      clashes = {
        for (final MapEntry(:key, value: word) in _fieldWords.entries)
          if (bothChanged(before[key], after[key], current[key])) word,
      };
      final latest = Rehearsal.fromJson({...current, 'id': edited.id});
      if (fields.containsKey('candidateSlots')) {
        // A time someone just confirmed cannot be taken away unseen: for this
        // edit it was not there to be removed.
        final confirmed = latest.confirmedSlotId == original.confirmedSlotId
            ? null
            : latest.confirmedSlotId;
        final kept = edited.candidateSlots.every((s) => s.id != confirmed);
        fields['candidateSlots'] = mergeList(
          base: [
            for (final slot in _slots(original))
              if (!kept || slot['id'] != confirmed) slot,
          ],
          ours: _slots(edited),
          theirs: _slots(latest),
          idOf: (slot) => '${slot['id']}',
        );
      }
      if (fields.containsKey('requiredMemberUids') ||
          fields.containsKey('optionalMemberUids')) {
        final wasRequired = original.requiredMemberUids;
        final wasOptional = original.optionalMemberUids;
        final nowRequired = edited.requiredMemberUids;
        final nowOptional = edited.optionalMemberUids;
        // Someone this edit moved to one list is not left in the other.
        fields['requiredMemberUids'] = mergeNames(
          wasRequired,
          nowRequired,
          latest.requiredMemberUids,
        )..removeWhere((u) => _added(u, wasOptional, nowOptional));
        fields['optionalMemberUids'] = mergeNames(
          wasOptional,
          nowOptional,
          latest.optionalMemberUids,
        )..removeWhere((u) => _added(u, wasRequired, nowRequired));
      }
      return fields;
    }

    try {
      _requireAuth();
      await savePatch(
        doc: _col(edited.bandId).doc(edited.id),
        account: _auth.currentUser?.uid,
        changes: changes,
        ask: AskAboutTexts(_textWords, before: before, after: after),
        restore: after,
      );
      return clashes;
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  static List<Map<String, dynamic>> _slots(Rehearsal r) => [
    for (final slot in r.candidateSlots) slot.toJson(),
  ];

  static bool _added(String uid, List<String> was, List<String> now) =>
      now.contains(uid) && !was.contains(uid);

  static const _textWords = {
    'title': 'title',
    'location': 'location',
    'notes': 'notes',
  };

  // Times and members are merged one by one, so they cannot clash.
  static const _fieldWords = {
    ..._textWords,
    'setlistId': 'setlist',
    'venueType': 'venue',
    'status': 'status',
    'confirmedSlotId': 'confirmed time',
    'responseDeadline': 'deadline',
  };

  @override
  Future<void> deleteRehearsal(String bandId, String rehearsalId) async {
    try {
      _requireAuth();
      await _col(bandId).doc(rehearsalId).delete();
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> saveVote(
    String bandId,
    String rehearsalId,
    RehearsalVote vote,
  ) async {
    try {
      _requireAuth();
      await _col(bandId)
          .doc(rehearsalId)
          .collection('votes')
          .doc(vote.uid)
          .set(vote.toJson(), SetOptions(merge: true));
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }
}
