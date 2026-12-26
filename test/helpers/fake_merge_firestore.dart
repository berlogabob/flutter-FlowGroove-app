// The parts of Firestore a song merge touches, held in a map by document path.
// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flowgroove/models/setlist.dart';

typedef Json = Map<String, dynamic>;

class FakeMergeFirestore implements FirebaseFirestore {
  final Map<String, Json> docs = {};

  /// Every setlist written through a transaction, as stored afterwards.
  final List<Setlist> writtenSetlists = [];

  /// Collections whose reads fail, by the last part of their path.
  final Set<String> unreadable = {};

  /// Collections that refuse new documents, by the last part of their path.
  final Set<String> unwritable = {};

  void putSetlist(String uid, Setlist setlist) {
    docs['users/$uid/setlists/${setlist.id}'] = {
      ...setlist.toJson(),
      // Old documents have song ids only.
      if (setlist.items.isEmpty) 'items': <Json>[],
    };
  }

  List<String> songIdsOf(String uid, String setlistId) =>
      Setlist.fromJson(docs['users/$uid/setlists/$setlistId']!).effectiveItems
          .map((item) => item.songId)
          .toList();

  @override
  CollectionReference<Json> collection(String collectionPath) =>
      _Collection(this, collectionPath);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => transactionHandler(_Transaction(this));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Collection implements CollectionReference<Json> {
  _Collection(this.store, this.path);

  final FakeMergeFirestore store;

  @override
  final String path;

  @override
  DocumentReference<Json> doc([String? id]) =>
      _Document(store, '$path/${id ?? 'new-${store.docs.length}'}');

  @override
  Future<DocumentReference<Json>> add(Json data) async {
    if (store.unwritable.contains(path.split('/').last)) {
      throw FirebaseException(plugin: 'fake', code: 'permission-denied');
    }
    final ref = doc();
    store.docs[ref.path] = data;
    return ref;
  }

  @override
  Query<Json> limit(int limit) => this;

  @override
  Future<QuerySnapshot<Json>> get([GetOptions? options]) async {
    if (store.unreadable.contains(path.split('/').last)) {
      throw FirebaseException(plugin: 'fake', code: 'unavailable');
    }
    return _QuerySnapshot([
      for (final entry in store.docs.entries)
        if (entry.key.startsWith('$path/') &&
            !entry.key.substring(path.length + 1).contains('/'))
          _DocumentSnapshot(_Document(store, entry.key), entry.value),
    ]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Document implements DocumentReference<Json> {
  _Document(this.store, this.path);

  final FakeMergeFirestore store;

  @override
  final String path;

  @override
  String get id => path.split('/').last;

  @override
  CollectionReference<Json> collection(String collectionPath) =>
      _Collection(store, '$path/$collectionPath');

  @override
  Future<void> set(Json data, [SetOptions? options]) async {
    if (store.unwritable.contains(path.split('/').reversed.elementAt(1))) {
      throw FirebaseException(plugin: 'fake', code: 'permission-denied');
    }
    store.docs[path] = data;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QuerySnapshot implements QuerySnapshot<Json> {
  _QuerySnapshot(this.docs);

  @override
  final List<QueryDocumentSnapshot<Json>> docs;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DocumentSnapshot implements QueryDocumentSnapshot<Json> {
  _DocumentSnapshot(this.reference, this._data);

  @override
  final DocumentReference<Json> reference;

  final Json _data;

  @override
  Json data() => _data;

  @override
  String get id => reference.id;

  @override
  bool get exists => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Transaction implements Transaction {
  _Transaction(this.store);

  final FakeMergeFirestore store;

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(
    DocumentReference<T> documentReference,
  ) async {
    final data = store.docs[documentReference.path]!;
    return _DocumentSnapshot(_Document(store, documentReference.path), data)
        as DocumentSnapshot<T>;
  }

  @override
  Transaction update(
    DocumentReference<Object?> documentReference,
    Map<Object, Object?> data,
  ) {
    final path = documentReference.path;
    store.docs[path] = {...store.docs[path]!, ...data.cast<String, dynamic>()};
    store.writtenSetlists.add(Setlist.fromJson(store.docs[path]!));
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
