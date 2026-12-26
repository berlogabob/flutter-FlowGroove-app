import 'dart:async';

import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/screens/practice_regions/entry_saver.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/mocks.mocks.dart';

class _Lab extends FirestoreLabRepository {
  _Lab() : super(firestore: MockFirebaseFirestore(), auth: MockFirebaseAuth());

  final sent = <(String?, String?, String?)>[];
  Future<void> answer = Future.value();

  @override
  Future<void> saveChanges(
    SongLabEntry before,
    SongLabEntry after, {
    String? bandId,
  }) {
    sent.add((before.title, after.title, bandId));
    return answer;
  }
}

void main() {
  final entry = SongLabEntry(
    id: 'e1',
    songId: 's1',
    type: LabEntryType.recording,
    title: 'Take',
    authorId: 'u1',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
  late _Lab lab;
  late EntrySaver saver;
  setUp(() {
    lab = _Lab();
    saver = EntrySaver(lab, entry, bandId: 'b1');
  });

  test('each save sends what is new since the last one', () async {
    await saver.save(entry.copyWith(title: 'One'));
    await saver.save(entry.copyWith(title: 'Two'), confirmed: true);
    expect(lab.sent, [('Take', 'One', 'b1'), ('One', 'Two', 'b1')]);
  });

  testWidgets('a queued save is done, a confirmed one waits', (tester) async {
    lab.answer = Completer<void>().future;
    var queued = false;
    var confirmed = false;
    unawaited(
      saver.save(entry.copyWith(title: 'One')).then((_) => queued = true),
    );
    unawaited(
      saver
          .save(entry.copyWith(title: 'Two'), confirmed: true)
          .then((_) => confirmed = true),
    );
    await tester.pump(const Duration(seconds: 11));
    expect((queued, confirmed), (true, false));
  });

  test('a refused save throws', () async {
    final refused = Future<void>.error(StateError('refused'));
    lab.answer = refused;
    await expectLater(
      saver.save(entry.copyWith(title: 'One')),
      throwsStateError,
    );
  });

  test('closing saves a changed title only, and never throws', () async {
    saver.saveTitleAtClose(entry, 'Take');
    expect(lab.sent, isEmpty);
    lab.answer = Future.error(StateError('refused'));
    saver.saveTitleAtClose(entry, 'New');
    await pumpEventQueue();
    expect(lab.sent, [('Take', 'New', 'b1')]);
  });
}
