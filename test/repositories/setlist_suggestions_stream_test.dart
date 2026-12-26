// Requests on an event: a list that cannot be read ends in an answer, never in
// silence, which the inbox shows as loading without end.

// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/two_phones.dart' show Json, signedIn;

/// Every path leads to a list that fails with [code].
class _Refusing extends Fake implements FirebaseFirestore {
  _Refusing(this.code);

  final String code;

  @override
  CollectionReference<Json> collection(String collectionPath) => _List(code);
}

class _List extends Fake implements CollectionReference<Json> {
  _List(this.code);

  final String code;

  @override
  DocumentReference<Json> doc([String? path]) => _Doc(code);

  @override
  Stream<QuerySnapshot<Json>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) => Stream.error(FirebaseException(plugin: 'cloud_firestore', code: code));
}

class _Doc extends Fake implements DocumentReference<Json> {
  _Doc(this.code);

  final String code;

  @override
  CollectionReference<Json> collection(String collectionPath) => _List(code);
}

void main() {
  Future<Object?> first(String code) => FirestoreSetlistRepository(
    firestore: _Refusing(code),
    auth: signedIn(),
  ).watchSetlistSuggestions('band-1', 'sl1').first;

  test('someone who may not read them gets an empty list', () async {
    expect(await first('permission-denied'), isEmpty);
  });

  test('any other failure is passed on, so that Retry appears', () async {
    await expectLater(first('unavailable'), throwsA(isA<ApiError>()));
  });
}
