import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/setlist.dart';
import '../models/song.dart';
import '../repositories/setlist_repository.dart';
import '../repositories/song_repository.dart';
import '../utils/user_message.dart';

class SongLibraryMergeService {
  SongLibraryMergeService({required this._firestore});

  final FirebaseFirestore _firestore;

  Future<String?> mergeImportedSong({
    required String uid,
    required Song original,
    required Song merged,
    required List<Song> sources,
    required SongRepository songRepository,
  }) async {
    await songRepository.saveSong(merged, uid: uid);
    try {
      await _firestore
          .collection('users')
          .doc(uid)
          .collection('song_merges')
          .add({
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

  Future<void> merge({
    required String uid,
    required Song keeperBefore,
    required Song duplicate,
    required Song merged,
    required List<Setlist> setlists,
    required SongRepository songRepository,
    required SetlistRepository setlistRepository,
  }) async {
    await songRepository.saveSong(merged, uid: uid);

    final changedSetlists = <String>[];
    for (final setlist in setlists) {
      // effectiveItems covers both legacy (songIds-only) and modern
      // (items-based) setlists, so this catches the duplicate either way.
      final containsDuplicate = setlist.effectiveItems.any(
        (item) => item.songId == duplicate.id,
      );
      if (!containsDuplicate) continue;

      await setlistRepository.saveSetlist(
        rewriteSetlistForMerge(
          setlist,
          duplicateIds: {duplicate.id},
          keeperId: keeperBefore.id,
        ),
        uid: uid,
      );
      changedSetlists.add(setlist.id);
    }

    await songRepository.deleteSong(duplicate.id, uid: uid);
    await _firestore.collection('users').doc(uid).collection('song_merges').add(
      {
        'type': 'library_merge',
        'keeperId': keeperBefore.id,
        'duplicateId': duplicate.id,
        'keeperBefore': keeperBefore.toJson(),
        'duplicateBefore': duplicate.toJson(),
        'mergedSong': merged.toJson(),
        'rewrittenSetlistIds': changedSetlists,
        'createdAt': FieldValue.serverTimestamp(),
      },
    );
  }

  /// Cluster merge (#81): one merged song survives, every other member is
  /// deleted, and setlists are rewritten in a SINGLE pass — a setlist that
  /// referenced two duplicates from the same cluster ends up with one entry
  /// (looping the pairwise merge would clobber earlier rewrites).
  Future<void> mergeCluster({
    required String uid,
    required Song keeperBefore,
    required List<Song> duplicates,
    required Song merged,
    required List<Setlist> setlists,
    required SongRepository songRepository,
    required SetlistRepository setlistRepository,
  }) async {
    await songRepository.saveSong(merged, uid: uid);

    final duplicateIds = duplicates.map((s) => s.id).toSet();
    final changedSetlists = <String>[];
    for (final setlist in setlists) {
      final touches = setlist.effectiveItems.any(
        (item) => duplicateIds.contains(item.songId),
      );
      if (!touches) continue;

      await setlistRepository.saveSetlist(
        rewriteSetlistForMerge(
          setlist,
          duplicateIds: duplicateIds,
          keeperId: keeperBefore.id,
        ),
        uid: uid,
      );
      changedSetlists.add(setlist.id);
    }

    for (final duplicate in duplicates) {
      await songRepository.deleteSong(duplicate.id, uid: uid);
    }

    await _firestore.collection('users').doc(uid).collection('song_merges').add(
      {
        'type': 'cluster_merge',
        'keeperId': keeperBefore.id,
        'duplicateIds': duplicates.map((s) => s.id).toList(),
        'keeperBefore': keeperBefore.toJson(),
        'duplicatesBefore': duplicates.map((s) => s.toJson()).toList(),
        'mergedSong': merged.toJson(),
        'rewrittenSetlistIds': changedSetlists,
        'createdAt': FieldValue.serverTimestamp(),
      },
    );
  }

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
