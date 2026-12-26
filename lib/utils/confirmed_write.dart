import 'dart:async';

import '../repositories/firestore_timeout.dart';

/// Outcome of awaiting a Firestore write with a server-ack deadline.
enum WriteAck {
  /// The backend acknowledged the write — safe to say "synced".
  confirmed,

  /// No ack within the deadline. With offline persistence the write is queued
  /// locally and will sync when connectivity returns; the UI must say "saved
  /// on this phone", never "synced".
  queued,
}

/// Awaits [write] but gives up waiting after [deadline].
///
/// To save what a user typed call `Saves.save` (services/save_state.dart),
/// which builds on this and also keeps a refused text.
///
/// Firestore write futures complete only on backend ack (on every platform),
/// so on a flaky network they can hang indefinitely while the write sits in
/// the local queue — and a user who navigates away reads that as "saved".
/// This makes the pending state explicit so call sites can be honest.
///
/// Errors (permission-denied, validation) are NOT swallowed — they still
/// throw, so callers keep their real error handling. An answer that comes
/// after [WriteAck.queued] was returned goes to [onLate]: the error, or null
/// when the server took the write.
Future<WriteAck> awaitServerAck(
  Future<void> write, {
  Duration deadline = const Duration(seconds: 10),
  void Function(Object? error, StackTrace? stackTrace)? onLate,
}) async {
  try {
    await write.timeout(deadline);
    return WriteAck.confirmed;
  } on TimeoutException {
    // ponytail: the write itself keeps running via SDK persistence; we only
    // stop waiting. No retry engine — the SDK's queue is the retry engine.
    _follow(write, onLate);
    return WriteAck.queued;
  } on WriteStillWaiting catch (e) {
    _follow(e.write, onLate);
    return WriteAck.queued;
  }
}

void _follow(
  Future<void> write,
  void Function(Object? error, StackTrace? stackTrace)? onLate,
) {
  unawaited(
    write.then<void>(
      (_) => onLate?.call(null, null),
      onError: (Object error, StackTrace stackTrace) {
        if (error is WriteStillWaiting) return _follow(error.write, onLate);
        // Somebody stopped waiting; that is not an answer.
        if (error is TimeoutException) return;
        onLate?.call(error, stackTrace);
      },
    ),
  );
}

/// Waits for several writes that make one save. Unlike [Future.wait] a refusal
/// is never hidden behind another write that is still waiting.
Future<void> allWrites(List<Future<void>> writes) async {
  final waiting = <Future<void>>[];
  (Object, StackTrace)? refused;
  await Future.wait([
    for (final write in writes)
      write.then<void>(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          if (error is WriteStillWaiting) {
            waiting.add(error.write);
          } else {
            refused ??= (error, stackTrace);
          }
        },
      ),
  ]);
  if (refused case (final error, final stackTrace)) {
    Error.throwWithStackTrace(error, stackTrace);
  }
  if (waiting.isNotEmpty) throw WriteStillWaiting(allWrites(waiting));
}
