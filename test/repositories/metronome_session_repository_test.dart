import 'dart:io';

import 'package:flowgroove/models/metronome_session.dart';
import 'package:flowgroove/repositories/metronome_session_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_firestore.dart';
import '../helpers/mocks.mocks.dart';

const _good = {'id': 'good', 'startedAt': '2026-07-16T12:00:00.000Z'};
const _rows = <Map<String, dynamic>>[
  _good,
  {
    'id': 'newer-app',
    'startedAt': '2026-07-15T12:00:00.000Z',
    'endedAt': 'soon',
    'completion': 'somethingNew',
  },
  {'id': 'bad-date', 'startedAt': 'yesterday'},
  {'id': 'no-date'},
];

void main() {
  late FakeFirestore firestore;
  late MetronomeSessionRepository repository;

  setUp(() {
    final user = MockUser();
    when(user.uid).thenReturn('user');
    final auth = MockFirebaseAuth();
    when(auth.currentUser).thenReturn(user);
    firestore = FakeFirestore();
    repository = MetronomeSessionRepository(firestore: firestore, auth: auth);
  });

  test('bad rows are counted and the rest load', () async {
    for (final row in _rows) {
      firestore.docs['users/user/practiceSessions/${row['id']}'] = {...row};
    }

    final sessions = await repository.listAll();

    expect(sessions.map((s) => s.id), ['good', 'newer-app']);
    expect(sessions.last.completion, isNull);
    expect(sessions.last.endedAt, isNull);
    expect(repository.unreadableCount, 2);
  });

  test('a bad local record does not hold back the others', () async {
    SharedPreferences.setMockInitialValues({});
    final folder = await Directory.systemTemp.createTemp('sessions');
    Hive.init(folder.path);
    addTearDown(() async {
      await Hive.close();
      await folder.delete(recursive: true);
      MetronomeSessionRepository.storageReady = false;
    });
    final box = await Hive.openBox<dynamic>(MetronomeSessionRepository.boxName);
    await box.addAll([_rows[2], _good]);
    MetronomeSessionRepository.storageReady = true;

    await repository.migrateLocalSessions();

    expect(firestore.docs.keys, ['users/user/practiceSessions/good']);
    expect(repository.unreadableCount, 1);
    expect(box.length, 2, reason: 'the old records stay on the phone');
  });

  test('an unknown completion is read as none', () {
    final session = MetronomeSession.fromJson({..._good, 'completion': 'x'});

    expect(session.completion, isNull);
  });
}
