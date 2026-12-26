import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../helpers/fake_lab_firestore.dart';
import '../helpers/mocks.mocks.dart';
import 'practice_regions_screen_test.dart' show PracticeRegionsScreenFixture;

const _intro = AudioRegion(id: 'a', name: 'Intro', startMs: 0, endMs: 5000);
const _open = AudioRegion(id: 'b', name: '', startMs: 5000, endMs: 10000);
const _last = AudioRegion(id: 'c', name: 'Outro', startMs: 10000, endMs: 20000);

FirestoreLabRepository _repository(FakeLabFirestore db) {
  final auth = MockFirebaseAuth();
  final user = MockUser();
  when(auth.currentUser).thenReturn(user);
  when(user.uid).thenReturn('user');
  return FirestoreLabRepository(firestore: db, auth: auth);
}

void main() {
  final fixture = PracticeRegionsScreenFixture();
  final entry = PracticeRegionsScreenFixture.entry(
    regions: const [_intro, _open, _last],
  ).copyWith(title: 'Morning take');
  // What someone else saves while this screen stays open.
  final elsewhere = entry.copyWith(
    title: 'Friday take',
    regions: [
      _intro,
      _open,
      _last.copyWith(name: 'Coda'),
    ],
    notes: [(ms: 3000, text: 'late entry')],
  );

  Future<void> nameOpenPart(WidgetTester tester, String name) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shift')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('name-chip-$name')));
    await fixture.settleAudio(tester);
  }

  testWidgets('naming a part keeps what someone else saved meanwhile', (
    tester,
  ) async {
    final db = FakeLabFirestore(entry);
    await fixture.pump(tester, entry, repository: _repository(db));
    db.saveElsewhere(elsewhere);

    await nameOpenPart(tester, 'Verse');

    expect(db.stored.regions.map((r) => r.name), ['Intro', 'Verse', 'Coda']);
    expect(db.stored.notes, [(ms: 3000, text: 'late entry')]);
    expect(db.stored.title, 'Friday take');
  });

  testWidgets('a title saved on leaving keeps the regions and notes', (
    tester,
  ) async {
    final db = FakeLabFirestore(entry);
    await fixture.pump(tester, entry, repository: _repository(db));
    db.saveElsewhere(elsewhere);

    // The field still has focus when the screen closes.
    await tester.tap(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Morning take'),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byType(TextField).first, 'Best take');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(db.stored.title, 'Best take');
    expect(db.stored.regions.map((r) => r.name), ['Intro', '', 'Coda']);
    expect(db.stored.notes, [(ms: 3000, text: 'late entry')]);
  });
}
