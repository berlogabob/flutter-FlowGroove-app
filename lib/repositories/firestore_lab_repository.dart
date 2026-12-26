import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../models/api_error.dart';
import '../models/song_lab.dart';
import '../services/pending_storage_deletes.dart';
import 'lab_entry_changes.dart';

/// Firestore access for Song Lab subcollections (#66) under a song doc:
/// `labEntries`, `tasks`, `versions` — for personal songs
/// (`users/{uid}/songs/{songId}`) and band songs
/// (`bands/{bandId}/songs/{songId}`), selected by `bandId`.
///
/// ponytail: single concrete class, no interface — one implementation exists.
class FirestoreLabRepository {
  FirestoreLabRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    PendingStorageDeletes? pendingStorageDeletes,
  }) : _firestore = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _pendingStorageDeletes =
           pendingStorageDeletes ?? PendingStorageDeletes();

  final FirebaseFirestore _firestore;
  final FirebaseAuth _auth;
  final PendingStorageDeletes _pendingStorageDeletes;

  String get _uid {
    final user = _auth.currentUser;
    if (user == null) {
      throw StateError('Not signed in');
    }
    return user.uid;
  }

  DocumentReference<Map<String, dynamic>> _songDoc(
    String songId, {
    String? bandId,
  }) => bandId != null
      ? _firestore
            .collection('bands')
            .doc(bandId)
            .collection('songs')
            .doc(songId)
      : _firestore
            .collection('users')
            .doc(_uid)
            .collection('songs')
            .doc(songId);

  // ---- Entries ----

  Stream<List<SongLabEntry>> watchEntries(String songId, {String? bandId}) =>
      _songDoc(songId, bandId: bandId)
          .collection('labEntries')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map(
            (s) => s.docs.map((d) => SongLabEntry.fromJson(d.data())).toList(),
          );

  /// Reconciles uncertain writes against the server; errors are not absence.
  Future<SongLabEntry?> readEntryFromServer(
    String songId,
    String entryId, {
    String? bandId,
  }) async {
    final snapshot = await _songDoc(songId, bandId: bandId)
        .collection('labEntries')
        .doc(entryId)
        .get(const GetOptions(source: Source.server));
    // Source.server still overlays local pending writes (latency compensation).
    if (snapshot.metadata.hasPendingWrites || snapshot.metadata.isFromCache) {
      throw StateError('Entry is not confirmed by the server');
    }
    if (!snapshot.exists) return null;
    return SongLabEntry.fromJson(snapshot.data()!);
  }

  /// Searches by URL because linked inbox recordings keep their original path.
  /// Errors (including denied collection-group reads) must not imply absence.
  Future<bool> isStorageUrlReferenced(String url) async {
    final entries = _firestore.collectionGroup('labEntries');
    for (final query in [
      entries.where('attachmentIds', arrayContains: url),
      entries.where('midiSong.fileUrl', isEqualTo: url),
    ]) {
      final snapshot = await query.get(const GetOptions(source: Source.server));
      if (snapshot.metadata.isFromCache || snapshot.metadata.hasPendingWrites) {
        throw StateError('References are not confirmed by the server');
      }
      for (final doc in snapshot.docs) {
        final path = doc.reference.path.split('/');
        if (path.length != 6 ||
            path[2] != 'songs' ||
            path[4] != 'labEntries' ||
            (path[0] != 'bands' && path[0] != 'users') ||
            (path[0] == 'users' && path[1] != _uid)) {
          throw StateError('Cannot confirm entry ownership');
        }
        final entry = await readEntryFromServer(
          path[3],
          path[5],
          bandId: path[0] == 'bands' ? path[1] : null,
        );
        if (entry != null &&
            (entry.attachmentIds.contains(url) ||
                entry.midiSong?.fileUrl == url)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Every restore path must preserve the files before publishing the entry.
  Future<void> _keepFiles(SongLabEntry entry) async {
    final urls = {
      ?entry.midiSong?.fileUrl,
      if (entry.type == LabEntryType.recording) ...entry.attachmentIds,
    };
    for (final url in urls) {
      await _pendingStorageDeletes.cancel(url);
    }
  }

  /// How long a merge may wait for the server before the save is queued.
  static const _mergeTimeout = Duration(seconds: 4);

  /// Merges run one after another, so a later edit builds on an earlier one.
  Future<void> _merges = Future.value();

  /// Saves an edit of a stored entry: only what differs between [before] and
  /// [after], on top of the entry as it is stored now, so what someone else
  /// changed meanwhile stays. New and restored entries use [saveEntry].
  ///
  /// Without a connection the save is queued like any other, merged with the
  /// copy on this device.
  Future<void> saveChanges(
    SongLabEntry before,
    SongLabEntry after, {
    String? bandId,
  }) async {
    final update = labEntryUpdate(before, after);
    if (update.isEmpty) return;
    if (update.containsKey('attachmentIds')) await _keepFiles(after);
    final doc = _songDoc(
      after.songId,
      bandId: bandId,
    ).collection('labEntries').doc(after.id);
    if (!labUpdateNeedsStored(update)) return doc.update(_fields(update));

    final sent = _merges.then((_) => _mergeChanges(doc, before, after));
    _merges = sent.then((_) {}, onError: (_) {});
    await (await sent).ack;
  }

  /// Completes once the merged edit is committed or queued; `ack` is the
  /// server's answer.
  Future<({Future<void> ack})> _mergeChanges(
    DocumentReference<Map<String, dynamic>> doc,
    SongLabEntry before,
    SongLabEntry after,
  ) async {
    final local = await _cached(doc);
    // The server does not know this device's queued writes yet, and they would
    // land on top of a merge made there: then this edit joins the queue.
    if (local == null || !local.metadata.hasPendingWrites) {
      try {
        final found = await _firestore
            .runTransaction((transaction) async {
              final stored = await transaction.get(doc);
              if (!stored.exists) return false;
              final update = _merged(before, after, stored.data());
              if (update.isNotEmpty) transaction.update(doc, update);
              return true;
            }, timeout: _mergeTimeout)
            .timeout(_mergeTimeout + const Duration(seconds: 1));
        if (!found) {
          throw ApiError.notFound(message: 'This entry was deleted.');
        }
        return (ack: Future<void>.value());
      } on TimeoutException {
        // Too slow to wait for: queue it below.
      } on FirebaseException catch (e) {
        if (e.code != 'unavailable' && e.code != 'deadline-exceeded') rethrow;
      }
    }
    final update = _merged(before, after, (await _cached(doc))?.data());
    return (ack: update.isEmpty ? Future<void>.value() : doc.update(update));
  }

  static Map<String, dynamic> _merged(
    SongLabEntry before,
    SongLabEntry after,
    Map<String, dynamic>? stored,
  ) {
    final update = labEntryUpdate(before, after, stored: stored);
    if (stored == null) return _fields(update);
    final files = SongLabEntry.fromJson(stored).attachmentIds;
    if (!listEquals(files, before.attachmentIds) &&
        !listEquals(files, after.attachmentIds)) {
      // Trimmed or split elsewhere: this edit's times are for the old file.
      const redrawn = {'peaks', 'peaksRms', 'updatedAt'};
      if (update.keys.every(redrawn.contains)) return const {};
      throw ApiError.validation(
        message: 'The recording changed on another device. Open it again.',
      );
    }
    return _fields(update);
  }

  static Map<String, dynamic> _fields(Map<String, Object?> update) =>
      update.map((key, value) => MapEntry(key, value ?? FieldValue.delete()));

  Future<DocumentSnapshot<Map<String, dynamic>>?> _cached(
    DocumentReference<Map<String, dynamic>> doc,
  ) async {
    try {
      final snapshot = await doc.get(const GetOptions(source: Source.cache));
      return snapshot.exists ? snapshot : null;
    } on FirebaseException {
      return null; // Never loaded on this device.
    }
  }

  Future<void> saveEntry(SongLabEntry entry, {String? bandId}) async {
    await _keepFiles(entry);
    await _songDoc(
      entry.songId,
      bandId: bandId,
    ).collection('labEntries').doc(entry.id).set({
      ...entry.toJson(),
      // Empty notes are omitted by toJson, but must clear a merged document.
      if (entry.notes.isEmpty) 'notes': FieldValue.delete(),
      // A merged save must clear a removed tempo grid in Firestore too.
      if (entry.type == LabEntryType.recording) 'grid': entry.grid?.toJson(),
    }, SetOptions(merge: true));
  }

  Future<void> deleteEntry(
    String songId,
    String entryId, {
    String? bandId,
  }) async {
    final doc = _songDoc(
      songId,
      bandId: bandId,
    ).collection('labEntries').doc(entryId);
    final data = (await doc.get()).data();
    final url = data == null
        ? null
        : SongLabEntry.fromJson(data).midiSong?.fileUrl;
    await doc.delete();
    if (url != null) {
      await _pendingStorageDeletes.enqueue(url);
      unawaited(_pendingStorageDeletes.flushAfter(url, undoGracePeriod));
    }
  }

  // ---- Tasks ----

  Stream<List<SongTask>> watchTasks(String songId, {String? bandId}) =>
      _songDoc(songId, bandId: bandId)
          .collection('tasks')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((s) => s.docs.map((d) => SongTask.fromJson(d.data())).toList());

  Future<void> saveTask(SongTask task, {String? bandId}) =>
      _songDoc(task.songId, bandId: bandId)
          .collection('tasks')
          .doc(task.id)
          .set(task.toJson(), SetOptions(merge: true));

  Future<void> deleteTask(String songId, String taskId, {String? bandId}) =>
      _songDoc(songId, bandId: bandId).collection('tasks').doc(taskId).delete();

  /// Open tasks for one song, one-shot (the Practice screen homework list,
  /// #68/#133).
  Future<List<SongTask>> listOpenTasks(String songId, {String? bandId}) async {
    final snap = await _songDoc(songId, bandId: bandId)
        .collection('tasks')
        .where('status', whereIn: ['todo', 'doing', 'blocked'])
        .get();
    return snap.docs.map((d) => SongTask.fromJson(d.data())).toList();
  }

  /// Open tasks for one song, one-shot (the "before rehearsal" counter, #68).
  Future<int> openTaskCount(String songId, {String? bandId}) async {
    final snap = await _songDoc(songId, bandId: bandId)
        .collection('tasks')
        .where('status', whereIn: ['todo', 'doing', 'blocked'])
        .count()
        .get();
    return snap.count ?? 0;
  }

  // ---- Versions ----

  Stream<List<SongVersion>> watchVersions(String songId, {String? bandId}) =>
      _songDoc(songId, bandId: bandId)
          .collection('versions')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map(
            (s) => s.docs.map((d) => SongVersion.fromJson(d.data())).toList(),
          );

  Future<void> saveVersion(SongVersion version, {String? bandId}) =>
      _songDoc(version.songId, bandId: bandId)
          .collection('versions')
          .doc(version.id)
          .set(version.toJson(), SetOptions(merge: true));

  /// Marks [versionId] current and archives every other version in one batch.
  Future<void> setCurrentVersion(
    String songId,
    String versionId, {
    String? bandId,
  }) async {
    final col = _songDoc(songId, bandId: bandId).collection('versions');
    final snap = await col.get();
    final batch = _firestore.batch();
    for (final d in snap.docs) {
      batch.update(d.reference, {
        'status': d.id == versionId ? 'current' : 'archived',
      });
    }
    await batch.commit();
  }
}

/// The edits of one open editor: it remembers what it has already sent, so
/// each save sends only what is new, a change taken back included.
class LabEntryEdits {
  LabEntryEdits(SongLabEntry entry) : _stored = entry, _sent = entry;

  SongLabEntry _stored;
  SongLabEntry _sent;

  /// Sends what [entry] changed since the last save.
  Future<void> save(
    FirestoreLabRepository repository,
    SongLabEntry entry, {
    String? bandId,
  }) async {
    final before = _sent;
    _sent = entry;
    try {
      await repository.saveChanges(before, entry, bandId: bandId);
    } catch (_) {
      // Not saved, so the next save has to carry it.
      _sent = identical(_sent, entry)
          ? before
          : mergeLabEntry(entry, before, _sent);
      rethrow;
    }
  }

  /// [local], the editor's own copy, moved onto a newer [stored] entry.
  SongLabEntry rebase(SongLabEntry local, SongLabEntry stored) {
    final merged = mergeLabEntry(_stored, local, stored);
    _sent = mergeLabEntry(_stored, _sent, stored);
    _stored = stored;
    return merged;
  }
}
