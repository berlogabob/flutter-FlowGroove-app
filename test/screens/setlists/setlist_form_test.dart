// The setlist form: the optional start time, changes made while a save is on
// its way, Undo and Retry.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/screens/setlists/create_setlist_screen.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flowgroove/widgets/setlist_break_row.dart';
import 'package:flowgroove/widgets/setlist_song_row.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/two_phones.dart';

const _path = 'users/u1/setlists/sl1';

void main() {
  final opened = Setlist(
    id: 'sl1',
    bandId: '',
    name: 'Club gig',
    items: [
      const SetlistItem(id: 'a', songId: 's1', songTitle: 'First Song'),
      SetlistItem.breakItem(id: 'b', breakType: 'break', label: 'Pause'),
      const SetlistItem(id: 'c', songId: 's2', songTitle: 'Second Song'),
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
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
  ];

  late FakeServer server;
  late FakePhone phone;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    deviceNetwork('wifi');
    server = FakeServer();
    phone = FakePhone(server);
  });

  Setlist stored() => Setlist.fromJson(server.docs.values.single);

  /// Opens the form for [setlist] on top of a list page.
  Future<void> open(
    WidgetTester tester,
    Setlist? setlist, {
    Stream<List<Song>> Function()? library,
  }) async {
    if (setlist != null) {
      server.put(_path, setlist.toJsonForSave());
      phone.sync();
    }
    final auth = signedIn();
    final repository = FirestoreSetlistRepository(firestore: phone, auth: auth);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          currentUserProvider.overrideWithValue(
            AsyncValue<User?>.data(auth.currentUser),
          ),
          firestoreProvider.overrideWithValue(ServiceOver(repository)),
          setlistRepositoryProvider.overrideWithValue(repository),
          songsProvider.overrideWith(
            (ref) => library?.call() ?? Stream.value(songs),
          ),
          setlistsProvider.overrideWith(
            (ref) => Stream.value([
              for (final doc in phone.local.values) Setlist.fromJson(doc),
            ]),
          ),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CreateSetlistScreen(setlist: setlist),
                  ),
                ),
                child: const Text('Open form'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
  }

  Future<void> openDetails(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Show event details'));
    await tester.pumpAndSettle();
  }

  Future<void> tapSave(WidgetTester tester) async {
    await tester.tap(find.byType(PrimaryActionBar));
    await tester.pump();
  }

  final form = find.byType(CreateSetlistScreen);
  Finder nameField() => find.byType(TextFormField).first;

  group('start time', () {
    testWidgets('a gig with a day only shows no time', (tester) async {
      await open(tester, opened.copyWith(eventDateTime: DateTime(2027, 6, 12)));
      await openDetails(tester);
      expect(find.text('Jun 12, 2027'), findsOneWidget);
      expect(find.text('Tap to select time'), findsOneWidget);
      expect(find.textContaining('00:00'), findsNothing);
    });

    testWidgets('a time can be set, survives another day, and can be cleared', (
      tester,
    ) async {
      await open(tester, opened.copyWith(eventDateTime: DateTime(2027, 6, 12)));
      await openDetails(tester);
      await tester.tap(find.text('Start Time'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK')); // The picker starts at 19:00.
      await tester.pumpAndSettle();
      expect(find.text('19:00'), findsOneWidget);

      await tester.tap(find.text('Event Date'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('Jun 20, 2027'), findsOneWidget);
      expect(find.text('19:00'), findsOneWidget);

      await tapSave(tester);
      await tester.pumpAndSettle();
      expect(form, findsNothing);
      expect(server.docs[_path]!['eventDateTime'], '2027-06-20T19:00:00.000');

      await open(tester, stored());
      await openDetails(tester);
      await tester.tap(find.byTooltip('Clear time'));
      await tester.pumpAndSettle();
      await tapSave(tester);
      await tester.pumpAndSettle();
      expect(server.docs[_path]!['eventDateTime'], '2027-06-20T00:00:00.000');
    });

    testWidgets('without a day there is no time to choose', (tester) async {
      await open(tester, opened);
      await openDetails(tester);
      await tester.tap(find.text('Start Time'));
      await tester.pumpAndSettle();
      expect(find.byType(TimePickerDialog), findsNothing);
    });
  });

  group('changes made while a save is on its way', () {
    testWidgets('stay in the form, not saved, and the next save has them', (
      tester,
    ) async {
      await open(tester, opened);
      phone.online = false;
      await tester.enterText(nameField(), 'Festival');
      await tapSave(tester);
      await tester.enterText(nameField(), 'Festival, day 2');
      await tester.drag(
        find.byType(SetlistSongRow).last,
        const Offset(-600, 0),
      );
      for (var second = 0; second < 11; second++) {
        await tester.pump(const Duration(seconds: 1));
      }
      // The form waits a moment before it closes.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(form, findsOneWidget);
      expect(find.text('Festival, day 2'), findsOneWidget);
      expect(find.textContaining('Save again'), findsOneWidget);
      // Leaving asks first.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Discard Changes?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      phone.reconnect();
      await tester.pumpAndSettle();
      expect(stored().name, 'Festival');
      await tapSave(tester);
      await tester.pumpAndSettle();
      expect(form, findsNothing);
      expect(stored().name, 'Festival, day 2');
      expect(stored().items.map((i) => i.id), ['a', 'b']);
    });

    testWidgets('also right after the answer, and back to the old text', (
      tester,
    ) async {
      await open(tester, opened);
      await tester.enterText(nameField(), 'Festival');
      await tapSave(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(stored().name, 'Festival');
      await tester.enterText(nameField(), 'Club gig');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(form, findsOneWidget);

      await tapSave(tester);
      await tester.pumpAndSettle();
      expect(form, findsNothing);
      expect(stored().name, 'Club gig');
    });

    testWidgets('a new setlist is not created twice', (tester) async {
      await open(tester, null);
      await tester.enterText(nameField(), 'New gig');
      await tapSave(tester);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(nameField(), 'New gig, late show');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(form, findsOneWidget);
      await tapSave(tester);
      await tester.pumpAndSettle();
      expect(form, findsNothing);
      expect(stored().name, 'New gig, late show');
    });

    testWidgets('an open sheet stays open', (tester) async {
      await open(tester, opened);
      await tester.enterText(nameField(), 'Festival');
      await tapSave(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Break'));
      await tester.pumpAndSettle();
      expect(find.text('Custom label (optional)'), findsOneWidget);
      expect(stored().name, 'Festival');
    });
  });

  group('Undo', () {
    testWidgets('of the last row works after another one was removed', (
      tester,
    ) async {
      await open(tester, opened);
      VoidCallback undo() => tester
          .widget<SnackBarAction>(find.byType(SnackBarAction).last)
          .onPressed;
      await tester.drag(
        find.byType(SetlistSongRow).last,
        const Offset(-600, 0),
      );
      await tester.pumpAndSettle();
      final first = undo();
      await tester.drag(find.byType(SetlistBreakRow), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Second Song'), findsNothing);

      first();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Second Song'), findsOneWidget);

      // Undo after the form is gone does nothing.
      await tester.drag(
        find.byType(SetlistSongRow).last,
        const Offset(-600, 0),
      );
      await tester.pumpAndSettle();
      final late = undo();
      await tester.pumpWidget(const SizedBox.shrink());
      late();
      expect(tester.takeException(), isNull);
    });
  });

  group('songs', () {
    testWidgets('Retry loads your own songs, and then saving works', (
      tester,
    ) async {
      var works = false;
      await open(
        tester,
        opened,
        library: () => works
            ? Stream.value(songs)
            : Stream<List<Song>>.error(Exception('no connection')),
      );
      works = true;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Retry'), findsNothing);

      await tester.enterText(nameField(), 'Festival');
      await tapSave(tester);
      await tester.pumpAndSettle();
      expect(stored().name, 'Festival');
    });

    testWidgets('an empty library does not block saving', (tester) async {
      await open(tester, opened, library: () => Stream.value(const []));
      await tester.enterText(nameField(), 'Festival');
      await tapSave(tester);
      await tester.pumpAndSettle();
      expect(stored().name, 'Festival');
      expect(stored().items, hasLength(3));
    });
  });
}
