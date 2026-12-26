// Firestore marks these types sealed; the fakes supply only what the Lab uses.
// ignore_for_file: subtype_of_sealed_class
import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flutter_test/flutter_test.dart';

/// One stored Song Lab entry, whatever path leads to it: [server] is what
/// other devices see, [cache] what this device knows. Offline writes reach
/// only the cache, and their futures stay open until [reconnect].
class FakeLabFirestore extends Fake implements FirebaseFirestore {
  FakeLabFirestore(SongLabEntry? entry)
    : server = entry == null ? null : _copy(entry.toJson()),
      cache = entry == null ? null : _copy(entry.toJson());

  Map<String, dynamic>? server;
  Map<String, dynamic>? cache;
  bool offline = false;

  /// The server refuses every write, as for a removed member.
  bool writesRefused = false;

  /// Every update or merged set, as sent.
  final writes = <Map<Object, Object?>>[];
  final queued = <(Map<Object, Object?>, Completer<void>)>[];
  int transactions = 0;

  SongLabEntry get stored => SongLabEntry.fromJson(_copy(server!));

  /// Another device saves [entry]; this device's cache does not know yet.
  void saveElsewhere(SongLabEntry entry) => server = _copy(entry.toJson());

  void reconnect() {
    offline = false;
    for (final (data, ack) in queued) {
      if (writesRefused) {
        ack.completeError(_refusal);
        continue;
      }
      _apply(server ??= {}, data);
      ack.complete();
    }
    queued.clear();
    cache = _copy(server!);
  }

  Future<void> write(Map<Object, Object?> data) {
    writes.add(data);
    if (offline) {
      _apply(cache ??= {}, data);
      final ack = Completer<void>();
      queued.add((data, ack));
      return ack.future;
    }
    if (writesRefused) return Future.error(_refusal);
    _apply(server ??= {}, data);
    cache = _copy(server!);
    return Future.value();
  }

  static final _refusal = FirebaseException(
    plugin: 'cloud_firestore',
    code: 'permission-denied',
  );

  static Map<String, dynamic> _copy(Map<String, dynamic> json) =>
      jsonDecode(jsonEncode(json)) as Map<String, dynamic>;

  static void _apply(Map<String, dynamic> doc, Map<Object, Object?> data) {
    data.forEach((key, value) {
      final path = (key as String).split('.');
      var map = doc;
      for (final part in path.take(path.length - 1)) {
        map = map[part] as Map<String, dynamic>;
      }
      if (value == FieldValue.delete()) {
        map.remove(path.last);
      } else {
        map[path.last] = jsonDecode(jsonEncode(value));
      }
    });
  }

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _Collection(this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    transactions++;
    if (offline) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    return transactionHandler(_Transaction(this));
  }
}

class _Collection extends Fake
    implements CollectionReference<Map<String, dynamic>> {
  _Collection(this.db);
  final FakeLabFirestore db;

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _Doc(db);
}

class _Doc extends Fake implements DocumentReference<Map<String, dynamic>> {
  _Doc(this.db);
  final FakeLabFirestore db;

  @override
  FirebaseFirestore get firestore => db;

  @override
  String get path => 'entry';

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _Collection(db);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([
    GetOptions? options,
  ]) async => db.offline || options?.source == Source.cache
      ? _Snapshot(db.cache, pending: db.queued.isNotEmpty)
      : _Snapshot(db.server);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) =>
      db.write(data);

  @override
  Future<void> update(Map<Object, Object?> data) => db.write(data);
}

class _Snapshot extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Snapshot(Map<String, dynamic>? data, {this.pending = false})
    : _data = data == null ? null : FakeLabFirestore._copy(data);
  final Map<String, dynamic>? _data;
  final bool pending;

  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic>? data() => _data;
  @override
  SnapshotMetadata get metadata => _Metadata(hasPendingWrites: pending);
}

class _Metadata extends Fake implements SnapshotMetadata {
  _Metadata({required this.hasPendingWrites});
  @override
  final bool hasPendingWrites;
}

class _Transaction extends Fake implements Transaction {
  _Transaction(this.db);
  final FakeLabFirestore db;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async => _Snapshot(db.server) as DocumentSnapshot<T>;

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    if (db.writesRefused) throw FakeLabFirestore._refusal;
    unawaited(db.write(data));
    return this;
  }
}
