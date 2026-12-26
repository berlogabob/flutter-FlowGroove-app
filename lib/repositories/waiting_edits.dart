/// Edits that waited in Firestore's queue when the app was closed.
///
/// After a restart Firestore still sends them, but nobody hears the answer.
/// So [savePatch] keeps each one on the phone until it is answered, and
/// [resendWaitingEdits] looks after a start what became of those left over.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'doc_patch.dart';

/// One queued edit: the changed fields as they were and as the user left them.
/// A field that was not there or was removed is missing from the map.
class WaitingEdit {
  WaitingEdit._(
    this._account,
    this._id,
    this.path,
    this.what,
    this.base,
    this.ours,
    this.alongside,
  );

  final String _account;
  final int _id;
  final String path;

  /// For the user: `Setlist "Friday"`.
  final String what;
  final Json base;
  final Json ours;

  /// Documents stored together with the edit, by path.
  final Json alongside;

  String get id => '$_id';
  Set<String> get fields => {...base.keys, ...ours.keys};

  /// Written by this run of the app, so [savePatch] still hears the answer.
  bool get isHeard => _heard.contains(_id);

  static final _heard = <int>{};
  static int _lastId = 0;

  /// The app was closed: nobody hears the answers any more.
  @visibleForTesting
  static void restart() => _heard.clear();

  // One entry for each edit: two tabs of a browser share this storage, and
  // must not write over each other's list.
  static String _prefix(String account) => 'waiting_edit.$account.';
  String get _key => '${_prefix(_account)}$_id';

  /// The storing that has begun; [forget] must not come before it.
  Future<void> _stored = Future.value();

  static WaitingEdit? keep({
    required String? account,
    required DocumentReference<Json> doc,
    required Iterable<String> fields,
    required Json before,
    required Json? after,
    required Map<DocumentReference<Json>, Json> alongside,
  }) {
    if (account == null || after == null) return null;
    final paths = [
      for (final field in fields)
        if (field != revisionField && field != editedRevisionField) field,
    ];
    // Read from the phone's copy: there FieldValues have become plain values.
    Json pick(Json copy) => {
      for (final path in paths)
        if (_find(copy, path) case (final value,)) path: value,
    };
    _lastId = max(_lastId + 1, DateTime.now().microsecondsSinceEpoch);
    final edit = WaitingEdit._(
      account,
      _lastId,
      doc.path,
      _nameOf(doc.path, after),
      pick(before),
      pick(after),
      {for (final MapEntry(:key, :value) in alongside.entries) key.path: value},
    );
    _heard.add(edit._id);
    edit._stored = edit._store();
    return edit;
  }

  Future<void> _store() async {
    try {
      final text = jsonEncode({
        'path': path,
        'what': what,
        'base': base,
        'ours': ours,
        'alongside': alongside,
      }, toEncodable: _encode);
      await (await SharedPreferences.getInstance()).setString(_key, text);
    } catch (e) {
      debugPrint('[WaitingEdit] not kept: $e');
    }
  }

  Future<void> forget() async {
    await _stored;
    try {
      await (await SharedPreferences.getInstance()).remove(_key);
      _heard.remove(_id);
    } catch (e) {
      debugPrint('[WaitingEdit] still kept: $e');
    }
  }

  /// All kept edits of [account], oldest first.
  static Future<List<WaitingEdit>> _load(String account) async {
    final edits = <WaitingEdit>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      final prefix = _prefix(account);
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(prefix)) continue;
        try {
          final json =
              jsonDecode(prefs.getString(key)!, reviver: _decode) as Json;
          edits.add(
            WaitingEdit._(
              account,
              int.parse(key.substring(prefix.length)),
              json['path'] as String,
              json['what'] as String,
              json['base'] as Json,
              json['ours'] as Json,
              json['alongside'] as Json,
            ),
          );
        } catch (e) {
          debugPrint('[WaitingEdit] $key cannot be read: $e');
        }
      }
    } catch (e) {
      debugPrint('[WaitingEdit] cannot be read: $e');
    }
    return edits..sort((a, b) => a._id.compareTo(b._id));
  }

  static const _time = r'$time';

  /// Values JSON does not know. Anything else than a time becomes text: it
  /// then equals nothing on the server, so the user gets to see it.
  static Object _encode(Object? value) => switch (value) {
    DateTime() => _encode(Timestamp.fromDate(value)),
    Timestamp() => {
      _time: [value.seconds, value.nanoseconds],
    },
    _ => '$value',
  };

  static Object? _decode(Object? key, Object? value) => switch (value) {
    {_time: [final int seconds, final int nanoseconds]} => Timestamp(
      seconds,
      nanoseconds,
    ),
    _ => value,
  };

  static String _nameOf(String path, Json copy) {
    final parts = path.split('/');
    final kind = switch (parts[parts.length - 2]) {
      'songs' => 'Song',
      'setlists' => 'Setlist',
      'rehearsals' => 'Rehearsal',
      'bands' => 'Band',
      _ => 'Change',
    };
    final name =
        _find(copy, 'materialized.title') ??
        _find(copy, 'title') ??
        _find(copy, 'name');
    return name == null ? kind : '$kind "${name.$1}"';
  }
}

/// The value at [path] (`materialized.notes`); null when there is none.
(Object?,)? _find(Json copy, String path) {
  Object? value = copy;
  for (final part in path.split('.')) {
    if (value is! Map || !value.containsKey(part)) return null;
    value = value[part];
  }
  return (value,);
}

/// Looks what became of the edits [account] made before the app was closed,
/// once Firestore has sent its queue. What the server took is forgotten, what
/// it refused is made again on the newest copy. A value someone else changed
/// too stays theirs, and [handOver] gets the user's own one.
///
/// Throws when there is no connection: call it again later. Without one the
/// future may also not end for a long time, so do not wait for it. It stops as
/// soon as [signedIn] says that the account is gone.
Future<void> resendWaitingEdits({
  required String account,
  required FirebaseFirestore Function() firestore,
  required bool Function() signedIn,
  required Future<void> Function({
    required String id,
    required String what,
    required String text,
  })
  handOver,
}) async {
  if ((await WaitingEdit._load(account)).every((e) => e.isHeard)) return;
  await firestore().waitForPendingWrites();
  final all = <String, List<WaitingEdit>>{};
  for (final edit in await WaitingEdit._load(account)) {
    (all[edit.path] ??= []).add(edit);
  }
  for (final MapEntry(key: path, value: edits) in all.entries) {
    final old = [
      for (final edit in edits)
        if (!edit.isHeard) edit,
    ];
    if (old.isEmpty) continue;
    if (!signedIn()) return;
    final lost = await _resend(firestore().doc(path), edits);
    if (lost.isNotEmpty) {
      await handOver(
        id: old.first.id,
        what: old.last.what,
        text: [
          for (final MapEntry(:key, :value) in lost.entries) _line(key, value),
        ].join('\n'),
      );
    }
    for (final edit in old) {
      await edit.forget();
    }
  }
}

/// The server will never take it, so waiting does not help.
const _final = {
  'permission-denied',
  'not-found',
  'invalid-argument',
  'failed-precondition',
};

/// Makes the [edits] of one document that the server does not have again.
/// Returns what the user must get back, by field.
Future<Json> _resend(
  DocumentReference<Json> doc,
  List<WaitingEdit> edits,
) async {
  Json everything() => _Resent(doc, const {}, edits, gone: true).lost;
  try {
    final stored = await doc.get(const GetOptions(source: Source.server));
    if (!stored.exists) return everything();
    late _Resent result;
    final reached = await patchOnServer(
      doc: doc,
      changes: (current) => (result = _Resent(doc, current!, edits)).fields,
      alongside: () => result.alongside,
    );
    if (!reached) throw FirebaseException(plugin: 'app', code: 'unavailable');
    return result.lost;
  } on FirebaseException catch (e) {
    if (!_final.contains(e.code)) rethrow;
    return everything();
  }
}

/// The edits of one document on top of its newest copy.
///
/// shortcut: an edit the server took and someone changed again before this
/// looks counts as refused; that is the moment between the queue being sent
/// and this check. Upgrade when edits have an id the server stores.
class _Resent {
  _Resent(this._doc, this._current, this._edits, {bool gone = false})
    : _gone = gone || _current['deletedAt'] != null {
    for (final edit in _edits) {
      if (!edit.isHeard) _add(edit);
    }
  }

  final DocumentReference<Json> _doc;
  final Json _current;
  final List<WaitingEdit> _edits;
  final bool _gone;

  final Map<String, Object?> fields = {};
  final lost = <String, Object?>{};
  final Map<DocumentReference<Json>, Json> alongside = {};

  /// Goes with an edit, says nothing by itself.
  static const _bookkeeping = {
    'updatedAt',
    'latestCommitId',
    'baseRevision',
    'libraryBaseRevision',
  };

  /// Made from another field, so the user has nothing to get back.
  static const _derived = {
    'songIds',
    'normalizedTitle',
    'normalizedArtist',
    'titleSoundex',
    'artistSoundex',
  };

  static String _name(String field) => field.split('.').last;

  Object? _now(String field) {
    if (!fields.containsKey(field)) return _find(_current, field)?.$1;
    final value = fields[field];
    return value is FieldValue ? null : value;
  }

  void _add(WaitingEdit edit) {
    final written = <String>{};
    void write(String field, Object? value) {
      fields[field] = value;
      written.add(field);
    }

    for (final field in edit.fields) {
      final name = _name(field);
      if (_bookkeeping.contains(name)) continue;
      // These two follow the field they repeat, below.
      if (name == 'songIds' && edit.fields.contains('items')) continue;
      final copy = field == 'delta.$name' ? 'materialized.$name' : field;
      if (copy != field && edit.fields.contains(copy)) continue;

      final now = _now(field);
      final ours = edit.ours[field];
      if (_isThere(field, now, since: edit)) continue;
      if (_gone && !edit.fields.contains('deletedAt')) {
        if (!_derived.contains(name)) lost[name] = ours;
        continue;
      }
      final Object? value;
      if (_same(now, edit.base[field])) {
        value = ours;
      } else if (_join(edit.base[field], ours, now) case (final joined,)) {
        value = joined;
      } else {
        if (!_derived.contains(name)) lost[name] = ours;
        continue;
      }
      if (name == 'candidateSlots' && _dropsConfirmed(edit, value, now)) {
        lost[name] = ours;
        continue;
      }
      lost.remove(name);
      final removed = value == null && !edit.ours.containsKey(field);
      write(field, removed ? FieldValue.delete() : value);
      if (field == 'items') {
        // As Setlist.toJson makes it.
        write('songIds', [
          for (final item in jsonList(value))
            if (item['type'] != 'break' && '${item['songId'] ?? ''}' != '')
              item['songId'],
        ]);
      }
      final delta = 'delta.$name';
      if (field == 'materialized.$name' && edit.fields.contains(delta)) {
        // No delta: the user took the catalog's value.
        final catalogs = !edit.ours.containsKey(delta) && _same(value, ours);
        write(delta, catalogs ? FieldValue.delete() : value);
      }
    }
    if (written.isEmpty) return;
    for (final field in edit.fields) {
      if (_bookkeeping.contains(_name(field))) {
        fields[field] = edit.ours.containsKey(field)
            ? edit.ours[field]
            : FieldValue.delete();
      }
    }
    for (final MapEntry(:key, :value) in edit.alongside.entries) {
      alongside[_doc.firestore.doc(key)] = value as Json;
    }
  }

  /// The server has it, or what the user made of it later.
  bool _isThere(String field, Object? now, {required WaitingEdit since}) =>
      savedHere(_doc, _name(field), now) ||
      _edits
          .skip(_edits.indexOf(since))
          .any((e) => e.fields.contains(field) && _same(now, e.ours[field]));

  /// A time someone just confirmed cannot be taken away unseen.
  bool _dropsConfirmed(WaitingEdit edit, Object? slots, Object? now) {
    const field = 'confirmedSlotId';
    final confirmed = edit.fields.contains(field)
        ? edit.ours[field]
        : _now(field);
    bool has(Object? list) => jsonList(list).any((s) => s['id'] == confirmed);
    return confirmed != null && has(now) && !has(slots);
  }
}

/// Some versions store an empty text, some store none.
bool _same(Object? a, Object? b) => jsonEquals(a ?? '', b ?? '');

/// [ours] and [theirs], both changed since [base], in one; null when one of
/// them would be lost by that.
(Object?,)? _join(Object? base, Object? ours, Object? theirs) {
  if (ours is Map && theirs is Map) {
    final was = base is Map ? Json.from(base) : <String, dynamic>{};
    for (final key in {...was.keys, ...ours.keys, ...theirs.keys}) {
      if (bothChanged(was[key], ours[key], theirs[key])) return null;
    }
    return (
      mergeFields(base: was, ours: Json.from(ours), theirs: Json.from(theirs)),
    );
  }
  if (ours is! List || theirs is! List) return null;
  final was = base is List ? base : const <Object?>[];
  final all = [...was, ...ours, ...theirs];
  if (all.every((e) => e is String)) {
    return (mergeNames(was.cast(), ours.cast(), theirs.cast()),);
  }
  if (!all.every((e) => e is Map && _idOf(e) != null)) return null;

  Map<String, Json> byId(List<Object?> list) => {
    for (final entry in jsonList(list)) _idOf(entry)!: entry,
  };
  final old = byId(was);
  final mine = byId(ours);
  final other = byId(theirs);
  for (final MapEntry(key: id, value: entry) in old.entries) {
    // One side took away what the other one changed.
    if (mine.containsKey(id) != other.containsKey(id) &&
        !jsonEquals(mine[id] ?? other[id], entry)) {
      return null;
    }
  }
  List<String> order(Map<String, Json> list) => [
    for (final id in list.keys)
      if (old.containsKey(id) && mine.containsKey(id) && other.containsKey(id))
        id,
  ];
  if (bothChanged(order(old), order(mine), order(other))) return null;
  var clash = false;
  final joined = mergeList(
    base: jsonList(was),
    ours: jsonList(ours),
    theirs: jsonList(theirs),
    idOf: (entry) => _idOf(entry)!,
    // A song both added to a setlist.
    sameAs: (entry) => switch (entry['songId']) {
      final String song when song.isNotEmpty => song,
      _ => null,
    },
    onBothChanged: (_) => clash = true,
  );
  return clash ? null : (joined,);
}

String? _idOf(Map<dynamic, dynamic> entry) {
  final id = entry['id'] ?? entry['url'];
  return id == null ? null : '$id';
}

// ---- As text for the user ----

final _idName = RegExp(r'(Uid|Id)s?$');

/// `ourKey` is "our key", `setlistId` is "setlist".
String _word(String field) => field
    .replaceFirst(_idName, '')
    .replaceAllMapped(RegExp('[A-Z]+'), (m) => ' ${m[0]!.toLowerCase()}');

String _line(String field, Object? value) =>
    '${_word(field)}: ${_idName.hasMatch(field) ? 'your choice' : _text(value)}';

String _text(Object? value) => switch (value) {
  null || '' || [] => '(empty)',
  Timestamp() => '${value.toDate()}',
  List() when value.any((e) => e is Map) => [
    for (final entry in value) '\n- ${_text(entry)}',
  ].join(),
  List() => value.map(_text).join(', '),
  Map() => [
    for (final MapEntry(:key, value: part) in value.entries)
      if (part != null &&
          part != '' &&
          key != 'id' &&
          key != 'colorValue' &&
          !_idName.hasMatch('$key'))
        '${_word('$key')}: ${_text(part)}',
  ].join(', '),
  _ => '$value',
};
