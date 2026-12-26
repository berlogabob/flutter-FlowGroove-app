import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
// ignore: depend_on_referenced_packages
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart'
    show FieldValuePlatform;
// ignore: depend_on_referenced_packages, implementation_imports
import 'package:cloud_firestore_platform_interface/src/method_channel/method_channel_field_value.dart'
    show FieldValueType, MethodChannelFieldValue;
import 'package:mockito/mockito.dart';

typedef _Json = Map<String, dynamic>;

/// A small in-memory Firestore: enough of the write rules (merge, mergeFields,
/// field paths, arrayUnion, transactions) to test what a repository really
/// leaves in a document.
///
/// With [offline] on, writes land in [docs] (the phone's own copy) but are
/// never acknowledged, a read of an unknown document fails and so does a
/// transaction.
class FakeFirestore extends Fake implements FirebaseFirestore {
  /// Document path to data.
  final docs = <String, _Json>{};
  bool offline = false;
  var _nextId = 0;

  @override
  CollectionReference<_Json> collection(String collectionPath) =>
      _Collection(this, collectionPath);

  @override
  WriteBatch batch() => _Batch(this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    if (offline) throw _unavailable();
    final transaction = _Transaction();
    final result = await transactionHandler(transaction);
    for (final write in transaction.writes) {
      write();
    }
    return result;
  }

  Future<void> _acknowledge() =>
      offline ? Completer<void>().future : Future<void>.value();
}

FirebaseException _unavailable() =>
    FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');

// ignore: subtype_of_sealed_class
class _Collection extends Fake implements CollectionReference<_Json> {
  _Collection(this.db, this.path);

  final FakeFirestore db;
  @override
  final String path;

  @override
  DocumentReference<_Json> doc([String? path]) =>
      _Doc(db, '${this.path}/${path ?? 'auto-${db._nextId++}'}');

  /// The order is the one the documents were stored in.
  @override
  Query<_Json> orderBy(Object field, {bool descending = false}) => this;

  @override
  Query<_Json> limit(int limit) => this;

  /// Only used by the repository to look documents up by id; the caller picks
  /// what it needs from the result.
  @override
  Query<_Json> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) => this;

  @override
  Stream<QuerySnapshot<_Json>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) => Stream.fromFuture(get());

  @override
  Future<QuerySnapshot<_Json>> get([GetOptions? options]) async => _Query([
    for (final key in db.docs.keys)
      if (key.startsWith('$path/') &&
          !key.substring(path.length + 1).contains('/'))
        _Snapshot(_Doc(db, key)),
  ]);
}

class _Query extends Fake implements QuerySnapshot<_Json> {
  _Query(this.docs);

  @override
  final List<QueryDocumentSnapshot<_Json>> docs;
}

// ignore: subtype_of_sealed_class
class _Doc extends Fake implements DocumentReference<_Json> {
  _Doc(this.db, this.path);

  final FakeFirestore db;
  @override
  final String path;

  @override
  FirebaseFirestore get firestore => db;

  @override
  String get id => path.split('/').last;

  @override
  CollectionReference<_Json> collection(String collectionPath) =>
      _Collection(db, '$path/$collectionPath');

  @override
  Future<DocumentSnapshot<_Json>> get([GetOptions? options]) async {
    final fromCache = options?.source == Source.cache;
    if ((fromCache || db.offline) && db.docs[path] == null) {
      throw _unavailable();
    }
    return _Snapshot(this);
  }

  @override
  Future<void> set(_Json data, [SetOptions? options]) {
    write(data, options);
    return db._acknowledge();
  }

  @override
  Future<void> update(Map<Object, Object?> data) async {
    change(data);
    await db._acknowledge();
  }

  @override
  Future<void> delete() {
    db.docs.remove(path);
    return db._acknowledge();
  }

  void write(_Json data, [SetOptions? options]) {
    final old = db.docs[path] ?? <String, dynamic>{};
    final copy = _copy(data)! as _Json;
    final fields = options?.mergeFields;
    if (options?.merge ?? false) {
      db.docs[path] = _mergeInto(old, copy);
    } else if (fields != null) {
      db.docs[path] = <String, dynamic>{
        ...old,
        for (final field in fields)
          field.components.single: copy[field.components.single],
      };
    } else {
      db.docs[path] = copy;
    }
  }

  void change(Map<Object, Object?> data) {
    final doc = db.docs[path];
    if (doc == null) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'not-found');
    }
    for (final entry in data.entries) {
      final parts = (entry.key as String).split('.');
      var target = doc;
      for (final part in parts.take(parts.length - 1)) {
        target = (target[part] ??= <String, dynamic>{}) as _Json;
      }
      if (entry.value == FieldValue.delete()) {
        target.remove(parts.last);
      } else {
        target[parts.last] = _resolve(target[parts.last], entry.value);
      }
    }
  }
}

// ignore: subtype_of_sealed_class
class _Snapshot extends Fake implements QueryDocumentSnapshot<_Json> {
  _Snapshot(this.reference)
    : _data = _copy(reference.db.docs[reference.path]) as _Json?;

  @override
  final _Doc reference;
  final _Json? _data;

  @override
  String get id => reference.id;

  @override
  bool get exists => _data != null;

  @override
  _Json data() => _data!;

  @override
  SnapshotMetadata get metadata => _Metadata();
}

class _Metadata extends Fake implements SnapshotMetadata {
  @override
  bool get hasPendingWrites => false;
}

class _Batch extends Fake implements WriteBatch {
  _Batch(this.db);

  final FakeFirestore db;
  final _writes = <void Function()>[];

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) =>
      _writes.add(() => (document as _Doc).write(data as _Json, options));

  @override
  void update<T>(DocumentReference<T> document, T data) => _writes.add(
    () => (document as _Doc).change(data as Map<Object, Object?>),
  );

  @override
  Future<void> commit() {
    for (final write in _writes) {
      write();
    }
    return db._acknowledge();
  }
}

class _Transaction extends Fake implements Transaction {
  final writes = <void Function()>[];

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async => _Snapshot(documentReference as _Doc) as DocumentSnapshot<T>;

  @override
  Transaction set<T>(
    DocumentReference<T> documentReference,
    T data, [
    SetOptions? options,
  ]) {
    writes.add(() => (documentReference as _Doc).write(data as _Json, options));
    return this;
  }

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    writes.add(() => (documentReference as _Doc).change(data));
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    final doc = documentReference as _Doc;
    writes.add(() => doc.db.docs.remove(doc.path));
    return this;
  }
}

Object? _resolve(Object? old, Object? value) {
  if (value is! FieldValue) return _copy(value);
  final delegate =
      FieldValuePlatform.getDelegate(value) as MethodChannelFieldValue;
  if (delegate.type == FieldValueType.incrementInteger) {
    return (old as int? ?? 0) + (delegate.value as int);
  }
  if (delegate.type != FieldValueType.arrayUnion) {
    throw UnimplementedError('${delegate.type}');
  }
  return <dynamic>{
    ...old is List ? old : const <dynamic>[],
    ...delegate.value as List,
  }.toList();
}

_Json _mergeInto(_Json old, _Json data) => <String, dynamic>{
  ...old,
  for (final entry in data.entries)
    entry.key: entry.value is _Json && old[entry.key] is _Json
        ? _mergeInto(old[entry.key] as _Json, entry.value as _Json)
        : entry.value,
};

Object? _copy(Object? value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        entry.key as String: _copy(entry.value),
    };
  }
  if (value is List) return <dynamic>[for (final item in value) _copy(item)];
  return value;
}
