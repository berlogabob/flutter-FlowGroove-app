import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../models/api_error.dart';
import '../models/band.dart';
import 'band_repository.dart';
import 'doc_patch.dart';
import 'firestore_timeout.dart';

/// Firestore implementation of [BandRepository].
///
/// Handles all band-related data operations with Firestore,
/// including personal band references and global band data.
class FirestoreBandRepository implements BandRepository {
  FirestoreBandRepository({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;

  /// Helper method to check if user is authenticated.
  void _requireAuth() {
    if (_auth.currentUser == null) {
      throw ApiError.auth(
        message: 'Authentication required. Please sign in to continue.',
      );
    }
  }

  /// Helper method to get current user UID.
  String get _currentUserId {
    final user = _auth.currentUser;
    if (user == null) {
      throw ApiError.auth(
        message: 'Authentication required. Please sign in to continue.',
      );
    }
    return user.uid;
  }

  @override
  Future<void> saveBand(Band band, {String? uid}) async {
    try {
      final userId = uid ?? _currentUserId;
      await withFirestoreTimeout(
        'saveBand ${band.id}',
        () => _firestore
            .collection('users')
            .doc(userId)
            .collection('bands')
            .doc(band.id)
            .set(band.toJson(), SetOptions(merge: true)),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to save this band.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> deleteBand(String bandId, {String? uid}) async {
    try {
      final userId = uid ?? _currentUserId;
      await withFirestoreTimeout(
        'deleteBand $bandId',
        () => _firestore
            .collection('users')
            .doc(userId)
            .collection('bands')
            .doc(bandId)
            .delete(),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to delete this band.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Stream<List<Band>> watchBands(String uid) {
    try {
      // Watch the GLOBAL band documents directly via the derived memberUids
      // array. This makes the stream reactive to member/role changes inside a
      // band (joins, leaves, role edits) in real time — the previous approach
      // watched only the user's band-reference list and did a one-shot get()
      // per band, so changes to the band itself (e.g. a new member) never
      // propagated until the screen was rebuilt. It is also a single realtime
      // query instead of N serial reads.
      return _firestore
          .collection('bands')
          .where('memberUids', arrayContains: uid)
          .snapshots()
          .map((snapshot) {
            final bands = <Band>[];
            for (final doc in snapshot.docs) {
              try {
                bands.add(Band.fromJson({...doc.data(), 'id': doc.id}));
              } catch (e) {
                debugPrint('❌ Failed to parse band ${doc.id}: $e');
              }
            }
            return bands;
          })
          .handleError((Object error, StackTrace stackTrace) {
            throw ApiError.fromException(error, stackTrace: stackTrace);
          });
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> saveBandToGlobal(Band band) async {
    try {
      _requireAuth();
      await withFirestoreTimeout(
        'saveBandToGlobal ${band.id}',
        () => _firestore
            .collection('bands')
            .doc(band.id)
            .set(band.toJson(), SetOptions(merge: true)),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to modify this band.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> saveBandEdit(
    Band edited, {
    required Band original,
    String? uid,
  }) async {
    Json editable(Band band) => {
      'name': band.name,
      'description': band.description,
      'photoURL': band.photoURL,
      'tags': band.tags,
      'inviteCode': band.inviteCode,
    };
    final before = editable(original);
    final after = editable(edited);
    final changed = changedFields(before, after);
    if (changed.isEmpty) return;
    try {
      _requireAuth();
      final userId = uid ?? _currentUserId;
      await withFirestoreTimeout('saveBandEdit ${edited.id}', () async {
        await savePatch(
          doc: _firestore.collection('bands').doc(edited.id),
          account: _currentUserId,
          changes: (current) => {
            ...changed,
            if (current != null && changed.containsKey('tags'))
              'tags': mergeNames(original.tags, edited.tags, [
                ...?(current['tags'] as List?)?.cast<String>(),
              ]),
          },
          ask: AskAboutTexts(
            const {'name': 'name', 'description': 'description'},
            before: before,
            after: after,
          ),
        );
        // The user's own reference to the band has a copy of these.
        await _firestore
            .collection('users')
            .doc(userId)
            .collection('bands')
            .doc(edited.id)
            .set(changed, SetOptions(merge: true));
      });
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to modify this band.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  /// DO NOT USE from the client: band documents are members-only, so this
  /// query is denied for exactly the case it exists for — a band you are not
  /// in yet. Use `BandFunctionService.getBandInviteInfo`, which returns a
  /// deliberately public subset from a callable.
  Future<Band?> getBandByInviteCode(String code) async {
    try {
      _requireAuth();
      final snapshot = await withFirestoreTimeout(
        'getBandByInviteCode',
        () => _firestore
            .collection('bands')
            .where('inviteCode', isEqualTo: code)
            .limit(1)
            .get(),
      );

      if (snapshot.docs.isEmpty) return null;
      final doc = snapshot.docs.first;
      final data = doc.data();
      data['id'] = doc.id;
      return Band.fromJson(data);
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'not-found') {
        return null;
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  /// DO NOT USE from the client: band documents are members-only, so this
  /// query is denied. Invite-code uniqueness is the server's job (joinBand /
  /// getBandInviteInfo use the admin SDK).
  Future<bool> isInviteCodeTaken(String code) async {
    try {
      _requireAuth();
      final snapshot = await withFirestoreTimeout(
        'isInviteCodeTaken',
        () => _firestore
            .collection('bands')
            .where('inviteCode', isEqualTo: code)
            .limit(1)
            .get(),
      );
      return snapshot.docs.isNotEmpty;
    } on FirebaseException catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> addUserToBand(String bandId, {String? userId}) async {
    try {
      final uid = userId ?? _currentUserId;
      await withFirestoreTimeout(
        'addUserToBand $bandId',
        () => _firestore
            .collection('users')
            .doc(uid)
            .collection('bands')
            .doc(bandId)
            .set({'bandId': bandId, 'joinedAt': FieldValue.serverTimestamp()}),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to join this band.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> removeUserFromBand(String bandId, {String? userId}) async {
    try {
      final uid = userId ?? _currentUserId;
      await withFirestoreTimeout(
        'removeUserFromBand $bandId',
        () => _firestore
            .collection('users')
            .doc(uid)
            .collection('bands')
            .doc(bandId)
            .delete(),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to leave this band.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> saveBandBatch(Band band, {String? uid}) async {
    try {
      final userId = uid ?? _currentUserId;
      final data = band.toJson();
      final batch = _firestore.batch()
        ..set(
          _firestore.collection('bands').doc(band.id),
          data,
          SetOptions(merge: true),
        )
        ..set(
          _firestore
              .collection('users')
              .doc(userId)
              .collection('bands')
              .doc(band.id),
          data,
          SetOptions(merge: true),
        );
      await withFirestoreTimeout('saveBandBatch ${band.id}', batch.commit);
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to save this band.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }
}
