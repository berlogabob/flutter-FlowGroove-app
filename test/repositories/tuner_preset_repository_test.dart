import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/tuner_preset.dart';
import 'package:flowgroove/repositories/tuner_preset_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late TunerPresetRepository repository;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repository = TunerPresetRepository();
  });

  TunerPreset preset({String name = 'Drop C', int tolerance = 5}) {
    final now = DateTime.utc(2026, 6, 13);
    return TunerPreset(
      id: 'preset-1',
      name: name,
      instrumentType: InstrumentType.guitar,
      tuningNotes: const [
        TuningNote(
          note: 'C',
          octave: 2,
          targetFrequencyHz: 65.406,
          stringNumber: 1,
        ),
      ],
      centsTolerance: tolerance,
      createdAt: now,
      updatedAt: now,
    );
  }

  test('saves, updates, and deletes a local preset', () async {
    await repository.save(preset());
    var loaded = await repository.loadLocal();

    expect(loaded, hasLength(1));
    expect(loaded.single.name, 'Drop C');
    expect(loaded.single.tuningNotes.single.displayName, 'C2');

    await repository.save(preset(name: 'Drop C Live', tolerance: 7));
    loaded = await repository.loadLocal();

    expect(loaded, hasLength(1));
    expect(loaded.single.name, 'Drop C Live');
    expect(loaded.single.centsTolerance, 7);

    await repository.delete(loaded.single);
    expect(await repository.loadLocal(), isEmpty);
  });

  test('rejects invalid calibration and incomplete scopes', () async {
    final invalidReference = preset().copyWith(referenceHz: 500);
    final bandWithoutId = preset().copyWith(scope: TunerPresetScope.band);

    await expectLater(
      repository.save(invalidReference),
      throwsA(isA<ArgumentError>()),
    );
    await expectLater(
      repository.save(bandWithoutId),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('a damaged saved preset does not empty the list, and stays', () async {
    SharedPreferences.setMockInitialValues({
      'tuner.custom_presets': ['not json', jsonEncode(preset().toJson())],
    });

    expect((await repository.loadLocal()).single.id, 'preset-1');
    await repository.save(preset().copyWith(id: 'preset-2'));
    await repository.delete(preset());

    expect((await repository.loadLocal()).single.id, 'preset-2');
    final stored = await SharedPreferences.getInstance();
    expect(stored.getStringList('tuner.custom_presets'), contains('not json'));
  });

  group('synced presets', () {
    late _Store store;
    late TunerPresetRepository synced;

    setUp(() {
      store = _Store();
      synced = TunerPresetRepository(firestore: store, auth: _Auth());
      store.documents = [
        for (final (id, scope) in [
          ('mine', TunerPresetScope.account),
          ('song', TunerPresetScope.song),
        ])
          preset()
              .copyWith(
                id: id,
                scope: scope,
                ownerId: 'u1',
                songId: scope == TunerPresetScope.song ? 's1' : null,
              )
              .toJson(),
      ];
    });

    test('song presets are asked for as the rules allow them', () async {
      final loaded = await synced.loadSynced(bandId: 'b1', songId: 's1');

      expect(loaded.map((p) => p.id), containsAll(['mine', 'song']));
      final songQueries = store.queries.where((q) => q['scope'] == 'song');
      expect(songQueries.map((q) => q['songId']), everyElement('s1'));
      expect(songQueries.map((q) => q['ownerId'] ?? q['bandId']).toSet(), {
        'u1',
        'b1',
      });
    });

    test('one refused question does not drop the others', () async {
      store.refuse = 'song';
      final failed = <TunerPresetScope>{};

      final loaded = await synced.loadSynced(
        songId: 's1',
        onFailed: failed.add,
      );

      expect(loaded.single.id, 'mine');
      expect(failed, {TunerPresetScope.song});
    });

    test('a damaged synced preset is skipped', () async {
      store.documents.add({'scope': 'account', 'ownerId': 'u1'});

      expect((await synced.loadSynced()).single.id, 'mine');
    });
  });
}

class _Auth extends Fake implements FirebaseAuth {
  @override
  User get currentUser => _User();
}

class _User extends Fake implements User {
  @override
  String get uid => 'u1';
}

/// Answers equality queries over [documents] and records them.
class _Store extends Fake implements FirebaseFirestore {
  List<Map<String, dynamic>> documents = [];
  final queries = <Map<Object, Object?>>[];

  /// The scope whose questions are refused.
  String? refuse;

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      _Query(this, {});
}

// ignore: subtype_of_sealed_class
class _Query extends Fake implements CollectionReference<Map<String, dynamic>> {
  _Query(this.store, this.filters);
  final _Store store;
  final Map<Object, Object?> filters;

  @override
  Query<Map<String, dynamic>> where(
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
  }) => _Query(store, {...filters, field: isEqualTo});

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    store.queries.add(filters);
    if (filters['scope'] == store.refuse) {
      throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
      );
    }
    return _Snapshot([
      for (final data in store.documents)
        if (filters.entries.every((f) => data[f.key] == f.value))
          _Document(data),
    ]);
  }
}

class _Snapshot extends Fake implements QuerySnapshot<Map<String, dynamic>> {
  _Snapshot(this.docs);
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
}

// ignore: subtype_of_sealed_class
class _Document extends Fake
    implements QueryDocumentSnapshot<Map<String, dynamic>> {
  _Document(this._data);
  final Map<String, dynamic> _data;
  @override
  Map<String, dynamic> data() => _data;
}
