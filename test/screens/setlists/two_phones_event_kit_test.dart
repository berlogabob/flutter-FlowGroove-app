// Two people have the same event kit open. A change by one must not undo what
// the other saved meanwhile.

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/event_kit.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/screens/setlists/event_kit_editor_screen.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/mocks.dart';
import '../../helpers/routed_test_harness.dart';
import '../../helpers/two_phones.dart';

const _path = 'bands/band-1/setlists/sl1';

void main() {
  const kit = EventKit(
    stage: {
      'back-left': [StagePlacement(kind: 'equipment', label: 'Drum kit')],
    },
    rider: [
      RiderItem(label: 'XLR cables'),
      RiderItem(label: 'DI box'),
    ],
    people: [
      EventPerson(id: 'p1', name: 'Ana', role: 'client'),
      EventPerson(id: 'p2', name: 'Bea', role: 'manager'),
    ],
  );
  final opened = Setlist(
    id: 'sl1',
    bandId: 'band-1',
    name: 'Club gig',
    eventKit: kit,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  late FakeServer server;
  late FakePhone phone1;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    deviceNetwork('wifi');
    server = FakeServer()..put(_path, opened.toJson());
    phone1 = FakePhone(server);
  });

  EventKit stored() => Setlist.fromJson(server.docs[_path]!).eventKit!;

  /// The other person saves straight to the server.
  void phone2(EventKit Function(EventKit now) change) =>
      server.docs[_path]!['eventKit'] = change(stored()).toJson();

  Future<void> open(
    WidgetTester tester, {
    Map<String, String> access = const {},
    bool isMember = true,
  }) async {
    // Tall enough for the whole editor, so every row is built.
    tester.view
      ..physicalSize = const Size(1200, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = signedIn();
    final repository = FirestoreSetlistRepository(
      firestore: phone1,
      auth: auth,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(
            AsyncValue<User?>.data(auth.currentUser),
          ),
          appUserProvider.overrideWith(
            () => TestAppUserNotifier(MockDataHelper.createMockAppUser()),
          ),
          firestoreProvider.overrideWithValue(ServiceOver(repository)),
          setlistRepositoryProvider.overrideWithValue(repository),
          bandSongsProvider.overrideWith(
            (ref, id) => Stream.value(const <Song>[]),
          ),
          bandsProvider.overrideWith((ref) => Stream.value(const <Band>[])),
        ],
        child: MaterialApp(
          home: EventKitEditorScreen(
            setlist: opened,
            bandId: 'band-1',
            access: access,
            isMember: isMember,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tick(WidgetTester tester, String label) async {
    final row = find.widgetWithText(CheckboxListTile, label);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
  }

  testWidgets('ticking a rider item keeps an item added meanwhile', (
    tester,
  ) async {
    await open(tester);
    phone2(
      (now) => now.copyWith(
        rider: [
          ...now.rider,
          const RiderItem(label: 'Fog machine'),
        ],
      ),
    );
    await tick(tester, 'DI box');

    expect(stored().rider.map((r) => (r.label, r.done)), [
      ('XLR cables', false),
      ('DI box', true),
      ('Fog machine', false),
    ]);
    // And this phone now shows it too.
    expect(find.text('Fog machine'), findsOneWidget);
  });

  testWidgets('offline, both sides of the stage are kept', (tester) async {
    phone1.online = false;
    await open(tester);
    await tester.longPress(find.widgetWithText(Chip, 'Drum kit'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Chip, 'Drum kit'), findsNothing);

    phone2(
      (now) => now.copyWith(
        stage: {
          ...now.stage,
          'front-right': [
            const StagePlacement(kind: 'equipment', label: 'Monitor'),
          ],
        },
      ),
    );
    phone1.reconnect();
    await tester.pumpAndSettle();

    expect(stored().stage.keys, ['front-right']);
  });

  testWidgets('removing one person keeps what changed about another', (
    tester,
  ) async {
    await open(tester);
    phone2(
      (now) => now.copyWith(
        people: [
          now.people.first,
          now.people.last.copyWith(uid: 'account'),
        ],
      ),
    );
    final remove = find.descendant(
      of: find.widgetWithText(ListTile, 'Ana'),
      matching: find.byTooltip('Remove person'),
    );
    await tester.ensureVisible(remove);
    await tester.pumpAndSettle();
    await tester.tap(remove);
    await tester.pumpAndSettle();

    expect(stored().people.single.name, 'Bea');
    expect(stored().people.single.uid, 'account');
  });

  testWidgets('two quick changes are both saved', (tester) async {
    await open(tester);
    final rows = find.byType(CheckboxListTile);
    await tester.ensureVisible(rows.last);
    await tester.pumpAndSettle();
    tester.widget<CheckboxListTile>(rows.first).onChanged!(true);
    await tester.pump(Duration.zero);
    tester.widget<CheckboxListTile>(rows.last).onChanged!(true);
    await tester.pumpAndSettle();

    expect(stored().rider.map((r) => r.done), [true, true]);
  });

  bool? ticked(WidgetTester tester, String label) => tester
      .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, label))
      .value;

  testWidgets('a change that was refused stays, and Retry saves it', (
    tester,
  ) async {
    await open(tester);
    phone1.writesRefused = true;
    await tick(tester, 'DI box');

    expect(ticked(tester, 'DI box'), isTrue);
    expect(find.textContaining('is not saved'), findsWidgets);
    expect(find.text('Retry'), findsOneWidget);
    expect(stored().rider.map((r) => r.done), [false, false]);

    phone1.writesRefused = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(stored().rider.map((r) => r.done), [false, true]);
    expect(ticked(tester, 'DI box'), isTrue);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('the next change saves the refused one with it', (tester) async {
    await open(tester);
    phone1.writesRefused = true;
    await tick(tester, 'DI box');
    phone1.writesRefused = false;
    await tick(tester, 'XLR cables');

    expect(stored().rider.map((r) => r.done), [true, true]);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('taking back a refused change leaves nothing to save', (
    tester,
  ) async {
    await open(tester);
    phone1.writesRefused = true;
    await tick(tester, 'DI box');
    phone1.writesRefused = false;
    await tick(tester, 'DI box');

    expect(stored().rider.map((r) => r.done), [false, false]);
    expect(ticked(tester, 'DI box'), isFalse);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('an offline change that is refused much later gets Retry', (
    tester,
  ) async {
    phone1.online = false;
    await open(tester);
    await tick(tester, 'DI box');
    await tester.pump(const Duration(seconds: 40));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);

    phone1
      ..writesRefused = true
      ..reconnect();
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    expect(ticked(tester, 'DI box'), isTrue);
    phone1.writesRefused = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(stored().rider.map((r) => r.done), [false, true]);
  });

  testWidgets('a refused change survives closing the editor', (tester) async {
    await open(tester);
    final saves = ProviderScope.containerOf(
      tester.element(find.byType(EventKitEditorScreen)),
    );
    phone1.writesRefused = true;
    await tick(tester, 'DI box');
    await tester.pump(const Duration(seconds: 5));
    final kept = saves.read(savesProvider).unsaved.single;
    expect(kept.text, contains('DI box'));

    unawaited(
      Navigator.of(tester.element(find.byType(EventKitEditorScreen)))
          .pushReplacement(
            MaterialPageRoute<void>(builder: (_) => const SizedBox()),
          ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(EventKitEditorScreen), findsNothing);
    phone1.writesRefused = false;
    await saves.read(savesProvider.notifier).retry(kept);
    expect(stored().rider.map((r) => r.done), [false, true]);
  });

  testWidgets('someone who may write but not read the event can still save', (
    tester,
  ) async {
    phone1
      ..readsRefused = true
      ..local.clear();
    await open(tester, access: const {'rider': 'edit'}, isMember: false);
    await tick(tester, 'DI box');

    expect(stored().rider.map((r) => r.done), [false, true]);
    expect(phone1.writes.single.keys, {'eventKit.rider', 'updatedAt'});
  });
}
