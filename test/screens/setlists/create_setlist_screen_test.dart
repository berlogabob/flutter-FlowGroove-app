import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/screens/setlists/create_setlist_screen.dart';
import 'package:flowgroove/widgets/menu_items_scope.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../../helpers/mocks.dart' show MockDataHelper;
import '../../helpers/mocks.mocks.dart';
import '../../helpers/setlist_repository_over_service.dart';

void main() {
  group('CreateSetlistScreen', () {
    // Was 'saves a new setlist with the provided bandId', which asserted that
    // `CreateSetlistScreen(bandId: 'band-123')` saved to the PERSONAL
    // collection. That combination is never produced by the app — every caller
    // passing a bandId also passes scope: band — and the result was invisible,
    // because the personal list filters out entries with a bandId. Band scope
    // is now derived from the setlist, so the case this covers is a genuinely
    // personal setlist: no band, saved personally.
    testWidgets('saves a new personal setlist to the personal collection', (
      tester,
    ) async {
      final firebaseUser = MockUser();
      when(firebaseUser.uid).thenReturn('test-user-id');

      final firestore = MockFirestoreService();
      when(firestore.saveSetlist(any, uid: anyNamed('uid')))
          .thenAnswer((_) async {});

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              AsyncValue<User?>.data(firebaseUser),
            ),
            firestoreProvider.overrideWithValue(firestore),
            setlistRepositoryProvider.overrideWithValue(
              SetlistRepositoryOverService(firestore),
            ),
            bandSongsProvider.overrideWith(
              (ref, bandId) => Stream<List<Song>>.value([]),
            ),
            setlistsProvider.overrideWith(
              (ref) => Stream<List<Setlist>>.value([]),
            ),
          ],
          child: const MaterialApp(home: CreateSetlistScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'Gig Night');
      // Save lives in the bottom PrimaryActionBar.
      await tester.tap(find.widgetWithText(PrimaryActionBar, 'Create Setlist'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final verification = verify(
        firestore.saveSetlist(captureAny, uid: 'test-user-id'),
      )..called(1);
      final savedSetlist = verification.captured.single as Setlist;
      expect(savedSetlist.name, 'Gig Night');
      expect(savedSetlist.bandId, isEmpty);
      verifyNever(firestore.saveBandSetlist(any, any));
    });

    testWidgets('a break with a custom label closes without an error', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              const AsyncValue<User?>.data(null),
            ),
            songsProvider.overrideWith((ref) => Stream.value(const <Song>[])),
            setlistsProvider.overrideWith(
              (ref) => Stream.value(const <Setlist>[]),
            ),
          ],
          child: const MaterialApp(home: CreateSetlistScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final breakButton = find.widgetWithText(TextButton, 'Break');
      await tester.ensureVisible(breakButton);
      await tester.tap(breakButton);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).last, 'EUSTACE');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.textContaining('EUSTACE'), findsOneWidget);
    });

    testWidgets('saves a band-scoped setlist to the shared band collection', (
      tester,
    ) async {
      final firebaseUser = MockUser();
      when(firebaseUser.uid).thenReturn('test-user-id');

      final firestore = MockFirestoreService();
      when(firestore.saveBandSetlist(any, any)).thenAnswer((_) async {});

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              AsyncValue<User?>.data(firebaseUser),
            ),
            firestoreProvider.overrideWithValue(firestore),
            setlistRepositoryProvider.overrideWithValue(
              SetlistRepositoryOverService(firestore),
            ),
            bandSongsProvider.overrideWith(
              (ref, bandId) => Stream<List<Song>>.value([]),
            ),
            setlistsProvider.overrideWith(
              (ref) => Stream<List<Setlist>>.value([]),
            ),
            bandSetlistsProvider.overrideWith(
              (ref, bandId) => Stream<List<Setlist>>.value([]),
            ),
          ],
          child: const MaterialApp(
            home: CreateSetlistScreen(
              bandId: 'band-123',
              storageScope: SetlistStorageScope.band,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'Shared Gig');
      // Save lives in the bottom PrimaryActionBar.
      await tester.tap(find.widgetWithText(PrimaryActionBar, 'Create Setlist'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final verification = verify(
        firestore.saveBandSetlist(captureAny, 'band-123'),
      )..called(1);
      final savedSetlist = verification.captured.single as Setlist;
      expect(savedSetlist.name, 'Shared Gig');
      expect(savedSetlist.bandId, 'band-123');
      verifyNever(firestore.saveSetlist(any, uid: anyNamed('uid')));
    });

    testWidgets(
      'a setlist carrying a bandId saves to the band even if scope says personal',
      (tester) async {
        // Regression: a caller that forgets `scope` used to send the edit into
        // users/{uid}/setlists, where the personal list then hid it (it filters
        // out a non-empty bandId). The save looked fine and the edit was gone.
        // Scope is derived from the setlist itself so that can't happen.
        final firebaseUser = MockUser();
        when(firebaseUser.uid).thenReturn('test-user-id');

        final firestore = MockFirestoreService();
        when(firestore.saveBandSetlist(any, any)).thenAnswer((_) async {});

        final existing = MockDataHelper.createMockSetlist(
          id: 'setlist-9',
          bandId: 'band-123',
          name: 'Band Gig',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentUserProvider.overrideWithValue(
                AsyncValue<User?>.data(firebaseUser),
              ),
              firestoreProvider.overrideWithValue(firestore),
              setlistRepositoryProvider.overrideWithValue(
                SetlistRepositoryOverService(firestore),
              ),
              bandSongsProvider.overrideWith(
                (ref, bandId) => Stream<List<Song>>.value([]),
              ),
              setlistsProvider.overrideWith(
                (ref) => Stream<List<Setlist>>.value([]),
              ),
              bandSetlistsProvider.overrideWith(
                (ref, bandId) => Stream<List<Setlist>>.value([]),
              ),
            ],
            child: MaterialApp(home: CreateSetlistScreen(setlist: existing)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(PrimaryActionBar, 'Save Changes'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        verify(firestore.saveBandSetlist(any, 'band-123')).called(1);
        verifyNever(firestore.saveSetlist(any, uid: anyNamed('uid')));
      },
    );

    testWidgets('shows an error instead of throwing when shared save fails', (
      tester,
    ) async {
      final firebaseUser = MockUser();
      when(firebaseUser.uid).thenReturn('test-user-id');

      final firestore = MockFirestoreService();
      when(firestore.saveBandSetlist(any, any))
          .thenThrow(Exception('permission-denied'));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            currentUserProvider.overrideWithValue(
              AsyncValue<User?>.data(firebaseUser),
            ),
            firestoreProvider.overrideWithValue(firestore),
            setlistRepositoryProvider.overrideWithValue(
              SetlistRepositoryOverService(firestore),
            ),
            bandSongsProvider.overrideWith(
              (ref, bandId) => Stream<List<Song>>.value([]),
            ),
          ],
          child: const MaterialApp(
            home: CreateSetlistScreen(
              bandId: 'band-123',
              storageScope: SetlistStorageScope.band,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'Shared Gig');
      // Save lives in the bottom PrimaryActionBar.
      await tester.tap(find.widgetWithText(PrimaryActionBar, 'Create Setlist'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Band setlist "Shared Gig" is not saved. '
          'You do not have permission to do this.',
        ),
        findsOneWidget,
      );
      // No top app bar in this standalone pump (no shell to show it in the
      // bottom bar); the screen still publishes the title locally.
      final scope = tester.widget<MenuItemsScope>(find.byType(MenuItemsScope));
      expect(scope.title, 'Create Band Setlist');
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'edit mode renders an unresolvable entry as a placeholder row and '
      'round-trips it unchanged on save',
      (tester) async {
        final firebaseUser = MockUser();
        when(firebaseUser.uid).thenReturn('test-user-id');

        final firestore = MockFirestoreService();
        when(firestore.saveSetlist(any, uid: anyNamed('uid')))
            .thenAnswer((_) async {});

        // One entry resolves (song-1), one doesn't (orphan-song) — e.g. the
        // song behind it was deleted. Both must survive editing and saving.
        final existingSetlist = Setlist(
          id: 'setlist-1',
          bandId: '',
          name: 'Gig Night',
          items: const [
            SetlistItem(id: 'item-1', songId: 'song-1'),
            SetlistItem(id: 'item-2', songId: 'orphan-song'),
          ],
          songIds: const ['song-1', 'orphan-song'],
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );
        final song = Song(
          id: 'song-1',
          title: 'Known Song',
          artist: 'Known Artist',
          createdAt: DateTime(2024),
          updatedAt: DateTime(2024),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentUserProvider.overrideWithValue(
                AsyncValue<User?>.data(firebaseUser),
              ),
              firestoreProvider.overrideWithValue(firestore),
              setlistRepositoryProvider.overrideWithValue(
                SetlistRepositoryOverService(firestore),
              ),
              songsProvider.overrideWith(
                (ref) => Stream<List<Song>>.value([song]),
              ),
              setlistsProvider.overrideWith(
                (ref) => Stream<List<Setlist>>.value([existingSetlist]),
              ),
            ],
            child: MaterialApp(
              home: CreateSetlistScreen(setlist: existingSetlist),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Both entries are rendered — the raw count, not just the resolvable
        // one — and the orphan shows as an "Unavailable song" placeholder
        // instead of being dropped.
        expect(find.text('Songs (2)'), findsOneWidget);
        expect(find.text('Known Song'), findsOneWidget);
        expect(find.text('Unavailable song'), findsOneWidget);

        await tester.tap(find.widgetWithText(PrimaryActionBar, 'Save Changes'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final verification = verify(
          firestore.saveSetlist(captureAny, uid: 'test-user-id'),
        )..called(1);
        final savedSetlist = verification.captured.single as Setlist;

        // No silent deletion: both entries, including the orphan, round-trip
        // unchanged.
        expect(savedSetlist.items.map((item) => item.songId).toList(), [
          'song-1',
          'orphan-song',
        ]);
        expect(savedSetlist.songIds, ['song-1', 'orphan-song']);
      },
    );

    group('a bandmate saves while this form is open', () {
      final opened = Setlist(
        id: 'setlist-1',
        bandId: 'band-123',
        name: 'Gig Night',
        items: const [SetlistItem(id: 'item-1', songId: 'song-1')],
        songIds: const ['song-1'],
        createdAt: DateTime(2024),
        updatedAt: DateTime(2024),
      );

      Future<MockFirestoreService> openForm(
        WidgetTester tester,
        StreamController<List<Setlist>> live,
      ) async {
        final firebaseUser = MockUser();
        when(firebaseUser.uid).thenReturn('test-user-id');
        final firestore = MockFirestoreService();
        when(firestore.saveBandSetlist(any, any)).thenAnswer((_) async {});
        final repository = SetlistRepositoryOverService(firestore);
        // What the library shows is what the server holds.
        final stored = live.stream.listen(
          (setlists) => repository.stored = setlists.firstOrNull,
        );
        addTearDown(stored.cancel);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              currentUserProvider.overrideWithValue(
                AsyncValue<User?>.data(firebaseUser),
              ),
              firestoreProvider.overrideWithValue(firestore),
              setlistRepositoryProvider.overrideWithValue(repository),
              bandSongsProvider.overrideWith(
                (ref, bandId) => Stream<List<Song>>.value([
                  Song(
                    id: 'song-1',
                    title: 'Known Song',
                    artist: 'Known Artist',
                    createdAt: DateTime(2024),
                    updatedAt: DateTime(2024),
                  ),
                ]),
              ),
              bandSetlistsProvider.overrideWith((ref, bandId) => live.stream),
            ],
            child: MaterialApp(home: CreateSetlistScreen(setlist: opened)),
          ),
        );
        await tester.pumpAndSettle();
        return firestore;
      }

      Future<Setlist> save(
        WidgetTester tester,
        MockFirestoreService firestore,
      ) async {
        await tester.enterText(find.byType(TextFormField).first, 'Gig Night!');
        await tester.tap(find.widgetWithText(PrimaryActionBar, 'Save Changes'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        return verify(firestore.saveBandSetlist(captureAny, 'band-123'))
                .captured
                .single
            as Setlist;
      }

      testWidgets('their added song survives this save, and the user is told', (
        tester,
      ) async {
        // Nothing else watches the band list here: the form must keep it
        // subscribed itself, or the save rebases on nothing.
        final live = StreamController<List<Setlist>>.broadcast();
        addTearDown(live.close);
        final firestore = await openForm(tester, live);

        live.add([
          opened.copyWith(
            items: const [
              SetlistItem(id: 'item-1', songId: 'song-1'),
              SetlistItem(id: 'item-2', songId: 'song-2'),
            ],
            eventLocation: 'New venue',
            updatedAt: DateTime(2025),
          ),
        ]);
        await tester.pump();

        final saved = await save(tester, firestore);
        expect(saved.name, 'Gig Night!');
        expect(saved.songIds, ['song-1', 'song-2']);
        expect(saved.eventLocation, 'New venue');
        expect(find.textContaining('changes made meanwhile'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
      });

      testWidgets('both changed the same field: the user is told', (
        tester,
      ) async {
        final live = StreamController<List<Setlist>>.broadcast();
        addTearDown(live.close);
        final firestore = await openForm(tester, live);

        live.add([
          opened.copyWith(name: 'Their name', updatedAt: DateTime(2025)),
        ]);
        await tester.pump();

        final saved = await save(tester, firestore);
        expect(saved.name, 'Gig Night!');
        expect(
          find.textContaining('Someone else also changed the name'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 5));
      });

      testWidgets('a setlist deleted meanwhile is restored, and said so', (
        tester,
      ) async {
        final live = StreamController<List<Setlist>>.broadcast();
        addTearDown(live.close);
        final firestore = await openForm(tester, live);

        live.add(const []);
        await tester.pump();

        final saved = await save(tester, firestore);
        expect(saved.songIds, ['song-1']);
        expect(find.textContaining('deleted meanwhile'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
      });
    });
  });
}
