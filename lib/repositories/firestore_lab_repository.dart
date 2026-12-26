import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint, listEquals;

import '../models/api_error.dart';
import '../models/song_lab.dart';
import '../services/pending_storage_deletes.dart';
import 'doc_patch.dart';
import 'firestore_timeout.dart';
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

  /// The items that can be read: one damaged document must not hide the rest.
  static List<T> _readable<T>(
    QuerySnapshot<Map<String, dynamic>> snapshot,
    T Function(Map<String, dynamic>) fromJson,
  ) {
    final items = <T>[];
    for (final doc in snapshot.docs) {
      try {
        items.add(fromJson(doc.data()));
      } catch (e) {
        debugPrint('[Lab] ${doc.reference.path} cannot be read: $e');
      }
    }
    return items;
  }

  // ---- Entries ----

  Stream<List<SongLabEntry>> watchEntries(String songId, {String? bandId}) =>
      _songDoc(songId, bandId: bandId)
          .collection('labEntries')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((s) => _readable(s, SongLabEntry.fromJson));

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
  }) => withFirestoreTimeout('saveLabChanges', () async {
    final update = labEntryUpdate(before, after);
    if (update.isEmpty) return;
    if (update.containsKey('attachmentIds')) await _keepFiles(after);
    final doc = _songDoc(
      after.songId,
      bandId: bandId,
    ).collection('labEntries').doc(after.id);
    if (!labUpdateNeedsStored(update)) return doc.update(_fields(update));
    await savePatch(
      doc: doc,
      changes: (stored) => _merged(before, after, stored),
      numbered: false,
    );
  });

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

  Future<void> saveEntry(
    SongLabEntry entry, {
    String? bandId,
  }) => withFirestoreTimeout('saveLabEntry', () async {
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
  });

  Future<void> deleteEntry(String songId, String entryId, {String? bandId}) =>
      withFirestoreTimeout('deleteLabEntry', () async {
        final doc = _songDoc(
          songId,
          bandId: bandId,
        ).collection('labEntries').doc(entryId);
        final midi = (await doc.get()).data()?['midiSong'];
        final url = midi is Map ? midi['fileUrl'] as String? : null;
        // Queued first: offline the server answers only after a restart.
        if (url != null) await _pendingStorageDeletes.enqueue(url);
        try {
          await doc.delete();
        } catch (_) {
          if (url != null) await _pendingStorageDeletes.cancel(url);
          rethrow;
        }
        if (url != null) {
          unawaited(_pendingStorageDeletes.flushAfter(url, undoGracePeriod));
        }
      });

  // ---- The song's notes, imported once ----

  /// The id is fixed, so two devices importing at once write one entry.
  static const importedNotesId = 'imported-notes';

  /// Has no `createdAt`, so no version of the app lists it as an entry.
  DocumentReference<Map<String, dynamic>> _importMarker(
    String songId,
    String? bandId,
  ) => _songDoc(
    songId,
    bandId: bandId,
  ).collection('labEntries').doc('notes-imported');

  /// Whether the notes were imported before, even if that entry is gone.
  /// Throws when this device cannot tell.
  Future<bool> notesImported(String songId, {String? bandId}) async =>
      (await _importMarker(songId, bandId).get()).exists;

  Future<void> markNotesImported(String songId, {String? bandId}) =>
      withFirestoreTimeout(
        'markNotesImported',
        () => _importMarker(songId, bandId).set({
          'id': 'notes-imported',
          'songId': songId,
          'importedNotes': true,
        }),
      );

  // ---- Tasks ----

  Stream<List<SongTask>> watchTasks(String songId, {String? bandId}) =>
      _songDoc(songId, bandId: bandId)
          .collection('tasks')
          .orderBy('createdAt', descending: true)
          .snapshots()
          .map((s) => _readable(s, SongTask.fromJson));

  Future<void> saveTask(SongTask task, {String? bandId}) =>
      withFirestoreTimeout(
        'saveLabTask',
        () => _songDoc(task.songId, bandId: bandId)
            .collection('tasks')
            .doc(task.id)
            .set(task.toJson(), SetOptions(merge: true)),
      );

  Future<void> deleteTask(String songId, String taskId, {String? bandId}) =>
      withFirestoreTimeout(
        'deleteLabTask',
        () => _songDoc(
          songId,
          bandId: bandId,
        ).collection('tasks').doc(taskId).delete(),
      );

  /// Open tasks for one song, one-shot (the Practice screen homework list,
  /// #68/#133).
  Future<List<SongTask>> listOpenTasks(String songId, {String? bandId}) async {
    final snap = await _songDoc(songId, bandId: bandId)
        .collection('tasks')
        .where('status', whereIn: ['todo', 'doing', 'blocked'])
        .get();
    return _readable(snap, SongTask.fromJson);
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
          .map((s) => _readable(s, SongVersion.fromJson));

  Future<void> saveVersion(SongVersion version, {String? bandId}) =>
      withFirestoreTimeout(
        'saveLabVersion',
        () => _songDoc(version.songId, bandId: bandId)
            .collection('versions')
            .doc(version.id)
            .set(version.toJson(), SetOptions(merge: true)),
      );

  /// Marks [versionId] current and archives every other version in one batch.
  Future<void> setCurrentVersion(
    String songId,
    String versionId, {
    String? bandId,
  }) => withFirestoreTimeout('setCurrentLabVersion', () async {
    final col = _songDoc(songId, bandId: bandId).collection('versions');
    final snap = await col.get();
    final batch = _firestore.batch();
    for (final d in snap.docs) {
      batch.update(d.reference, {
        'status': d.id == versionId ? 'current' : 'archived',
      });
    }
    await batch.commit();
  });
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
    // Not saved, so the next save has to carry it.
    void refused(Object _) => _sent = identical(_sent, entry)
        ? before
        : mergeLabEntry(entry, before, _sent);
    try {
      await repository.saveChanges(before, entry, bandId: bandId);
    } on WriteStillWaiting catch (e) {
      // Queued: the next save must not send it a second time, unless the
      // server refuses it after all.
      unawaited(e.write.catchError(refused));
      rethrow;
    } catch (e) {
      refused(e);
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
