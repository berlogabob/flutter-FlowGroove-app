import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../models/api_error.dart';

/// How long to wait for the server's copy before treating the phone as
/// offline. Shorter than the UI's 10 s "queued" deadline, so by the time the
/// user reads "queued" the edit really is in Firestore's queue.
const _readDeadline = Duration(seconds: 5);

/// Saves an edit of a document several people work on.
///
/// Online, [changes] gets the CURRENT server document and returns the fields
/// to write, in one transaction, so nothing saved meanwhile is overwritten.
/// Offline (or when this user may write but not read the document) it gets
/// this phone's copy, or null when there is none, and the fields are queued
/// as a plain update: they never carry an older copy of anything else.
///
/// [changes] can run more than once. A document that is gone is written again
/// from [restore]; without one that is an error.
Future<void> applyEdit({
  required FirebaseFirestore firestore,
  required DocumentReference<Map<String, dynamic>> doc,
  required Map<String, Object?> Function(Map<String, dynamic>? current) changes,
  Map<String, dynamic>? restore,
}) async {
  if (!await _isOffline()) {
    var read = false;
    var givenUp = false;
    final transaction = firestore.runTransaction<void>((tx) async {
      final current = (await tx.get(doc)).data();
      // Too late: the edit has been queued instead.
      if (givenUp) throw TimeoutException('Edit already queued');
      read = true;
      if (current != null) {
        tx.update(doc, changes(current));
      } else if (restore != null) {
        tx.set(doc, restore);
      } else {
        throw ApiError.notFound(message: 'It has been deleted meanwhile.');
      }
    });
    try {
      await transaction.timeout(
        _readDeadline,
        onTimeout: () {
          // The server answered: it is slow, not away. Let it finish.
          if (read) return transaction;
          givenUp = true;
          throw TimeoutException('No answer from the server');
        },
      );
      return;
    } on TimeoutException catch (_) {
      // Queue it below.
    } on FirebaseException catch (e) {
      final offline = e.code == 'unavailable' || e.code == 'deadline-exceeded';
      final mayNotRead = !read && e.code == 'permission-denied';
      if (!offline && !mayNotRead) rethrow;
    }
  }
  await _queueEdit(doc, changes);
}

/// Edits are put in the queue one at a time: each must see the one before it
/// in this phone's copy, or two quick changes to one list would lose a change.
/// Null while nobody is at it.
Completer<void>? _queueing;

Future<void> _queueEdit(
  DocumentReference<Map<String, dynamic>> doc,
  Map<String, Object?> Function(Map<String, dynamic>? current) changes,
) async {
  while (_queueing != null) {
    await _queueing!.future;
  }
  final turn = _queueing = Completer<void>();
  final Future<void> write;
  try {
    Map<String, dynamic>? cached;
    try {
      cached = (await doc.get(const GetOptions(source: Source.cache))).data();
    } on FirebaseException catch (_) {
      // Not on this phone.
    }
    // Not awaited in here: offline it completes only after reconnecting.
    write = doc.update(changes(cached));
  } finally {
    _queueing = null;
    turn.complete();
  }
  await write;
}

/// True only when the device reports no network at all, so an edit made in
/// flight mode is queued at once. Browsers misreport this, so never on web.
Future<bool> _isOffline() async {
  if (kIsWeb) return false;
  try {
    final networks = await Connectivity().checkConnectivity().timeout(
      const Duration(seconds: 1),
    );
    return networks.every((n) => n == ConnectivityResult.none);
  } catch (_) {
    return false;
  }
}
