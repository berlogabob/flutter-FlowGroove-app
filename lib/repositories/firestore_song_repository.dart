import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/api_error.dart';
import '../models/canonical_song.dart';
import '../models/library_song.dart';
import '../models/song.dart';
import '../models/song_commit.dart';
import '../models/song_delta.dart';
import '../services/analytics_service.dart';
import '../utils/confirmed_write.dart';
import 'doc_patch.dart';
import 'firestore_timeout.dart';
import 'song_repository.dart';

/// How long to wait for the server's copy before a save goes on with the one
/// on this phone. Short: the save must be in the queue before the UI says so
/// (10 s, see `awaitServerAck`).
const _readDeadline = Duration(seconds: 2);

/// The song list shows the stored values when the catalog takes longer.
const _catalogDeadline = Duration(seconds: 10);

typedef _Json = Map<String, dynamic>;

/// Firestore implementation of [SongRepository].
///
/// Handles all song-related data operations with Firestore,
/// including personal songs and band songs.
class FirestoreSongRepository implements SongRepository {
  FirestoreSongRepository({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestore = firestore ?? FirebaseFirestore.instance,
      _auth = auth ?? FirebaseAuth.instance;
  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final Uuid _uuid = const Uuid();

  /// Session memo of canonical songs already fetched, so we don't re-read the
  /// same catalog records on every songs snapshot (they fire on any library
  /// change). ponytail: plain map, no TTL — canonical songs are read-mostly
  /// catalog records; a canonical edit won't reflect until app restart. Add
  /// invalidation here if that staleness ever matters.
  final Map<String, CanonicalSong> _canonicalCache = {};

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
  Future<void> saveSong(Song song, {String? uid}) async {
    try {
      final userId = uid ?? _currentUserId;
      if (song.canonicalSongId != null && song.canonicalSongId!.isNotEmpty) {
        await _saveLinkedSong(
          song: song,
          docRef: _userSongDoc(userId, song.id),
          ownerType: 'user',
          ownerId: userId,
          authorId: userId,
        );
        return;
      }

      await withFirestoreTimeout(
        'saveSong ${song.id}',
        () => _userSongDoc(
          userId,
          song.id,
        ).set(song.toJson(), SetOptions(merge: true)),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to save this song.',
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
  Future<void> deleteSong(String songId, {String? uid}) async {
    try {
      final userId = uid ?? _currentUserId;
      await _deleteSongDocument(
        docRef: _userSongDoc(userId, songId),
        authorId: userId,
      );
      unawaited(AnalyticsService.logSongDeleted(songId: songId));
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to delete this song.',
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
  Future<void> updateSong(Song song, {String? uid}) async {
    try {
      final userId = uid ?? _currentUserId;
      if (song.canonicalSongId != null && song.canonicalSongId!.isNotEmpty) {
        await _updateLinkedSong(
          song: song,
          docRef: _userSongDoc(userId, song.id),
          ownerType: 'user',
          ownerId: userId,
          authorId: userId,
        );
        return;
      }

      await withFirestoreTimeout(
        'updateSong ${song.id}',
        () => _userSongDoc(userId, song.id).update(song.toJson()),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to update this song.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      if (e.code == 'not-found') {
        throw ApiError.notFound(
          message: 'This song was not found in your collection.',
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
  Future<void> saveSongEdit(
    Song edited, {
    required Song original,
    String? uid,
    String? bandId,
  }) async {
    try {
      if (bandId != null) _requireAuth();
      final userId = bandId != null ? _currentUserId : uid ?? _currentUserId;
      final docRef = bandId != null
          ? _bandSongDoc(bandId, edited.id)
          : _userSongDoc(userId, edited.id);
      if ((edited.canonicalSongId ?? '').isNotEmpty) {
        await _updateLinkedSong(
          song: edited,
          original: original,
          docRef: docRef,
          ownerType: bandId != null ? 'band' : 'user',
          ownerId: bandId ?? userId,
          authorId: userId,
        );
        return;
      }

      final after = edited.copyWith(bandId: bandId ?? edited.bandId).toJson();
      await withFirestoreTimeout(
        'saveSongEdit ${edited.id}',
        () => savePatch(
          doc: docRef,
          account: _auth.currentUser?.uid,
          changes: (current) =>
              _songChanges(docRef, original.toJson(), after, current),
        ),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to update this song.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      throw ApiError.fromException(e, stackTrace: stackTrace);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  /// The fields that differ between [before] and [after], with lists joined
  /// with those in [current]. Refuses a text both sides changed: a song is also
  /// saved without a tap on Save, so nobody could be asked.
  static Json _songChanges(
    DocumentReference<Json> doc,
    Json before,
    Json after,
    Json? current,
  ) {
    final fields = changedFields(before, after)
      // Set by the save itself, for the copy it writes on.
      ..remove('latestCommitId')
      ..remove('libraryBaseRevision');
    if (current == null) return fields;
    // As the app reads it: old lists have entries without an id.
    final now = Song.fromJson(current).toJson();
    final clashes = <String>{
      for (final MapEntry(:key, value: word) in _songWords.entries)
        if (bothChanged(before[key], after[key], now[key]) &&
            !savedHere(doc, key, now[key]))
          word,
    };
    void listClash(String field) {
      if (!savedHere(doc, field, now[field])) clashes.add(field);
    }

    List<Json> join(String field, String Function(Json entry) idOf) =>
        mergeList(
          base: jsonList(before[field]),
          ours: jsonList(after[field]),
          theirs: jsonList(now[field]),
          idOf: idOf,
          onBothChanged: (_) => listClash(field),
        );
    if (fields.containsKey('sections')) {
      Map<Object?, Json> byId(Json song) => {
        for (final section in jsonList(song['sections']))
          section['id']: section,
      };
      final ours = byId(after);
      final theirs = byId(now);
      for (final MapEntry(key: id, value: was) in byId(before).entries) {
        // Words one side wrote in a section the other one took away.
        final left = ours[id] ?? theirs[id];
        final oneTookItAway = (ours[id] == null) != (theirs[id] == null);
        if (oneTookItAway && !jsonEquals(left, was)) listClash('sections');
      }
      fields['sections'] = join('sections', (s) => '${s['id']}');
    }
    if (fields.containsKey('links')) {
      fields['links'] = join('links', (l) => '${l['url']}');
    }
    if (fields.containsKey('tags')) {
      List<String> tags(Json song) => List<String>.from(song['tags'] as List);
      fields['tags'] = mergeNames(tags(before), tags(after), tags(now));
    }
    if (clashes.isNotEmpty) throw EditClash(clashes);
    // As this user left them, not as joined with someone else's.
    rememberSaved(doc, {for (final field in fields.keys) field: after[field]});
    return fields;
  }

  static const _songWords = {
    'title': 'title',
    'artist': 'artist',
    'notes': 'notes',
    'originalKey': 'original key',
    'originalBPM': 'original tempo',
    'ourKey': 'key',
    'ourBPM': 'tempo',
    'capo': 'capo',
    'spotifyUrl': 'Spotify link',
    'accentBeats': 'beat',
    'regularBeats': 'beat',
    'beatModes': 'beat',
  };

  @override
  Future<bool> updateSongFields(
    String songId, {
    Map<String, dynamic> fields = const {},
    List<String> addTags = const [],
    String? uid,
    String? bandId,
  }) async {
    final unknown = fields.keys.toSet().difference(SongDeltaField.allowed);
    if (unknown.isNotEmpty) {
      throw ArgumentError.value(unknown, 'fields', 'Not a song field');
    }
    try {
      if (bandId != null) _requireAuth();
      final userId = bandId != null ? _currentUserId : uid ?? _currentUserId;
      final docRef = bandId != null
          ? _bandSongDoc(bandId, songId)
          : _userSongDoc(userId, songId);

      final data = await _knownData(docRef);
      if (data == null) {
        throw ApiError.notFound(message: 'This song was not found.');
      }
      final Future<void> write;
      if (_isLinkedSongData(data)) {
        write = _updateLinkedSongFields(
          docRef: docRef,
          fields: fields,
          addTags: addTags,
          authorId: userId,
        );
      } else if ((data['canonicalSongId'] as String? ?? '').isNotEmpty) {
        // Linked by an old version, in a shape that is no longer accepted:
        // store it in the current one.
        final before = {...data, 'id': songId};
        write = _updateLinkedSong(
          song: Song.fromJson({
            ...before,
            ...fields,
            'tags': {...?data['tags'] as List?, ...addTags}.toList(),
          }),
          original: Song.fromJson(before),
          docRef: docRef,
          ownerType: bandId != null ? 'band' : 'user',
          ownerId: bandId ?? userId,
          authorId: userId,
        );
      } else {
        write = docRef.update({
          ...fields,
          if (addTags.isNotEmpty) 'tags': FieldValue.arrayUnion(addTags),
          'updatedAt': DateTime.now().toIso8601String(),
        });
      }
      return await awaitServerAck(write) == WriteAck.queued;
    } on FirebaseException catch (e, stackTrace) {
      throw switch (e.code) {
        'permission-denied' => ApiError.permission(
          message: 'You do not have permission to update this song.',
          exception: e,
          stackTrace: stackTrace,
        ),
        'not-found' => ApiError.notFound(
          message: 'This song was not found.',
          exception: e,
          stackTrace: stackTrace,
        ),
        'unavailable' => ApiError.network(
          message: 'No connection. Please try again when you are online.',
          exception: e,
          stackTrace: stackTrace,
        ),
        _ => ApiError.fromException(e, stackTrace: stackTrace),
      };
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> revertSongToCanonical(Song song, {String? uid}) async {
    try {
      final userId = uid ?? _currentUserId;
      await _revertLinkedSongToCanonical(
        song: song,
        docRef: _userSongDoc(userId, song.id),
        authorId: userId,
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to revert this song.',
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
  Stream<List<Song>> watchSongs(String uid) {
    try {
      return _firestore
          .collection('users')
          .doc(uid)
          .collection('songs')
          .snapshots()
          .asyncMap(_songsFromSnapshot)
          .handleError((Object error, StackTrace stackTrace) {
            throw ApiError.fromException(error, stackTrace: stackTrace);
          });
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> addSongToBand({
    required Song song,
    required String bandId,
    String? contributorId,
    String? contributorName,
  }) async {
    try {
      _requireAuth();
      final user = _auth.currentUser;
      if (user == null) {
        throw ApiError.auth(
          message: 'Authentication required. Please sign in to continue.',
        );
      }
      final uid = contributorId ?? user.uid;

      final bandSong = _copySongForBand(
        song: song,
        bandId: bandId,
        contributorId: uid,
        contributorName: contributorName ?? user.displayName,
      );

      await saveBandSong(bandSong, bandId);
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to add songs to this band.',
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
  Future<void> addSongToBandById(String songId, String bandId) async {
    try {
      _requireAuth();
      final user = _auth.currentUser;
      if (user == null) {
        throw ApiError.auth(
          message: 'Authentication required. Please sign in to continue.',
        );
      }

      final songDoc = await withFirestoreTimeout(
        'addSongToBandById $songId',
        () => _userSongDoc(user.uid, songId).get(),
      );

      if (!songDoc.exists) {
        throw const ApiError(
          type: ErrorType.notFound,
          message: 'Song not found',
        );
      }

      final song = await _songFromUserSongDocument(songDoc);
      final bandSong = _copySongForBand(
        song: song,
        bandId: bandId,
        contributorId: user.uid,
        contributorName: user.displayName,
      );

      await saveBandSong(bandSong, bandId);
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to add songs to this band.',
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
  Future<void> saveBandSong(Song song, String bandId) async {
    try {
      _requireAuth();
      if (song.canonicalSongId != null && song.canonicalSongId!.isNotEmpty) {
        await _saveLinkedSong(
          song: song,
          docRef: _bandSongDoc(bandId, song.id),
          ownerType: 'band',
          ownerId: bandId,
          authorId: _currentUserId,
        );
        return;
      }

      // Canonicalize the payload's bandId to the collection it lands in —
      // legacy Song objects can carry a null/stale bandId in toJson().
      await withFirestoreTimeout(
        'saveBandSong ${song.id}',
        () => _bandSongDoc(
          bandId,
          song.id,
        ).set(song.copyWith(bandId: bandId).toJson(), SetOptions(merge: true)),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to save this song to the band.',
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
  Stream<List<Song>> watchBandSongs(String bandId) {
    try {
      return _firestore
          .collection('bands')
          .doc(bandId)
          .collection('songs')
          .snapshots()
          .asyncMap((snapshot) => _songsFromSnapshot(snapshot, bandId: bandId))
          .handleError((Object error, StackTrace stackTrace) {
            throw ApiError.fromException(error, stackTrace: stackTrace);
          });
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<void> deleteBandSong(String bandId, String songId) async {
    try {
      _requireAuth();
      await _deleteSongDocument(
        docRef: _bandSongDoc(bandId, songId),
        authorId: _currentUserId,
      );
      unawaited(AnalyticsService.logSongDeleted(songId: songId));
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message:
              'You do not have permission to delete this song from the band.',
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
  Future<void> updateBandSong(Song song, String bandId) async {
    try {
      _requireAuth();
      if (song.canonicalSongId != null && song.canonicalSongId!.isNotEmpty) {
        await _updateLinkedSong(
          song: song,
          docRef: _bandSongDoc(bandId, song.id),
          ownerType: 'band',
          ownerId: bandId,
          authorId: _currentUserId,
        );
        return;
      }

      // Canonicalize the payload's bandId to the collection it lands in.
      await withFirestoreTimeout(
        'updateBandSong ${song.id}',
        () => _bandSongDoc(
          bandId,
          song.id,
        ).update(song.copyWith(bandId: bandId).toJson()),
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to update this song.',
          exception: e,
          stackTrace: stackTrace,
        );
      }
      if (e.code == 'not-found') {
        throw ApiError.notFound(
          message: 'This song was not found in the band.',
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
  Future<void> revertBandSongToCanonical(Song song, String bandId) async {
    try {
      _requireAuth();
      await _revertLinkedSongToCanonical(
        song: song,
        docRef: _bandSongDoc(bandId, song.id),
        authorId: _currentUserId,
      );
    } on FirebaseException catch (e, stackTrace) {
      if (e.code == 'permission-denied') {
        throw ApiError.permission(
          message: 'You do not have permission to revert this song.',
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
  Future<List<Song>> getSongs(String uid) async {
    try {
      final snapshot = await withFirestoreTimeout(
        'songs of $uid',
        () => _firestore.collection('users').doc(uid).collection('songs').get(),
      );

      return await _songsFromSnapshot(snapshot);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  @override
  Future<List<Song>> getBandSongs(String bandId) async {
    try {
      final snapshot = await withFirestoreTimeout(
        'songs of $bandId',
        () => _firestore
            .collection('bands')
            .doc(bandId)
            .collection('songs')
            .get(),
      );

      return await _songsFromSnapshot(snapshot, bandId: bandId);
    } catch (e, stackTrace) {
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  Future<List<Song>> _songsFromSnapshot(
    QuerySnapshot<Map<String, dynamic>> snapshot, {
    String? bandId,
  }) async {
    final entries = <_SongSnapshotEntry>[];
    final canonicalSongIds = <String>{};

    for (final doc in snapshot.docs) {
      try {
        final data = Map<String, dynamic>.from(doc.data());
        data['id'] ??= doc.id;

        if (_isLinkedSongData(data)) {
          final librarySong = LibrarySong.fromJson(data);
          if (!librarySong.isDeleted) {
            entries.add(_LinkedSongSnapshotEntry(doc.id, librarySong));
            canonicalSongIds.add(librarySong.canonicalSongId);
          }
        } else {
          entries.add(_LegacySongSnapshotEntry(Song.fromJson(data)));
        }
      } catch (e) {
        debugPrint('❌ Failed to parse song ${doc.id}: $e');
      }
    }

    final canonicalsById = await _getCanonicalSongsById(canonicalSongIds);
    final songs = <Song>[];

    for (final entry in entries) {
      try {
        switch (entry) {
          case _LegacySongSnapshotEntry(:final song):
            songs.add(song);
          case _LinkedSongSnapshotEntry(:final docId, :final librarySong):
            songs.add(
              _songFromLibrarySong(
                docId: docId,
                librarySong: librarySong,
                canonical: canonicalsById[librarySong.canonicalSongId],
                bandId: bandId,
              ),
            );
        }
      } catch (e) {
        debugPrint('❌ Failed to merge song snapshot entry: $e');
      }
    }

    return songs;
  }

  bool _isLinkedSongData(Map<String, dynamic> data) {
    return data['schemaVersion'] == LibrarySong.currentSchemaVersion &&
        data['canonicalSongId'] is String &&
        (data['canonicalSongId'] as String).isNotEmpty;
  }

  Song _songFromLibrarySong({
    required String docId,
    required LibrarySong librarySong,
    required CanonicalSong? canonical,
    String? bandId,
  }) {
    if (canonical == null) {
      debugPrint(
        '⚠️ Falling back to materialized song $docId; canonical ${librarySong.canonicalSongId} unavailable',
      );
      return librarySong.materialized.copyWith(
        libraryBaseRevision: librarySong.baseRevision,
        latestCommitId: librarySong.latestCommitId,
      );
    }

    final materialized = librarySong.materialized;
    return librarySong.delta
        .applyTo(
          canonical: canonical,
          librarySongId: librarySong.id.isNotEmpty ? librarySong.id : docId,
          bandId: materialized.bandId ?? bandId,
          createdAt: librarySong.createdAt,
          updatedAt: librarySong.updatedAt,
          originalOwnerId: materialized.originalOwnerId,
          originalSongId: materialized.originalSongId,
          contributedBy: materialized.contributedBy,
          isCopy: materialized.isCopy,
          contributedAt: materialized.contributedAt,
        )
        .copyWith(
          libraryBaseRevision: librarySong.baseRevision,
          latestCommitId: librarySong.latestCommitId,
        );
  }

  Future<Map<String, CanonicalSong>> _getCanonicalSongsById(
    Set<String> canonicalSongIds,
  ) async {
    final result = <String, CanonicalSong>{};
    final ids = <String>[];
    for (final id in canonicalSongIds) {
      if (id.isEmpty) continue;
      final cached = _canonicalCache[id];
      if (cached != null) {
        result[id] = cached; // memo hit — skip the network read
      } else {
        ids.add(id);
      }
    }

    for (var start = 0; start < ids.length; start += 10) {
      final end = start + 10 > ids.length ? ids.length : start + 10;
      final chunk = ids.sublist(start, end);

      try {
        final snapshot = await _firestore
            .collection('canonical_songs')
            .where(FieldPath.documentId, whereIn: chunk)
            .get()
            .timeout(_catalogDeadline);

        for (final doc in snapshot.docs) {
          final data = Map<String, dynamic>.from(doc.data());
          data['id'] ??= doc.id;
          final canonical = CanonicalSong.fromJson(data);
          result[doc.id] = canonical;
          _canonicalCache[doc.id] = canonical;
        }
      } catch (e) {
        debugPrint(
          '⚠️ Failed to batch fetch canonical songs ${chunk.join(', ')}: $e',
        );
      }
    }

    return result;
  }

  /// The server's copy of [docRef], or else the one on this phone. Null when
  /// neither can be had.
  Future<DocumentSnapshot<_Json>?> _read(
    DocumentReference<_Json> docRef,
  ) async {
    try {
      return await docRef.get().timeout(_readDeadline);
    } on TimeoutException {
      // The phone's copy, below.
    } on FirebaseException catch (e) {
      if (e.code != 'unavailable') rethrow;
    }
    try {
      return await docRef.get(const GetOptions(source: Source.cache));
    } on FirebaseException {
      return null;
    }
  }

  Future<CanonicalSong?> _getCanonicalSong(String canonicalSongId) async {
    final doc = await _read(
      _firestore.collection('canonical_songs').doc(canonicalSongId),
    );
    if (doc == null) {
      return _canonicalCache[canonicalSongId] ?? (throw _offline);
    }

    if (!doc.exists) return null;
    final data = doc.data();
    if (data == null) return null;
    data['id'] ??= doc.id;
    return CanonicalSong.fromJson(data);
  }

  /// Nothing is stored or queued: this phone has no copy to work on.
  static ApiError get _offline => ApiError.network(
    message: 'No connection. Please try again when you are online.',
  );

  Future<Song> _songFromUserSongDocument(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) async {
    final data = Map<String, dynamic>.from(doc.data()!);
    data['id'] ??= doc.id;

    if (!_isLinkedSongData(data)) {
      return Song.fromJson(data);
    }

    final librarySong = LibrarySong.fromJson(data);
    final canonical = await _getCanonicalSong(librarySong.canonicalSongId);
    return _songFromLibrarySong(
      docId: doc.id,
      librarySong: librarySong,
      canonical: canonical,
    );
  }

  static final _emailAddress = RegExp(r'\S+@\S+\.\S+');

  Song _copySongForBand({
    required Song song,
    required String bandId,
    required String contributorId,
    required String? contributorName,
  }) {
    final now = DateTime.now();
    // Everybody in the band reads this name.
    final name = (contributorName ?? '').trim();
    final isName = name.isNotEmpty && !_emailAddress.hasMatch(name);
    return song.copyWith(
      id: _firestore.collection('bands').doc().id,
      bandId: bandId,
      originalOwnerId: song.originalOwnerId ?? contributorId,
      originalSongId: song.originalSongId ?? song.id,
      contributedBy: isName ? name : 'Unknown',
      isCopy: true,
      contributedAt: now,
      createdAt: now,
      updatedAt: now,
      libraryBaseRevision: null,
      latestCommitId: null,
    );
  }

  DocumentReference<Map<String, dynamic>> _userSongDoc(
    String userId,
    String songId,
  ) {
    return _firestore
        .collection('users')
        .doc(userId)
        .collection('songs')
        .doc(songId);
  }

  DocumentReference<Map<String, dynamic>> _bandSongDoc(
    String bandId,
    String songId,
  ) {
    return _firestore
        .collection('bands')
        .doc(bandId)
        .collection('songs')
        .doc(songId);
  }

  Future<void> _saveLinkedSong({
    required Song song,
    required DocumentReference<Map<String, dynamic>> docRef,
    required String ownerType,
    required String ownerId,
    required String authorId,
  }) async {
    final stored = await _read(docRef);
    // Unknown without a connection: new, unless the song says otherwise, so
    // that a new song can still wait on the device to be sent.
    if (stored?.exists ?? song.latestCommitId != null) {
      return _updateLinkedSong(
        song: song,
        docRef: docRef,
        ownerType: ownerType,
        ownerId: ownerId,
        authorId: authorId,
        isSave: true,
      );
    }

    final canonical = await _getCanonicalSong(song.canonicalSongId!);
    if (canonical == null) {
      throw ApiError.notFound(
        message: 'Canonical song ${song.canonicalSongId} was not found.',
      );
    }

    final delta = SongDelta.compute(canonical: canonical, song: song);
    final commitId = docRef.collection('commits').doc().id;
    final now = DateTime.now();
    final materialized = song.copyWith(updatedAt: now);
    final librarySong = LibrarySong(
      id: song.id,
      canonicalSongId: canonical.id,
      ownerType: ownerType,
      ownerId: ownerId,
      baseRevision: canonical.canonicalRevision,
      delta: delta,
      materialized: materialized,
      latestCommitId: commitId,
      createdAt: song.createdAt,
      updatedAt: now,
    );
    final commit = SongCommit(
      id: commitId,
      canonicalSongId: canonical.id,
      baseRevision: canonical.canonicalRevision,
      delta: delta,
      operation: 'create',
      authorId: authorId,
      message: 'Create linked song',
      clientMutationId: _uuid.v4(),
      createdAt: now,
    );

    final batch = _firestore.batch();
    batch.set(docRef, librarySong.toJson());
    batch.set(docRef.collection('commits').doc(commitId), commit.toJson());
    await withFirestoreTimeout('saveLinkedSong ${song.id}', batch.commit);
  }

  /// Saves [song] over the stored copy, unless that one is newer. With
  /// [original], the copy the user started from, a newer one is no obstacle:
  /// only what differs from [original] is put on top of it. With [isSave]
  /// (a [saveSong], not an update) a deleted song is brought back.
  Future<void> _updateLinkedSong({
    required Song song,
    Song? original,
    required DocumentReference<Map<String, dynamic>> docRef,
    required String ownerType,
    required String ownerId,
    required String authorId,
    bool isSave = false,
  }) async {
    final canonical = await _getCanonicalSong(song.canonicalSongId!);
    if (canonical == null) {
      throw ApiError.notFound(
        message: 'Canonical song ${song.canonicalSongId} was not found.',
      );
    }

    late Map<DocumentReference<_Json>, _Json> history;
    _Json changes(_Json? data) {
      if (data == null) throw _offline;
      LibrarySong? existing;
      if (data['schemaVersion'] == LibrarySong.currentSchemaVersion) {
        existing = LibrarySong.fromJson({'id': docRef.id, ...data});
      }

      var edited = song;
      if (original != null) {
        if (existing?.isDeleted ?? false) {
          throw ApiError.notFound(message: 'This song was not found.');
        }
        final stored = existing == null
            ? Song.fromJson({...data, 'id': song.id})
            : _songFromLibrarySong(
                docId: song.id,
                librarySong: existing,
                canonical: existing.canonicalSongId == canonical.id
                    ? canonical
                    : null,
              );
        final now = stored.toJson();
        edited = Song.fromJson({
          ...now,
          ..._songChanges(docRef, original.toJson(), song.toJson(), now),
        });
      } else if (existing != null && !(isSave && existing.isDeleted)) {
        if (song.latestCommitId != null &&
            existing.latestCommitId != song.latestCommitId) {
          throw ApiError.validation(
            message: 'This song changed in another session. Reload it before saving again.',
          );
        }
        if (song.libraryBaseRevision != null &&
            existing.baseRevision != song.libraryBaseRevision) {
          throw ApiError.validation(
            message: 'This song is based on a different canonical revision. Reload it before saving again.',
          );
        }
      }

      final delta = SongDelta.compute(canonical: canonical, song: edited);
      final commitId = docRef.collection('commits').doc().id;
      final now = DateTime.now();
      final librarySong = LibrarySong(
        id: song.id,
        canonicalSongId: canonical.id,
        ownerType: ownerType,
        ownerId: ownerId,
        baseRevision: canonical.canonicalRevision,
        delta: delta,
        materialized: edited.copyWith(updatedAt: now),
        latestCommitId: commitId,
        // A save carries its own date: a merge keeps the earliest one.
        createdAt: isSave
            ? song.createdAt
            : existing?.createdAt ?? song.createdAt,
        updatedAt: now,
      );
      history = {
        docRef.collection('commits').doc(commitId): SongCommit(
          id: commitId,
          parentCommitId: existing?.latestCommitId,
          canonicalSongId: canonical.id,
          baseRevision: canonical.canonicalRevision,
          delta: delta,
          operation: existing == null ? 'create' : 'update',
          authorId: authorId,
          message: existing == null
              ? 'Create linked song'
              : 'Update linked song',
          clientMutationId: _uuid.v4(),
          createdAt: now,
        ).toJson(),
      };
      final json = librarySong.toJson();
      return {
        ..._linkedChanges(data, json),
        // The flat fields of the old shape.
        if (existing == null)
          for (final field in data.keys)
            if (!json.containsKey(field)) field: FieldValue.delete(),
      };
    }

    await withFirestoreTimeout(
      'updateLinkedSong ${song.id}',
      () => savePatch(
        doc: docRef,
        account: _auth.currentUser?.uid,
        changes: changes,
        alongside: () => history,
      ),
    );
  }

  /// What to write to turn [stored] into [json], and nothing else: a save that
  /// waits in the queue must not carry an older copy of the rest. What a newer
  /// build added stays.
  static _Json _linkedChanges(_Json stored, _Json json) {
    final changes = <String, dynamic>{};
    void put(String path, Map<dynamic, dynamic> was, String key, Object? now) {
      if (!was.containsKey(key) || !jsonEquals(was[key], now)) {
        changes[path] = now;
      }
    }

    for (final MapEntry(:key, :value) in json.entries) {
      final was = stored[key];
      if (value is! Map || was is! Map) {
        put(key, stored, key, value);
        continue;
      }
      for (final MapEntry(key: field, value: now) in value.entries) {
        put('$key.$field', was, field as String, now);
      }
      if (key != 'delta') continue;
      for (final field in SongDeltaField.allowed) {
        if (was.containsKey(field) && !value.containsKey(field)) {
          changes['delta.$field'] = FieldValue.delete();
        }
      }
    }
    return changes;
  }

  /// What the device knows about [docRef], or else the server; null when there
  /// is no such document. The device's copy answers at once without a
  /// connection.
  Future<Map<String, dynamic>?> _knownData(
    DocumentReference<Map<String, dynamic>> docRef,
  ) async {
    try {
      final cached = await docRef.get(const GetOptions(source: Source.cache));
      if (cached.exists) return cached.data();
    } on FirebaseException {
      // Not on the device: ask the server.
    }
    final doc = await withFirestoreTimeout(docRef.path, docRef.get);
    return doc.exists ? doc.data() : null;
  }

  /// The stored song linked to the catalog; an error when there is none.
  LibrarySong _requireLinked(DocumentReference<_Json> docRef, _Json? data) {
    if (data == null) throw _offline;
    if (_isLinkedSongData(data)) {
      final song = LibrarySong.fromJson({'id': docRef.id, ...data});
      if (!song.isDeleted) return song;
    }
    throw ApiError.notFound(message: 'This song was not found.');
  }

  Future<void> _updateLinkedSongFields({
    required DocumentReference<Map<String, dynamic>> docRef,
    required Map<String, dynamic> fields,
    required List<String> addTags,
    required String authorId,
  }) async {
    late Map<DocumentReference<_Json>, _Json> history;
    await savePatch(
      doc: docRef,
      account: _auth.currentUser?.uid,
      alongside: () => history,
      changes: (data) {
        final existing = _requireLinked(docRef, data);
        final commitId = docRef.collection('commits').doc().id;
        final now = DateTime.now();
        history = {
          docRef.collection('commits').doc(commitId): SongCommit(
            id: commitId,
            parentCommitId: existing.latestCommitId,
            canonicalSongId: existing.canonicalSongId,
            baseRevision: existing.baseRevision,
            delta: SongDelta(
              values: {
                ...existing.delta.values,
                ...fields,
                if (addTags.isNotEmpty)
                  SongDeltaField.tags: {
                    ...?existing.delta.tags,
                    ...addTags,
                  }.toList(),
              },
            ),
            operation: 'update',
            authorId: authorId,
            message: 'Update linked song',
            clientMutationId: _uuid.v4(),
            createdAt: now,
          ).toJson(),
        };
        return {
          for (final part in ['delta', 'materialized']) ...{
            for (final MapEntry(:key, :value) in SongDelta(
              values: fields,
            ).toJson().entries)
              '$part.$key': value,
            if (addTags.isNotEmpty)
              '$part.${SongDeltaField.tags}': FieldValue.arrayUnion(addTags),
          },
          'materialized.updatedAt': now.toIso8601String(),
          'latestCommitId': commitId,
          'updatedAt': now.toIso8601String(),
        };
      },
    );
  }

  Future<void> _deleteSongDocument({
    required DocumentReference<Map<String, dynamic>> docRef,
    required String authorId,
  }) async {
    final known = await _knownData(docRef);
    if (known == null) {
      throw ApiError.notFound(message: 'This song was not found.');
    }
    if (!_isLinkedSongData(known)) {
      return withFirestoreTimeout('delete ${docRef.id}', docRef.delete);
    }

    late Map<DocumentReference<_Json>, _Json> history;
    await withFirestoreTimeout(
      'delete ${docRef.id}',
      () => savePatch(
        doc: docRef,
        account: _auth.currentUser?.uid,
        alongside: () => history,
        changes: (data) {
          final existing = _requireLinked(docRef, data);
          final commitId = docRef.collection('commits').doc().id;
          final now = DateTime.now();
          history = {
            docRef.collection('commits').doc(commitId): SongCommit(
              id: commitId,
              parentCommitId: existing.latestCommitId,
              canonicalSongId: existing.canonicalSongId,
              baseRevision: existing.baseRevision,
              delta: existing.delta,
              operation: 'delete',
              authorId: authorId,
              message: 'Delete linked song',
              clientMutationId: _uuid.v4(),
              createdAt: now,
            ).toJson(),
          };
          return {
            'materialized.updatedAt': now.toIso8601String(),
            'latestCommitId': commitId,
            'updatedAt': now.toIso8601String(),
            'deletedAt': now.toIso8601String(),
          };
        },
      ),
    );
  }

  Future<void> _revertLinkedSongToCanonical({
    required Song song,
    required DocumentReference<Map<String, dynamic>> docRef,
    required String authorId,
  }) async {
    final canonicalSongId = song.canonicalSongId;
    if (canonicalSongId == null || canonicalSongId.isEmpty) {
      throw ApiError.validation(
        message: 'Cannot revert a song that is not linked to a canonical song.',
      );
    }

    final canonical = await _getCanonicalSong(canonicalSongId);
    if (canonical == null) {
      throw ApiError.notFound(
        message: 'Canonical song $canonicalSongId was not found.',
      );
    }

    await withFirestoreTimeout(
      'revert ${docRef.id}',
      () => _firestore.runTransaction((transaction) async {
        final existingDoc = await transaction.get(docRef);
        if (!existingDoc.exists) {
          throw ApiError.notFound(message: 'This song was not found.');
        }

        final data = existingDoc.data();
        if (data == null || !_isLinkedSongData(data)) {
          throw ApiError.validation(
            message: 'Only linked v2 songs can be reverted to canonical.',
          );
        }

        data['id'] ??= existingDoc.id;
        final existing = LibrarySong.fromJson(data);
        if (song.latestCommitId != null &&
            existing.latestCommitId != song.latestCommitId) {
          throw ApiError.validation(
            message: 'This song changed in another session. Reload it before reverting.',
          );
        }

        final emptyDelta = SongDelta();
        final commitId = docRef.collection('commits').doc().id;
        final now = DateTime.now();
        final materialized = emptyDelta.applyTo(
          canonical: canonical,
          librarySongId: existing.id.isNotEmpty ? existing.id : existingDoc.id,
          bandId: existing.materialized.bandId,
          createdAt: existing.createdAt,
          updatedAt: now,
          originalOwnerId: existing.materialized.originalOwnerId,
          originalSongId: existing.materialized.originalSongId,
          contributedBy: existing.materialized.contributedBy,
          isCopy: existing.materialized.isCopy,
          contributedAt: existing.materialized.contributedAt,
        );
        final revertedLibrarySong = LibrarySong(
          id: existing.id.isNotEmpty ? existing.id : existingDoc.id,
          schemaVersion: existing.schemaVersion,
          canonicalSongId: canonical.id,
          ownerType: existing.ownerType,
          ownerId: existing.ownerId,
          baseRevision: canonical.canonicalRevision,
          delta: emptyDelta,
          materialized: materialized,
          latestCommitId: commitId,
          createdAt: existing.createdAt,
          updatedAt: now,
        );
        final commit = SongCommit(
          id: commitId,
          parentCommitId: existing.latestCommitId,
          canonicalSongId: canonical.id,
          baseRevision: canonical.canonicalRevision,
          delta: emptyDelta,
          operation: 'revert',
          authorId: authorId,
          message: 'Revert linked song to canonical',
          clientMutationId: _uuid.v4(),
          createdAt: now,
        );

        transaction.set(docRef, revertedLibrarySong.toJson());
        transaction.set(
          docRef.collection('commits').doc(commitId),
          commit.toJson(),
        );
      }),
    );
  }
}

sealed class _SongSnapshotEntry {
  const _SongSnapshotEntry();
}

class _LegacySongSnapshotEntry extends _SongSnapshotEntry {
  const _LegacySongSnapshotEntry(this.song);

  final Song song;
}

class _LinkedSongSnapshotEntry extends _SongSnapshotEntry {
  const _LinkedSongSnapshotEntry(this.docId, this.librarySong);

  final String docId;
  final LibrarySong librarySong;
}
