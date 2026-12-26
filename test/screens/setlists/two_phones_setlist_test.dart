// Two phones have the same band setlist open. Whatever each one changes must
// be there in the end, also when one of them was offline.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/screens/setlists/create_setlist_screen.dart';
import 'package:flowgroove/screens/setlists/setlist_view_screen.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flowgroove/widgets/setlist_song_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/field_finders.dart';
import '../../helpers/metronome_test_runtime.dart';
import '../../helpers/mocks.dart';
import '../../helpers/routed_test_harness.dart';
import '../../helpers/two_phones.dart';

const _path = 'bands/band-1/setlists/sl1';

void main() {
  final opened = Setlist(
    id: 'sl1',
    bandId: 'band-1',
    name: 'Club gig',
    description: 'Old notes',
    items: const [
      SetlistItem(id: 'a', songId: 's1'),
      SetlistItem(id: 'b', songId: 's2'),
    ],
    songIds: const ['s1', 's2'],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
  final songs = [
    for (final (id, title) in [('s1', 'First Song'), ('s2', 'Second Song')])
      Song(
        id: id,
        title: title,
        artist: 'Band',
        ourKey: 'C',
        ourBPM: id == 's1' ? 120 : 90,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
  ];

  late FakeServer server;
  late FakePhone phone1;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    deviceNetwork('wifi');
    server = FakeServer()..put(_path, opened.toJsonForSave());
    phone1 = FakePhone(server);
  });

  Setlist stored() => Setlist.fromJson(server.docs[_path]!);

  /// The other phone saves straight to the server.
  void phone2(Setlist Function(Setlist now) change) => server.put(
    _path,
    change(stored()).copyWith(updatedAt: DateTime(2026, 2)).toJsonForSave(),
  );

  Future<void> pump(WidgetTester tester, Widget screen) async {
    final auth = signedIn();
    final repository = FirestoreSetlistRepository(
      firestore: phone1,
      auth: auth,
    );
    final container = ProviderContainer(
      overrides: [
        currentUserProvider.overrideWithValue(
          AsyncValue<User?>.data(auth.currentUser),
        ),
        appUserProvider.overrideWith(
          () => TestAppUserNotifier(MockDataHelper.createMockAppUser()),
        ),
        firestoreProvider.overrideWithValue(ServiceOver(repository)),
        setlistRepositoryProvider.overrideWithValue(repository),
        bandSongsProvider.overrideWith((ref, id) => Stream.value(songs)),
        bandSetlistsProvider.overrideWith((ref, id) => Stream.value([opened])),
        setlistSuggestionsProvider.overrideWith(
          (ref, key) => Stream.value(const []),
        ),
        canEditProvider.overrideWithValue(true),
        canEditBandProvider('band-1').overrideWithValue(true),
        bandsProvider.overrideWith(
          (ref) => Stream.value([
            Band(
              id: 'band-1',
              name: 'Band',
              createdBy: 'u1',
              createdAt: DateTime(2026),
              memberUids: const ['u1'],
            ),
          ]),
        ),
        ...buildMetronomeTestOverrides(overrideMetronomeProvider: true),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> changeDescription(WidgetTester tester, String text) async {
    await pump(tester, CreateSetlistScreen(setlist: opened));
    await tester.tap(find.byTooltip('Show event details'));
    await tester.pumpAndSettle();
    await tester.enterText(fieldLabelled(TextFormField, 'Description'), text);
    await tester.tap(find.widgetWithText(PrimaryActionBar, 'Save Changes'));
    await tester.pump();
  }

  testWidgets('offline notes and a song added meanwhile are both there', (
    tester,
  ) async {
    phone1.online = false;
    await changeDescription(tester, 'New notes');
    await tester.pump(const Duration(seconds: 11));
    expect(find.textContaining('is saved on this phone'), findsOneWidget);

    phone2(
      (now) => now.copyWith(
        items: [
          ...now.items,
          const SetlistItem(id: 'c', songId: 's3'),
        ],
      ),
    );
    phone1.reconnect();
    await tester.pump(const Duration(seconds: 30));

    expect(stored().description, 'New notes');
    expect(stored().items.map((i) => i.songId), ['s1', 's2', 's3']);
    expect(stored().songIds, ['s1', 's2', 's3']);
  });

  testWidgets('online, a change this phone has not received yet survives', (
    tester,
  ) async {
    phone2((now) => now.copyWith(eventLocation: 'New venue'));
    await changeDescription(tester, 'New notes');
    await tester.pump(const Duration(milliseconds: 350));

    expect(stored().description, 'New notes');
    expect(stored().eventLocation, 'New venue');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('online, both changed the notes: the user is asked first', (
    tester,
  ) async {
    phone2((now) => now.copyWith(description: 'Their notes'));
    await changeDescription(tester, 'New notes');
    await tester.pump(const Duration(milliseconds: 100));

    expect(stored().description, 'Their notes');
    expect(
      find.textContaining('Someone else changed the description too'),
      findsWidgets,
    );
    expect(find.text('New notes'), findsOneWidget);

    await tester.tap(find.widgetWithText(PrimaryActionBar, 'Save Changes'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(stored().description, 'New notes');
    await tester.pump(const Duration(seconds: 5));
  });

  group('key and tempo for this gig', () {
    Future<void> openSheet(WidgetTester tester) async {
      await pump(
        tester,
        SetlistViewScreen(
          setlist: opened,
          bandId: 'band-1',
          storageScope: SetlistStorageScope.band,
        ),
      );
      await tester.tap(find.byType(SetlistKeyBpmSlots).first);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '120'), '92');
    }

    testWidgets('saving keeps what a bandmate changed meanwhile', (
      tester,
    ) async {
      await openSheet(tester);
      phone2(
        (now) => now.copyWith(
          name: 'Festival',
          items: [
            now.items[1],
            now.items[0].copyWith(performerIds: ['p1']),
          ],
        ),
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(stored().name, 'Festival');
      expect(stored().items.map((i) => i.id), ['b', 'a']);
      expect(stored().items.last.bpmOverride, 92);
      expect(stored().items.last.performerIds, ['p1']);
    });

    testWidgets('a song removed meanwhile stays removed, and said so', (
      tester,
    ) async {
      await openSheet(tester);
      phone2((now) => now.copyWith(items: [now.items[1]]));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(stored().items.map((i) => i.id), ['b']);
      expect(find.textContaining('was removed'), findsOneWidget);
    });
  });
}
