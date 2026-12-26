import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/repositories/firestore_timeout.dart';
import 'package:flowgroove/services/pending_storage_deletes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../helpers/fake_firestore.dart';
import '../helpers/mocks.mocks.dart';

class _PendingDeletes extends PendingStorageDeletes {
  final queued = <String>[];

  @override
  Future<void> enqueue(String url) async => queued.add(url);

  @override
  Future<void> cancel(String url) async => queued.remove(url);
}

void main() {
  const songPath = 'users/user/songs/song';
  late FakeFirestore db;
  late _PendingDeletes pending;
  late FirestoreLabRepository repository;

  setUp(() {
    db = FakeFirestore();
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('user');
    pending = _PendingDeletes();
    repository = FirestoreLabRepository(
      firestore: db,
      auth: auth,
      pendingStorageDeletes: pending,
    );
  });

  test('one damaged item does not hide the others', () async {
    for (final list in ['labEntries', 'tasks', 'versions']) {
      db.docs['$songPath/$list/good'] = {'id': 'good', 'songId': 'song'};
      db.docs['$songPath/$list/bad'] = {'id': 'bad', 'title': 7, 'name': 7};
    }

    expect((await repository.watchEntries('song').first).single.id, 'good');
    expect((await repository.watchTasks('song').first).single.id, 'good');
    expect((await repository.watchVersions('song').first).single.id, 'good');
    expect((await repository.listOpenTasks('song')).single.id, 'good');
  });

  testWidgets('a lab write stops waiting and keeps the write', (tester) async {
    db.offline = true;
    db.docs['$songPath/labEntries/entry'] = {
      'id': 'entry',
      'songId': 'song',
      'midiSong': {'fileUrl': 'file'},
    };
    final now = DateTime(2026);
    final writes = [
      repository.saveEntry(
        SongLabEntry(
          id: 'new',
          songId: 'song',
          type: LabEntryType.note,
          authorId: 'user',
          createdAt: now,
          updatedAt: now,
        ),
      ),
      repository.saveTask(
        SongTask(
          id: 'task',
          songId: 'song',
          title: 'Solo',
          createdAt: now,
          updatedAt: now,
        ),
      ),
      repository.deleteEntry('song', 'entry'),
      repository.deleteTask('song', 'task'),
      repository.saveVersion(
        SongVersion(id: 'v', songId: 'song', name: 'v1', createdAt: now),
      ),
      repository.setCurrentVersion('song', 'v'),
    ];
    var gaveUp = 0;
    for (final write in writes) {
      write.catchError((Object _) {
        gaveUp++;
      }, test: (e) => e is WriteStillWaiting);
    }

    await tester.pump(firestoreTimeout);

    expect(gaveUp, writes.length);
    // Queued for removal before the server has answered.
    expect(pending.queued, ['file']);
    expect(db.docs, contains('$songPath/labEntries/new'));
  });
}
