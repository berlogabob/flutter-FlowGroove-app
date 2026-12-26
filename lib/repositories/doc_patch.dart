/// The one way to save an edit of a stored document that other people, or the
/// same person on another device, may edit too.
///
/// [savePatch] writes the changed fields only, on top of the document as it is
/// stored now. The functions above it say what changed ([changedFields]), join
/// two edits of one list ([mergeList]) and find what both sides changed
/// ([bothChanged]).
library;

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../models/api_error.dart';

typedef Json = Map<String, dynamic>;

// ---- What changed ----

/// The fields of [after] that differ from [before].
Json changedFields(Json before, Json after) => {
  for (final MapEntry(:key, :value) in after.entries)
    if (!jsonEquals(value, before[key])) key: value,
};

/// Whether [ours] and [theirs] both moved away from [base], to different
/// values.
bool bothChanged(Object? base, Object? ours, Object? theirs) =>
    !jsonEquals(ours, base) &&
    !jsonEquals(theirs, base) &&
    !jsonEquals(ours, theirs);

/// Deep equality of two decoded JSON values.
bool jsonEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !jsonEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// The objects in a stored list; empty when [value] is no list.
List<Json> jsonList(Object? value) => [
  if (value is List)
    for (final entry in value)
      if (entry is Map) Json.from(entry),
];

// ---- Joining two edits ----

/// Three-way merge of one JSON object: [theirs] with only the fields that
/// [ours] changed since [base] put on top. A field cleared in [ours] is
/// removed. Fields this build does not know stay as they are in [theirs].
Json mergeFields({
  required Json base,
  required Json ours,
  required Json theirs,
}) {
  final merged = {...theirs};
  for (final key in {...base.keys, ...ours.keys}) {
    if (jsonEquals(ours[key], base[key])) continue;
    if (ours.containsKey(key)) {
      merged[key] = ours[key];
    } else {
      merged.remove(key);
    }
  }
  return merged;
}

/// Three-way merge of a list whose entries are told apart by [idOf] (equal
/// ids: by their order).
///
/// - An entry either side removed stays removed.
/// - An entry either side added is kept, next to the one it followed there.
///   With [sameAs], entries both sides added with the same value of it are
///   one and the same, and kept once.
/// - An entry both kept is merged field by field. [onBothChanged] gets each
///   field both sides set to a different value.
/// - The order is ours if we reordered the shared entries, else theirs.
List<Json> mergeList({
  required List<Json> base,
  required List<Json> ours,
  required List<Json> theirs,
  required String Function(Json entry) idOf,
  String? Function(Json entry)? sameAs,
  void Function(String field)? onBothChanged,
}) {
  Map<String, Json> byId(List<Json> entries) {
    final seen = <String, int>{};
    return {
      for (final entry in entries)
        '${seen.update(idOf(entry), (n) => n + 1, ifAbsent: () => 0)}'
                ':${idOf(entry)}':
            entry,
    };
  }

  final was = byId(base);
  final mine = byId(ours);
  final other = byId(theirs);
  bool removed(String id) =>
      was.containsKey(id) && !(mine.containsKey(id) && other.containsKey(id));

  Json pick(String id) {
    final my = mine[id];
    final their = other[id];
    if (my == null) return their!;
    if (their == null) return my;
    final old = was[id];
    if (old != null && onBothChanged != null) {
      for (final field in {...old.keys, ...my.keys}) {
        if (bothChanged(old[field], my[field], their[field])) {
          onBothChanged(field);
        }
      }
    }
    return mergeFields(base: old ?? const {}, ours: my, theirs: their);
  }

  List<String> shared(Map<String, Json> entries) => [
    for (final id in entries.keys)
      if (was.containsKey(id) && !removed(id)) id,
  ];
  final weReordered = !listEquals(shared(mine), shared(was));
  final first = weReordered ? mine : other;
  final second = weReordered ? other : mine;

  final result = [
    for (final id in first.keys)
      if (!removed(id)) id,
  ];
  final added = {
    for (final MapEntry(:key, :value) in first.entries)
      if (!was.containsKey(key)) ?sameAs?.call(value),
  };
  // Followed nothing that is left: at the top if it stood before something,
  // else at the end.
  final top = shared(second).isEmpty ? result.length : 0;
  String? anchor;
  for (final MapEntry(key: id, value: entry) in second.entries) {
    if (!was.containsKey(id) && !first.containsKey(id)) {
      if (added.contains(sameAs?.call(entry))) continue;
      result.insert(anchor == null ? top : result.indexOf(anchor) + 1, id);
      anchor = id;
    } else if (!removed(id)) {
      anchor = id;
    }
  }
  return [for (final id in result) pick(id)];
}

/// [mergeList] for a list of plain names or ids.
List<String> mergeNames(
  List<String> base,
  List<String> ours,
  List<String> theirs,
) => [
  for (final name in theirs)
    if (ours.contains(name) || !base.contains(name)) name,
  for (final name in ours)
    if (!theirs.contains(name) && !base.contains(name)) name,
];

// ---- The same text ----

/// Per database: what this app wrote last into the fields of each document.
final _mine = Expando<Map<String, Json>>();

/// Notes that this app saves [fields] into [doc], see [savedHere].
void rememberSaved(DocumentReference<Json> doc, Json fields) =>
    ((_mine[doc.firestore] ??= {})[doc.path] ??= {}).addAll(fields);

/// Whether [value], found in [field] of [doc], is what this app put there. A
/// screen can still hold the copy from before its own last save; that save is
/// then not someone else's.
bool savedHere(DocumentReference<Json> doc, String field, Object? value) {
  final mine = _mine[doc.firestore]?[doc.path];
  return mine != null &&
      mine.containsKey(field) &&
      jsonEquals(mine[field], value);
}

/// Someone else saved another version of the text this edit changed. Nothing
/// was written; the text is still with whoever made the edit.
class EditClash extends ApiError {
  EditClash(Iterable<String> what, {bool canInsist = false})
    : super(
        type: ErrorType.validation,
        message:
            'Someone else changed the ${what.join(', ')} too. '
            '${canInsist ? 'Save again to replace their version.' : 'Copy yours, then open it again to see their version.'}',
      );
}

/// Texts of a document that cannot be joined: when both sides changed one,
/// the second one is asked.
///
/// The first save ends in an [EditClash]. Saving the same edit again means
/// "yes, replace it", unless the other side changed the text once more.
class AskAboutTexts {
  const AskAboutTexts(this.words, {required this.before, required this.after});

  /// Field to its name for the user: `eventLocation` is the "venue".
  final Map<String, String> words;
  final Json before;
  final Json after;

  /// Per database: what each document's user was told the others wrote.
  static final _told = Expando<Map<String, Json>>();

  void _check(DocumentReference<Json> doc, Json current) {
    final told = _told[doc.firestore] ??= {};
    final clash = {
      for (final field in words.keys)
        // Some versions store an empty text, some store none.
        if (bothChanged(
              before[field] ?? '',
              after[field] ?? '',
              current[field] ?? '',
            ) &&
            !savedHere(doc, field, current[field]))
          field: current[field],
    };
    if (clash.isNotEmpty && !jsonEquals(clash, told[doc.path])) {
      told[doc.path] = clash;
      throw EditClash(clash.keys.map((f) => words[f]!), canInsist: true);
    }
    rememberSaved(doc, {
      for (final field in words.keys)
        if (!jsonEquals(before[field], after[field])) field: after[field],
    });
  }

  void _saved(DocumentReference<Json> doc) =>
      _told[doc.firestore]?.remove(doc.path);
}

// ---- Saving ----

/// Counts the edits of a document. None (an older document) means "unknown",
/// never "changed". App versions that save whole documents leave it as it is,
/// so an equal number does not prove that nothing changed: what clashes is
/// always found by comparing the contents.
const revisionField = 'rev';

/// The revision an edit was made on. With it the server is able to refuse an
/// edit that waited on a phone while others saved; [savePatch] then puts the
/// edit on top of the newest copy.
const editedRevisionField = 'revOf';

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
/// as a plain update: they never carry an older copy of anything else. What
/// it cannot see is a list or text someone else changes before the queue is
/// sent: of those the queued version stays.
///
/// [changes] can run more than once; when it returns nothing, nothing is
/// written. A document that is gone is written again from [restore]; without
/// one that is an error. [ask] names the texts to ask about.
///
/// [alongside] gives documents to store together with the edit, or not at all.
/// It is asked right after each run of [changes].
///
/// [numbered] is false where the rules let an edit touch nothing else.
Future<void> savePatch({
  required DocumentReference<Json> doc,
  required Map<String, Object?> Function(Json? current) changes,
  AskAboutTexts? ask,
  Json? restore,
  Map<DocumentReference<Json>, Json> Function()? alongside,
  bool numbered = true,
}) => _Patch(doc, changes, ask, restore, alongside, numbered).save();

class _Patch {
  _Patch(
    this.doc,
    this.changes,
    this.ask,
    this.restore,
    this.alongside,
    this.numbered,
  );

  final DocumentReference<Json> doc;
  final Map<String, Object?> Function(Json? current) changes;
  final AskAboutTexts? ask;
  final Json? restore;
  final Map<DocumentReference<Json>, Json> Function()? alongside;
  bool numbered;

  /// Per database: the last edit of each document that is on its way.
  static final _turns = Expando<Map<String, Future<void>>>();

  /// Edits of one document go one at a time: each must see the one before it,
  /// or two quick changes to one list would lose a change.
  Future<void> save() async {
    final turns = _turns[doc.firestore] ??= {};
    final path = doc.path;
    final before = turns[path];
    final turn = Completer<void>();
    turns[path] = turn.future;
    if (before != null) await before;
    final ({Future<void> ack}) sent;
    try {
      sent = await _send();
    } finally {
      if (identical(turns[path], turn.future)) turns.remove(path);
      turn.complete();
    }
    await sent.ack;
    ask?._saved(doc);
  }

  /// Ends once the edit is stored or queued; `ack` is the server's answer.
  Future<({Future<void> ack})> _send() async {
    // The server does not know this phone's queued writes yet, and they would
    // land on top of an edit made there: then this edit joins the queue.
    final waiting = (await _cached())?.metadata.hasPendingWrites ?? false;
    if (!waiting && !await _isOffline() && await _store()) {
      return (ack: Future<void>.value());
    }
    final current = (await _cached())?.data();
    final fields = _fields(current, queued: true);
    if (fields.isEmpty) return (ack: Future<void>.value());
    // Not awaited in here: offline it completes only after reconnecting.
    return (ack: _answer(_queue(fields), current));
  }

  Future<void> _queue(Map<String, Object?> fields) {
    if (alongside == null) return doc.update(fields);
    final batch = doc.firestore.batch()..update(doc, fields);
    alongside!().forEach(batch.set);
    return batch.commit();
  }

  /// Writes on top of the server's copy. False when there is no such copy to
  /// be had: no connection, or this user may not read it.
  Future<bool> _store() async {
    var read = false;
    var givenUp = false;
    final transaction = doc.firestore.runTransaction<void>((tx) async {
      final current = (await tx.get(doc)).data();
      // Too late: the edit has been queued instead.
      if (givenUp) throw TimeoutException('Edit already queued');
      read = true;
      if (current != null) {
        final fields = _fields(current);
        if (fields.isNotEmpty) {
          tx.update(doc, fields);
          alongside?.call().forEach(tx.set);
        }
      } else if (restore != null) {
        tx.set(doc, restore!);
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
      return true;
    } on TimeoutException {
      return false;
    } on FirebaseException catch (e) {
      final offline = e.code == 'unavailable' || e.code == 'deadline-exceeded';
      final mayNotRead = !read && e.code == 'permission-denied';
      if (!offline && !mayNotRead) rethrow;
      // Whoever may not read the document may not write the number either.
      if (mayNotRead) numbered = false;
      return false;
    }
  }

  /// The answer to a queued edit. A server that checks [editedRevisionField]
  /// refuses one that is out of date; it is then made again on the newest
  /// copy, where lists are joined and the same text is asked about.
  Future<void> _answer(Future<void> write, Json? current) async {
    try {
      await write;
    } on FirebaseException catch (e) {
      final checked = numbered && current != null;
      if (!checked || e.code != 'permission-denied' || !await _store()) rethrow;
    }
  }

  Map<String, Object?> _fields(Json? current, {bool queued = false}) {
    if (current != null) ask?._check(doc, current);
    final fields = changes(current);
    // Without a copy the revision is unknown.
    if (fields.isEmpty || current == null || !numbered) return fields;
    final revision = (current[revisionField] as num?)?.toInt();
    return {
      ...fields,
      revisionField: queued ? FieldValue.increment(1) : (revision ?? 0) + 1,
      editedRevisionField: revision,
    };
  }

  Future<DocumentSnapshot<Json>?> _cached() async {
    try {
      return await doc.get(const GetOptions(source: Source.cache));
    } on FirebaseException {
      return null; // Not on this phone.
    }
  }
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
