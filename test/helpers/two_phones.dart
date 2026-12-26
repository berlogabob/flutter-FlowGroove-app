// A tiny in-memory Firestore shared by several phones, for tests about two
// people changing the same document. Only what the repositories use.
//
// Each [FakePhone] has its own copy of the documents and its own switch for
// the connection. Offline, a write lands in the phone's own copy and waits in
// a queue; [FakePhone.reconnect] sends the queue, exactly as it was written.

// ignore_for_file: subtype_of_sealed_class

import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
// ignore: depend_on_referenced_packages
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart'
    show FieldValuePlatform;
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:cloud_firestore_platform_interface/src/method_channel/method_channel_field_value.dart'
    show FieldValueType, MethodChannelFieldValue;
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/repositories/setlist_repository.dart';
import 'package:flowgroove/services/firestore_service.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart' show when;

import 'mocks.mocks.dart';

typedef Json = Map<String, dynamic>;

Json _copy(Json data) => jsonDecode(jsonEncode(data)) as Json;

class FakeServer {
  final docs = <String, Json>{};

  /// Set to refuse an edit made on an older revision than the stored one, as
  /// the database rules can.
  bool checksRevision = false;

  /// isMadeOnStoredCopy() in firestore.rules.
  bool _refuses(Json? before, Json? after) =>
      checksRevision &&
      before != null &&
      after?['rev'] != null &&
      after!['rev'] != before['rev'] &&
      after['revOf'] != before['rev'];

  void put(String path, Json data) => docs[path] = _copy(data);
}

class FakePhone extends Fake implements FirebaseFirestore {
  FakePhone(this.server) {
    sync();
  }

  final FakeServer server;
  final local = <String, Json>{};
  final _queue = <(void Function(Map<String, Json>), Completer<void>)>[];
  bool online = true;

  /// Bodies of every write this phone made, newest last.
  final writes = <Json>[];

  /// Connected, but the server never answers.
  bool serverSilent = false;

  /// Set to refuse reads of the current document, as for an invited guest.
  bool readsRefused = false;

  /// With [readsRefused]: the copy from before that is still on this phone.
  bool keepsOldCopy = false;

  /// Set to have the server refuse every write, as for a removed member.
  bool writesRefused = false;

  void _send(void Function(Map<String, Json>) apply) {
    if (writesRefused) throw _error('permission-denied');
    final before = {for (final e in server.docs.entries) e.key: _copy(e.value)};
    apply(server.docs);
    if (before.keys.any((p) => server._refuses(before[p], server.docs[p]))) {
      // All documents of the write or none.
      server.docs
        ..clear()
        ..addAll(before);
      throw _error('permission-denied');
    }
  }

  /// The app is closed and started again: the queue is still there, but nobody
  /// hears the answers any more.
  FakePhone restarted() => FakePhone(server)
    ..online = online
    ..local.clear()
    ..local.addAll(local)
    .._queue.addAll([
      for (final (apply, _) in _queue)
        (apply, Completer<void>()..future.ignore()),
    ]);

  @override
  Future<void> waitForPendingWrites() =>
      Future.wait([for (final (_, done) in _queue) done.future])
          .then((_) {}, onError: (_) {});

  @override
  DocumentReference<Json> doc(String documentPath) =>
      _Document(this, documentPath);

  /// This phone receives what the server holds now.
  void sync() {
    local
      ..clear()
      ..addAll({for (final e in server.docs.entries) e.key: _copy(e.value)});
  }

  /// Back online: the queued writes reach the server in order.
  void reconnect() {
    online = true;
    final queue = [..._queue];
    _queue.clear();
    for (final (apply, done) in queue) {
      try {
        _send(apply);
        done.complete();
      } on FirebaseException catch (e) {
        done.completeError(e);
      }
    }
    sync();
  }

  Future<void> _write(Json body, void Function(Map<String, Json>) apply) {
    writes.add(body);
    if (local.isNotEmpty) {
      try {
        apply(local);
      } on FirebaseException catch (_) {}
    }
    if (!online) {
      final done = Completer<void>();
      _queue.add((apply, done));
      return done.future;
    }
    return Future.sync(() => _send(apply));
  }

  @override
  CollectionReference<Json> collection(String collectionPath) =>
      _Collection(this, collectionPath);

  @override
  WriteBatch batch() => _Batch(this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    if (serverSilent) return Completer<T>().future;
    if (!online) throw _error('unavailable');
    final transaction = _Transaction(this);
    final result = await transactionHandler(transaction);
    transaction.pending.forEach(_send);
    return result;
  }
}

FirebaseException _error(String code) =>
    FirebaseException(plugin: 'cloud_firestore', code: code);

class _Collection extends Fake implements CollectionReference<Json> {
  _Collection(this.phone, this.path);

  final FakePhone phone;
  @override
  final String path;

  @override
  DocumentReference<Json> doc([String? path]) =>
      _Document(phone, '${this.path}/${path ?? 'auto-${_nextId++}'}');

  static var _nextId = 0;
}

class _Document extends Fake implements DocumentReference<Json> {
  _Document(this.phone, this.path);

  final FakePhone phone;
  @override
  final String path;

  @override
  String get id => path.split('/').last;

  @override
  FirebaseFirestore get firestore => phone;

  @override
  CollectionReference<Json> collection(String collectionPath) =>
      _Collection(phone, '$path/$collectionPath');

  @override
  Future<DocumentSnapshot<Json>> get([GetOptions? options]) async {
    final fromCache = options?.source == Source.cache;
    if (phone.readsRefused && !(fromCache && phone.keepsOldCopy)) {
      throw _error(fromCache ? 'unavailable' : 'permission-denied');
    }
    if (!fromCache && !phone.online) throw _error('unavailable');
    return _Snapshot(
      id,
      (fromCache ? phone.local : phone.server.docs)[path],
      waiting: phone._queue.isNotEmpty,
    );
  }

  @override
  Future<void> set(Json data, [SetOptions? options]) => phone._write(
    data,
    (docs) => _set(docs, path, data, merge: options?.merge ?? false),
  );

  @override
  Future<void> delete() => phone._write({}, (docs) => docs.remove(path));

  @override
  Future<void> update(Map<Object, Object?> data) =>
      phone._write(data.cast<String, dynamic>(), (docs) {
        _update(docs, path, data.cast<String, Object?>());
      });
}

class _Batch extends Fake implements WriteBatch {
  _Batch(this.phone);

  final FakePhone phone;
  final _writes = <void Function(Map<String, Json>)>[];
  final _bodies = <Json>[];

  @override
  void update<T>(DocumentReference<T> document, T data) {
    final body = data as Json;
    _bodies.add(body);
    _writes.add((docs) => _update(docs, document.path, body));
  }

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {
    _bodies.add(data as Json);
    _writes.add((docs) => _set(docs, document.path, data, merge: false));
  }

  /// One entry in [FakePhone.writes]: the first document's.
  @override
  Future<void> commit() => phone._write(_bodies.first, (docs) {
    for (final write in _writes) {
      write(docs);
    }
  });
}

class _Transaction extends Fake implements Transaction {
  _Transaction(this.phone);

  final FakePhone phone;
  final pending = <void Function(Map<String, Json>)>[];

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async {
    if (phone.readsRefused) throw _error('permission-denied');
    return _Snapshot(
      documentReference.id,
      phone.server.docs[documentReference.path],
    ) as DocumentSnapshot<T>;
  }

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    final body = data.cast<String, Object?>();
    phone.writes.add(body);
    pending.add((docs) => _update(docs, documentReference.path, body));
    return this;
  }

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    final body = data as Json;
    phone.writes.add(body);
    pending.add(
      (docs) => _set(
        docs,
        documentReference.path,
        body,
        merge: options?.merge ?? false,
      ),
    );
    return this;
  }
}

class _Snapshot extends Fake implements DocumentSnapshot<Json> {
  _Snapshot(this.id, Json? data, {this.waiting = false})
    : _data = data == null ? null : _copy(data);

  @override
  final String id;
  final Json? _data;

  /// This phone has writes the server does not know yet.
  final bool waiting;

  @override
  SnapshotMetadata get metadata => _Metadata(waiting);

  @override
  bool get exists => _data != null;

  @override
  Json? data() => _data;
}

class _Metadata extends Fake implements SnapshotMetadata {
  _Metadata(this.hasPendingWrites);

  @override
  final bool hasPendingWrites;
}

void _set(
  Map<String, Json> docs,
  String path,
  Json data, {
  required bool merge,
}) {
  final body = _copy(data);
  final old = docs[path];
  docs[path] = merge && old != null ? _deepMerge(old, body) : body;
}

Json _deepMerge(Json old, Json body) => {
  ...old,
  for (final e in body.entries)
    e.key: old[e.key] is Map && e.value is Map
        ? _deepMerge(Json.from(old[e.key] as Map), Json.from(e.value as Map))
        : e.value,
};

const _increment = FieldValueType.incrementInteger;

MethodChannelFieldValue _delegate(FieldValue value) =>
    FieldValuePlatform.getDelegate(value) as MethodChannelFieldValue;

void _update(Map<String, Json> docs, String path, Map<String, Object?> data) {
  final doc = docs[path];
  if (doc == null) throw _error('not-found');
  for (final MapEntry(:key, :value) in data.entries) {
    final parts = key.split('.');
    var target = doc;
    for (final part in parts.take(parts.length - 1)) {
      if (target[part] is! Map) target[part] = <String, dynamic>{};
      target = target[part] as Json;
    }
    if (value is FieldValue && _delegate(value).type == _increment) {
      target[parts.last] =
          (target[parts.last] as int? ?? 0) + (_delegate(value).value as int);
    } else if (value == FieldValue.delete()) {
      target.remove(parts.last);
    } else if (value is FieldValue) {
      final union = _delegate(value);
      assert(union.type == FieldValueType.arrayUnion);
      target[parts.last] = {
        ...?target[parts.last] as List?,
        ...union.value as List,
      }.toList();
    } else {
      target[parts.last] = jsonDecode(jsonEncode(value));
    }
  }
}

/// What the device says about its network. "wifi" while [FakePhone.online] is
/// false is the common bad case: connected, but nothing gets through.
void deviceNetwork(String state) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (call) async => [state],
      );
}

MockFirebaseAuth signedIn([String uid = 'u1']) {
  final user = MockUser();
  when(user.uid).thenReturn(uid);
  final auth = MockFirebaseAuth();
  when(auth.currentUser).thenReturn(user);
  return auth;
}

/// The app's FirestoreService over a given repository; the real one can only
/// be built on a live Firebase app.
class ServiceOver extends Fake implements FirestoreService {
  ServiceOver(this.setlists);

  final SetlistRepository setlists;

  @override
  Future<void> saveSetlist(Setlist setlist, {String? uid}) =>
      setlists.saveSetlist(setlist, uid: uid);

  @override
  Future<void> saveBandSetlist(Setlist setlist, String bandId) =>
      setlists.saveBandSetlist(setlist, bandId);

  @override
  Future<void> deleteSetlist(String setlistId, {String? uid}) =>
      setlists.deleteSetlist(setlistId, uid: uid);

  @override
  Future<void> deleteBandSetlist(String bandId, String setlistId) =>
      setlists.deleteBandSetlist(bandId, setlistId);

  @override
  Future<void> restoreSetlist(Setlist setlist, {String? bandId, String? uid}) =>
      restoreSetlistIn(setlists, setlist, bandId: bandId, uid: uid);

  @override
  Future<void> updateEventKitArea({
    required String setlistId,
    required String area,
    required Object? value,
    String? bandId,
    String? uid,
  }) => setlists.updateEventKitArea(
    setlistId: setlistId,
    area: area,
    value: value,
    bandId: bandId,
    uid: uid,
  );
}
