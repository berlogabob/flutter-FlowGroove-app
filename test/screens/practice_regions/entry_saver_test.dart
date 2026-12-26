import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/screens/practice_regions/entry_saver.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/mocks.mocks.dart';
import '../../helpers/two_phones.dart' show signedIn;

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
  late ProviderContainer container;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    container = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWithValue(
          AsyncValue<User?>.data(signedIn().currentUser),
        ),
      ],
    );
    addTearDown(container.dispose);
    lab = _Lab();
    saver = EntrySaver(
      lab,
      entry,
      saves: container.read(savesProvider.notifier),
      account: 'u1',
      bandId: 'b1',
    );
  });

  List<UnsavedText> kept() => container.read(savesProvider).unsaved;

  test('each save sends what is new since the last one', () async {
    await saver.save(entry.copyWith(title: 'One'));
    await saver.saveConfirmed(entry.copyWith(title: 'Two'));
    expect(lab.sent, [('Take', 'One', 'b1'), ('One', 'Two', 'b1')]);
  });

  testWidgets('a queued save is done, a confirmed one waits', (tester) async {
    lab.answer = Completer<void>().future;
    SaveResult? queued;
    var confirmed = false;
    unawaited(
      saver.save(entry.copyWith(title: 'One')).then((it) => queued = it),
    );
    unawaited(
      saver
          .saveConfirmed(entry.copyWith(title: 'Two'))
          .then((_) => confirmed = true),
    );
    await tester.pump(const Duration(seconds: 11));
    expect((queued?.state, confirmed), (SaveState.onThisPhone, false));
  });

  test('a refused save is kept, a refused confirmed one throws', () async {
    lab.answer = Future<void>.error(StateError('refused'));
    final result = await saver.save(
      entry.copyWith(
        title: 'One',
        regions: const [
          AudioRegion(id: 'a', name: 'Verse', startMs: 5000, endMs: 9000),
        ],
        notes: [(ms: 61000, text: 'louder')],
      ),
    );
    expect(result.state, SaveState.notSaved);
    await pumpEventQueue();
    expect(kept().single.what, 'Recording "One"');
    expect(kept().single.text, 'One\n00:05 Verse\n01:01 louder');
    await expectLater(
      saver.saveConfirmed(entry.copyWith(title: 'Two')),
      throwsStateError,
    );
  });

  test('an edit refused while the next one is on its way is said', () async {
    final first = Completer<void>();
    final second = Completer<void>();
    lab.answer = first.future;
    unawaited(saver.save(entry.copyWith(title: 'One')));
    lab.answer = second.future;
    final result = saver.save(
      entry.copyWith(title: 'One', notes: [(ms: 1, text: 'n')]),
    );
    second.complete();
    await pumpEventQueue();
    first.completeError(StateError('refused'));
    expect((await result).state, SaveState.notSaved);

    // Trying again sends what was refused, and only that.
    lab.answer = Future.value();
    await pumpEventQueue();
    await container.read(savesProvider.notifier).retry(kept().single);
    expect(lab.sent.last, ('Take', 'One', 'b1'));
    await pumpEventQueue();
    expect(kept(), isEmpty);
  });

  test('a confirmed save clears what was refused before it', () async {
    lab.answer = Future<void>.error(StateError('refused'));
    await saver.save(entry.copyWith(title: 'One'));
    await pumpEventQueue();
    expect(kept(), hasLength(1));
    lab.answer = Future.value();
    await saver.saveConfirmed(entry.copyWith(title: 'One'));
    expect(kept(), isEmpty);
  });

  test('closing saves a changed title only, and never throws', () async {
    saver.saveTitleAtClose(entry, 'Take');
    expect(lab.sent, isEmpty);
    lab.answer = Future.error(StateError('refused'));
    saver.saveTitleAtClose(entry, 'New');
    await pumpEventQueue();
    expect(lab.sent, [('Take', 'New', 'b1')]);
    expect(kept(), hasLength(1));
  });
}
