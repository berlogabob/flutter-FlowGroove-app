// Delete, Undo, the gig key and share say what happened, also with no
// connection and when the songs cannot be loaded.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/event_kit.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/screens/bands/band_setlists_screen.dart';
import 'package:flowgroove/screens/setlists/event_kit_editor_screen.dart';
import 'package:flowgroove/screens/setlists/setlist_view_screen.dart';
import 'package:flowgroove/screens/setlists/setlists_list_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/metronome_test_runtime.dart';
import '../../helpers/mocks.dart';
import '../../helpers/two_phones.dart';

void main() {
  late FakeServer server;
  late FakePhone phone;

  final song = MockDataHelper.createMockSong(
    id: 's1',
    title: 'First Song',
    ourKey: 'C',
    ourBPM: 120,
  );
  final setlist =
      MockDataHelper.createMockSetlist(
        id: 'g1',
        name: 'Friday',
        songIds: ['s1'],
      ).copyWith(
        bandId: '',
        eventKit: const EventKit(
          people: [EventPerson(id: 'p1', name: 'Sam', role: 'drums')],
        ),
      );
  final band = Band(
    id: 'b1',
    name: 'Band',
    createdBy: 'u1',
    createdAt: DateTime(2026),
    memberUids: const ['u1'],
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    deviceNetwork('wifi');
    server = FakeServer();
  });

  Future<void> open(
    WidgetTester tester,
    Widget screen, {
    required String path,
    required Setlist stored,
    bool songsFail = false,
  }) async {
    server.put(path, stored.toJson());
    phone = FakePhone(server);
    final auth = signedIn();
    final repository = FirestoreSetlistRepository(firestore: phone, auth: auth);
    Stream<List<Song>> songs() => songsFail
        ? Stream.error(StateError('load failed'))
        : Stream.value([song]);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          currentUserProvider.overrideWithValue(
            AsyncValue<User?>.data(auth.currentUser),
          ),
          firestoreProvider.overrideWithValue(ServiceOver(repository)),
          setlistRepositoryProvider.overrideWithValue(repository),
          songsProvider.overrideWith((ref) => songs()),
          bandSongsProvider.overrideWith((ref, id) => songs()),
          setlistsProvider.overrideWith((ref) => Stream.value([stored])),
          bandSetlistsProvider.overrideWith(
            (ref, id) => Stream.value([stored]),
          ),
          guestEventsProvider.overrideWith(
            (ref) => Stream.value(const <Setlist>[]),
          ),
          bandsProvider.overrideWith((ref) => Stream.value([band])),
          canEditProvider.overrideWithValue(true),
          canEditBandProvider('b1').overrideWithValue(true),
          isBandAdminProvider('b1').overrideWithValue(true),
          ...buildMetronomeTestOverrides(overrideMetronomeProvider: true),
        ],
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> swipeDelete(WidgetTester tester) async {
    await tester.drag(find.text('Friday'), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  for (final (name, screen, path, stored) in [
    (
      'personal',
      const SetlistsListScreen() as Widget,
      'users/u1/setlists/g1',
      setlist,
    ),
    (
      'band',
      BandSetlistsScreen(band: band) as Widget,
      'bands/b1/setlists/g1',
      setlist.copyWith(bandId: 'b1'),
    ),
  ]) {
    testWidgets('$name: delete and Undo offline say saved on this phone', (
      tester,
    ) async {
      await open(tester, screen, path: path, stored: stored);
      phone.online = false;
      await swipeDelete(tester);
      expect(
        find.text('Setlist "Friday" deleted, saved on this phone'),
        findsOneWidget,
      );

      await tester.tap(find.text('Undo'));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        find.text('Setlist "Friday" restored, saved on this phone'),
        findsOneWidget,
      );
      // Well past the repository's own deadline: nothing escapes.
      await tester.pump(const Duration(seconds: 40));

      phone.reconnect();
      await tester.pumpAndSettle();
      final back = server.docs[path]!;
      expect(back['name'], 'Friday');
      expect((back['eventKit'] as Map)['people'], hasLength(1));
    });

    testWidgets('$name: a refused delete is said, with no Undo', (
      tester,
    ) async {
      await open(tester, screen, path: path, stored: stored);
      phone.writesRefused = true;
      await swipeDelete(tester);
      expect(
        find.textContaining('Could not delete the setlist.'),
        findsOneWidget,
      );
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('$name: share says when songs cannot be loaded', (
      tester,
    ) async {
      await open(tester, screen, path: path, stored: stored, songsFail: true);
      await tester.tap(find.byTooltip(RegExp('Open in metronome.*')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not load songs.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  }

  testWidgets('the event kit opened from a card knows its owner', (
    tester,
  ) async {
    await open(
      tester,
      const SetlistsListScreen(),
      path: 'users/u1/setlists/g1',
      stored: setlist,
    );
    await tester.tap(find.byTooltip('More: Friday'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Event kit'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(
      tester
          .widget<EventKitEditorScreen>(find.byType(EventKitEditorScreen))
          .ownerUid,
      'u1',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a gig key offline says saved on this phone and offers Undo', (
    tester,
  ) async {
    const path = 'users/u1/setlists/g1';
    await open(
      tester,
      SetlistViewScreen(setlist: setlist),
      path: path,
      stored: setlist,
    );
    phone.online = false;
    await tester.tap(find.text('120'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '120'), '92');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'First Song: key and BPM set for this gig, saved on this phone',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Undo'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(
      find.textContaining("back to the song's key and BPM"),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 40));

    phone.reconnect();
    await tester.pumpAndSettle();
    final items = server.docs[path]!['items'] as List;
    expect((items.single as Map)['bpmOverride'], isNull);
  });

  testWidgets('view: Perform says when songs cannot be loaded', (tester) async {
    await open(
      tester,
      SetlistViewScreen(setlist: setlist),
      path: 'users/u1/setlists/g1',
      stored: setlist,
      songsFail: true,
    );
    await tester.tap(find.text('Perform'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not load songs. '), findsWidgets);
    expect(find.widgetWithText(SnackBarAction, 'Retry'), findsOneWidget);
  });
}
