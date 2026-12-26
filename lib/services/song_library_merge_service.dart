import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/setlist.dart';
import '../models/song.dart';
import '../models/user_error.dart';
import '../repositories/song_repository.dart';
import '../utils/confirmed_write.dart';
import '../utils/user_message.dart';

/// Merging deletes songs, so both merges do every check and read that can stop
/// them before the first write, and delete only after the setlists are done.
/// A refusal is thrown as a [UserException].
class SongLibraryMergeService {
  SongLibraryMergeService({required this._firestore});

  static const _readTimeout = Duration(seconds: 15);
  static const _fromServer = GetOptions(source: Source.server);

  final FirebaseFirestore _firestore;

  Future<String?> mergeImportedSong({
    required String uid,
    required Song original,
    required Song merged,
    required List<Song> sources,
    required SongRepository songRepository,
  }) async {
    await awaitServerAck(songRepository.saveSong(merged, uid: uid));
    try {
      await _addHistory(uid, {
        'type': 'csv_import',
        'keeperId': original.id,
        'keeperBefore': original.toJson(),
        'mergedSong': merged.toJson(),
        'importedSources': sources.map((song) => song.toJson()).toList(),
        'createdAt': FieldValue.serverTimestamp(),
      });
      return null;
    } catch (error, stack) {
      return userMessage(
        error,
        what: 'Updated "${merged.title}", but the merge history was not saved.',
        stackTrace: stack,
      );
    }
  }

  /// Returns a warning when the songs are merged but the history of the merge
  /// could not be saved.
  Future<String?> merge({
    required String uid,
    required Song keeperBefore,
    required Song duplicate,
    required Song merged,
    required SongRepository songRepository,
  }) => _replaceSongs(
    uid: uid,
    keeperId: keeperBefore.id,
    duplicates: [duplicate],
    merged: merged,
    songRepository: songRepository,
    history: {
      'type': 'library_merge',
      'duplicateId': duplicate.id,
      'keeperBefore': keeperBefore.toJson(),
      'duplicateBefore': duplicate.toJson(),
    },
  );

  /// Cluster merge (#81): one merged song survives, every other member is
  /// deleted, and setlists are rewritten in a SINGLE pass — a setlist that
  /// referenced two duplicates from the same cluster ends up with one entry
  /// (looping the pairwise merge would clobber earlier rewrites).
  ///
  /// Returns a warning as [merge] does.
  Future<String?> mergeCluster({
    required String uid,
    required Song keeperBefore,
    required List<Song> duplicates,
    required Song merged,
    required SongRepository songRepository,
  }) => _replaceSongs(
    uid: uid,
    keeperId: keeperBefore.id,
    duplicates: duplicates,
    merged: merged,
    songRepository: songRepository,
    history: {
      'type': 'cluster_merge',
      'duplicateIds': duplicates.map((s) => s.id).toList(),
      'keeperBefore': keeperBefore.toJson(),
      'duplicatesBefore': duplicates.map((s) => s.toJson()).toList(),
    },
  );

  Future<void> _addHistory(String uid, Map<String, dynamic> entry) =>
      awaitServerAck(
        _firestore
            .collection('users')
            .doc(uid)
            .collection('song_merges')
            .add(entry),
      );

  /// Every step can be run again, so a merge that stopped halfway is finished
  /// by merging the songs that are left.
  Future<String?> _replaceSongs({
    required String uid,
    required String keeperId,
    required List<Song> duplicates,
    required Song merged,
    required SongRepository songRepository,
    required Map<String, dynamic> history,
  }) async {
    final duplicateIds = duplicates.map((s) => s.id).toSet();
    await _refuseIfSongLabWork(uid, duplicates);
    final setlists = await _setlistsUsing(uid, duplicateIds);

    final changed = <String>[];
    await _step(
      'Could not update your setlists. No song was deleted.',
      () async {
        for (final setlist in setlists) {
          final id = await _rewriteStoredSetlist(
            setlist,
            duplicateIds,
            keeperId,
          );
          if (id != null) changed.add(id);
        }
      },
    );
    await _step(
      'Could not save the merged song. No song was deleted.',
      () => awaitServerAck(songRepository.saveSong(merged, uid: uid)),
    );

    // Before the deletes: the history holds the only copy of what they remove.
    String? warning;
    try {
      await _addHistory(uid, {
        ...history,
        'keeperId': keeperId,
        'mergedSong': merged.toJson(),
        'rewrittenSetlistIds': changed,
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (error, stack) {
      warning = userMessage(
        error,
        what: 'The merge history was not saved.',
        stackTrace: stack,
      );
    }

    var left = duplicates.length;
    await _step(
      null,
      () async {
        for (final duplicate in duplicates) {
          await awaitServerAck(
            songRepository.deleteSong(duplicate.id, uid: uid),
          );
          left--;
        }
      },
      failed: () =>
          'The merged song is saved, but $left of the other songs could not '
          'be deleted. Merge again to finish.',
    );
    return warning;
  }

  /// Runs [action] and, if it fails, says how far the merge got.
  Future<void> _step(
    String? what,
    Future<void> Function() action, {
    String Function()? failed,
  }) async {
    try {
      await action();
    } catch (error, stack) {
      throw UserException(
        userMessage(error, what: what ?? failed!(), stackTrace: stack),
      );
    }
  }

  /// Song Lab data hangs off the song it was made for and a merge does not move
  /// it, so a duplicate that has any is not deleted.
  Future<void> _refuseIfSongLabWork(String uid, List<Song> duplicates) async {
    const collections = {
      'labEntries': 'recordings or notes',
      'tasks': 'tasks',
      'versions': 'versions',
    };
    for (final song in duplicates) {
      final doc = _firestore
          .collection('users')
          .doc(uid)
          .collection('songs')
          .doc(song.id);
      final found = <String>[];
      try {
        for (final entry in collections.entries) {
          final snapshot = await doc
              .collection(entry.key)
              .limit(1)
              .get(_fromServer)
              .timeout(_readTimeout);
          if (snapshot.docs.isNotEmpty) found.add(entry.value);
        }
      } catch (error, stack) {
        throw UserException(
          userMessage(
            error,
            what: 'Could not check Song Lab. Nothing was merged.',
            stackTrace: stack,
          ),
        );
      }
      if (found.isNotEmpty) {
        throw UserException(
          '"${song.title}" by ${song.artist} has Song Lab ${found.join(', ')}. '
          'A merge would lose them, so nothing was merged.',
        );
      }
    }
  }

  /// Asks the server, never the screen or the cache: a setlist missed here
  /// would keep pointing at a deleted song.
  Future<List<DocumentReference<Map<String, dynamic>>>> _setlistsUsing(
    String uid,
    Set<String> songIds,
  ) async {
    final QuerySnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await _firestore
          .collection('users')
          .doc(uid)
          .collection('setlists')
          .get(_fromServer)
          .timeout(_readTimeout);
    } catch (error, stack) {
      throw UserException(
        userMessage(
          error,
          what: 'Could not load your setlists. Nothing was merged.',
          stackTrace: stack,
        ),
      );
    }
    return [
      for (final doc in snapshot.docs)
        if (_setlistUsing(doc.data(), songIds) != null) doc.reference,
    ];
  }

  /// The setlist stored in [data] if it uses one of [songIds].
  Setlist? _setlistUsing(Map<String, dynamic> data, Set<String> songIds) {
    final Setlist setlist;
    try {
      setlist = Setlist.fromJson(data);
    } catch (error) {
      // Unreadable and it names a duplicate: it cannot be rewritten.
      if (songIds.any('$data'.contains)) {
        throw const UserException(
          'A setlist could not be read. Nothing was merged.',
        );
      }
      return null;
    }
    // A band setlist saved here by mistake holds band song ids.
    if (setlist.bandId.isNotEmpty) return null;
    return setlist.effectiveItems.any((item) => songIds.contains(item.songId))
        ? setlist
        : null;
  }

  /// Reads and writes in one transaction, so an edit made on another device in
  /// the meantime is kept. Only the running order is written.
  Future<String?> _rewriteStoredSetlist(
    DocumentReference<Map<String, dynamic>> reference,
    Set<String> duplicateIds,
    String keeperId,
  ) => _firestore.runTransaction((transaction) async {
    final data = (await transaction.get(reference)).data();
    if (data == null) return null;
    final setlist = _setlistUsing(data, duplicateIds);
    if (setlist == null) return null;
    final json = rewriteSetlistForMerge(
      setlist,
      duplicateIds: duplicateIds,
      keeperId: keeperId,
    ).toJson();
    transaction.update(reference, {
      // A setlist stored as song ids only stays that way.
      if (setlist.items.isNotEmpty) 'items': json['items'],
      'songIds': json['songIds'],
      'updatedAt': json['updatedAt'],
    });
    return setlist.id;
  });

  /// Points every entry of [duplicateIds] in [setlist] at [keeperId].
  ///
  /// Items are the source of truth once a setlist has any (that is what
  /// toJson()/effectiveItems persist); songIds is rewritten too for legacy
  /// setlists whose items are still empty.
  ///
  /// Only the keeper is de-duplicated (two merged duplicates in one setlist
  /// become one entry). Break dividers carry no song id, so the old
  /// "dedupe every song id" pass treated every break after the first as a
  /// repeat of '' and deleted it, and it also dropped any song the band had
  /// deliberately placed twice.
  @visibleForTesting
  static Setlist rewriteSetlistForMerge(
    Setlist setlist, {
    required Set<String> duplicateIds,
    required String keeperId,
  }) {
    var keeperSeen = false;
    final rewrittenItems = <SetlistItem>[];
    for (final item in setlist.items) {
      if (item.isBreak) {
        rewrittenItems.add(item);
        continue;
      }
      final newSongId = duplicateIds.contains(item.songId)
          ? keeperId
          : item.songId;
      if (newSongId == keeperId) {
        if (keeperSeen) continue; // merged duplicates collapse, keep first
        keeperSeen = true;
      }
      rewrittenItems.add(
        newSongId == item.songId ? item : item.copyWith(songId: newSongId),
      );
    }

    var keeperIdSeen = false;
    final rewrittenSongIds = <String>[];
    for (final id in setlist.songIds) {
      final replacement = duplicateIds.contains(id) ? keeperId : id;
      if (replacement == keeperId) {
        if (keeperIdSeen) continue;
        keeperIdSeen = true;
      }
      rewrittenSongIds.add(replacement);
    }

    return setlist.copyWith(
      items: rewrittenItems,
      songIds: rewrittenSongIds,
      updatedAt: DateTime.now(),
    );
  }

  Future<Set<String>> loadDismissedPairs(String uid) async {
    final snapshot = await _firestore
        .collection('users')
        .doc(uid)
        .collection('duplicate_dismissals')
        .get();
    return snapshot.docs.map((doc) => doc.id).toSet();
  }

  Future<void> dismissPair(String uid, String pairKey) => _firestore
      .collection('users')
      .doc(uid)
      .collection('duplicate_dismissals')
      .doc(pairKey)
      .set({'createdAt': FieldValue.serverTimestamp()});
}
