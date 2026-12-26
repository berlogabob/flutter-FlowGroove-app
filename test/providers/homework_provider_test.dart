import 'dart:async';

import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/homework_provider.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/mocks.mocks.dart';

final _day = DateTime(2026);

/// Answers only when told to, so the test sees how many reads wait at once.
class _SlowLab extends FirestoreLabRepository {
  _SlowLab()
    : super(firestore: MockFirebaseFirestore(), auth: MockFirebaseAuth());

  final waiting = <String, Completer<List<SongTask>>>{};
  final asked = <String>[];

  @override
  Future<List<SongTask>> listOpenTasks(String songId, {String? bandId}) {
    asked.add(songId);
    return (waiting[songId] = Completer()).future;
  }

  void answerAll() {
    final answers = Map.of(waiting);
    waiting.clear();
    answers.forEach((id, answer) {
      answer.complete([
        SongTask(
          id: 'task-$id',
          songId: id,
          title: 'Task $id',
          createdAt: _day,
          updatedAt: _day,
        ),
      ]);
    });
  }
}

void main() {
  test('a large library is read many songs at a time', () async {
    final lab = _SlowLab();
    final container = ProviderContainer(
      overrides: [
        labRepositoryProvider.overrideWithValue(lab),
        songsProvider.overrideWith(
          (ref) => Stream.value([
            for (var i = 0; i < 100; i++)
              Song(
                id: 's$i',
                title: 'Song $i',
                artist: '',
                createdAt: _day,
                updatedAt: _day,
              ),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(myHomeworkProvider, (_, _) {});

    var rounds = 0;
    await pumpEventQueue();
    while (lab.waiting.isNotEmpty) {
      expect(lab.waiting.length, lessThanOrEqualTo(25));
      rounds++;
      lab.answerAll();
      await pumpEventQueue();
    }
    expect(rounds, 4);
    expect(lab.asked, hasLength(100));
    final items = container.read(myHomeworkProvider).requireValue;
    expect(items, hasLength(100));
    expect(items.every((i) => i.task.songId == i.song.id), isTrue);
  });
}
