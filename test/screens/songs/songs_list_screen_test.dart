import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/screens/songs/songs_list_screen.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flowgroove/widgets/custom_text_field.dart';
import 'package:flowgroove/widgets/unified_item/song_card_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/metronome_test_runtime.dart';
import '../../helpers/mocks.mocks.dart';
import '../../helpers/routed_test_harness.dart';

AppUser createTestUser() {
  return AppUser(
    uid: 'test-user-id',
    displayName: 'Test User',
    email: 'test@example.com',
    createdAt: DateTime(2024),
  );
}

Song createTestSong({
  String id = 'test-song-id',
  String title = 'Test Song',
  String artist = 'Test Artist',
  int? originalBPM,
  int? ourBPM,
  String? originalKey,
  String? ourKey,
  List<String> tags = const [],
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    originalBPM: originalBPM,
    ourBPM: ourBPM,
    originalKey: originalKey,
    ourKey: ourKey,
    tags: tags,
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );
}

class _FailingDelete extends Fake implements SongRepository {
  @override
  Future<void> deleteSong(String songId, {String? uid}) async =>
      throw StateError('secret internals');
}

void main() {
  group('SongsListScreen', () {
    late AppUser mockUser;

    List<dynamic> overridesFor({
      required Stream<List<Song>> songs,
      Stream<List<Band>>? bands,
    }) => [
      appUserProvider.overrideWith(() => TestAppUserNotifier(mockUser)),
      songsProvider.overrideWith((ref) => songs),
      bandsProvider.overrideWith(
        (ref) => bands ?? Stream<List<Band>>.value([]),
      ),
    ];

    setUp(() {
      mockUser = createTestUser();
    });

    testWidgets('four roots expose the same global More items', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/home',
        overrides: [
          ...overridesFor(songs: Stream.value([])),
          setlistsProvider.overrideWith(
            (ref) => Stream<List<Setlist>>.value([]),
          ),
          guestEventsProvider.overrideWith(
            (ref) => Stream<List<Setlist>>.value([]),
          ),
        ],
      );
      for (final tab in ['Home', 'Songs', 'Bands', 'Setlists']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        await tester.tap(find.text('More'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widgetList<ListTile>(find.byType(ListTile))
              .map((tile) => (tile.title! as Text).data)
              .toList(),
          [
            'Metronome',
            'Tuner',
            'Recorder',
            'Practice',
            'Test User',
            'Settings',
            'Help for this screen',
            'Support',
          ],
        );
        Navigator.of(tester.element(find.text('Support'))).pop();
        await tester.pumpAndSettle();
      }
    });

    testWidgets('empty library disables duplicate search and CSV export', (
      tester,
    ) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream.value([])),
      );
      await tester.tap(find.byTooltip('Library actions'));
      await tester.pumpAndSettle();
      for (final label in ['Find duplicates', 'Export songs']) {
        expect(
          tester
              .widget<PopupMenuItem<VoidCallback>>(
                find.ancestor(
                  of: find.text(label),
                  matching: find.byType(PopupMenuItem<VoidCallback>),
                ),
              )
              .enabled,
          isFalse,
        );
      }
      expect(find.text('Browse catalog'), findsOneWidget);
      expect(find.text('Import songs'), findsOneWidget);
    });

    testWidgets('renders songs list screen with title and search', (
      tester,
    ) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value([])),
      );

      // No top app bar; only the shell's Songs nav tab label names the
      // screen (root screens show no title anywhere else).
      expect(find.text('Songs'), findsOneWidget);
      expect(find.text('Search...'), findsOneWidget);
      expect(find.text('Filters:'), findsOneWidget);
      expect(find.byIcon(Icons.sort), findsOneWidget);
    });

    testWidgets('a failed delete says so without the exception text', (
      tester,
    ) async {
      final user = MockUser();
      when(user.uid).thenReturn('test-user-id');
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: [
          ...overridesFor(songs: Stream.value([createTestSong()])),
          currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
          songRepositoryProvider.overrideWithValue(_FailingDelete()),
        ],
      );
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete').last);
      await tester.pumpAndSettle();

      expect(
        find.text('Could not delete the song. Please try again.'),
        findsOneWidget,
      );
      expect(find.textContaining('secret internals'), findsNothing);
    });

    testWidgets('active filters join the Filters row without moving it', (
      tester,
    ) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(
          songs: Stream.value([createTestSong(ourKey: 'G', ourBPM: 100)]),
        ),
      );
      final label = find.text('Filters:');
      final top = tester.getTopLeft(label).dy;
      final list = tester.getTopLeft(find.text('Test Song')).dy;

      ProviderScope.containerOf(tester.element(label))
          .read(songsFilterSortProvider.notifier)
          .setKeyFilter('G');
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(label).dy, top);
      expect(tester.getTopLeft(find.text('Test Song')).dy, list);
      expect(
        tester.getCenter(find.text('Key: G')).dy,
        closeTo(tester.getCenter(label).dy, 1),
      );
    });

    testWidgets('create song FAB exposes an accessible action name', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        await pumpRoutedTestApp(
          tester,
          initialLocation: '/main/songs',
          overrides: overridesFor(songs: Stream<List<Song>>.value([])),
        );

        expect(
          tester
              .getSemantics(find.byType(FloatingActionButton))
              .getSemanticsData()
              .label,
          'Add song',
        );
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('displays empty state when no songs exist', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value([])),
      );

      expect(find.text('No songs yet'), findsOneWidget);
      expect(find.text('Tap + to add your first song'), findsOneWidget);
      expect(find.text('Add Song'), findsOneWidget);
    });

    testWidgets('displays song cards with artist, BPM, key, and tags', (
      tester,
    ) async {
      final songs = [
        createTestSong(
          id: '1',
          title: 'Song One',
          artist: 'Artist One',
          originalBPM: 120,
          originalKey: 'C',
          tags: ['practice'],
        ),
        createTestSong(
          id: '2',
          title: 'Song Two',
          artist: 'Artist Two',
          ourBPM: 130,
          ourKey: 'G',
        ),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      expect(find.text('Song One'), findsOneWidget);
      expect(find.text('Artist One'), findsOneWidget);
      // #86 rail: BPM renders as a bare number beside the speed icon.
      expect(find.text('120'), findsOneWidget);
      expect(find.text('C'), findsOneWidget);
      expect(find.text('Song Two'), findsOneWidget);
      expect(find.text('130'), findsOneWidget);
      expect(find.text('G'), findsOneWidget);
      // Song cards deliberately have no leading icon — text gets the room.
      // (The single match is the shell's selected Songs nav tab icon.)
      expect(find.byIcon(Icons.music_note), findsOneWidget);
      expect(find.byTooltip('More'), findsNWidgets(2));
      expect(find.byTooltip('Metronome'), findsNWidgets(2));

      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      expect(find.text('Open in Tuner'), findsOneWidget);
    });

    testWidgets('shows a muted -- BPM placeholder when a song has no tempo', (
      tester,
    ) async {
      final songs = [
        createTestSong(
          id: 'no-bpm-song',
          title: 'No BPM Song',
          artist: 'No Tempo Artist',
          ourKey: 'C',
        ),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      expect(find.text('-- BPM'), findsOneWidget);
    });

    testWidgets('shows metronome action for songs with tempo data', (
      tester,
    ) async {
      final songs = [
        createTestSong(
          id: 'tempo-song',
          title: 'Tempo Song',
          artist: 'Practice Artist',
          ourBPM: 130,
        ),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Metronome'), findsOneWidget);
    });

    testWidgets('shows metronome action for saved beat pattern settings', (
      tester,
    ) async {
      final songs = [
        createTestSong(
          id: 'pattern-song',
          title: 'Pattern Song',
          artist: 'Practice Artist',
        ).copyWith(accentBeats: 5, regularBeats: 2),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Metronome'), findsOneWidget);
    });

    testWidgets('opens song settings in metronome without starting playback', (
      tester,
    ) async {
      final song =
          createTestSong(
            id: 'metronome-song',
            title: 'Metronome Song',
            artist: 'Practice Artist',
            ourBPM: 142,
          ).copyWith(
            accentBeats: 5,
            regularBeats: 2,
            beatModes: const [
              [BeatMode.accent, BeatMode.normal],
              [BeatMode.normal, BeatMode.silent],
            ],
          );
      final runtime = MetronomeTestRuntime();
      final container = ProviderContainer(
        overrides: [
          ...overridesFor(songs: Stream<List<Song>>.value([song])),
          ...buildMetronomeTestOverrides(
            runtime: runtime,
            overrideMetronomeProvider: true,
          ),
        ].cast(),
      );
      final router = createRoutedTestRouter(
        initialLocation: '/main/songs',
        routes: [
          GoRoute(
            path: '/main/songs',
            name: 'songs',
            builder: (context, state) => const SongsListScreen(),
          ),
          GoRoute(
            path: '/main/metronome',
            name: 'metronome',
            builder: (context, state) => const TestRouteMarker('metronome'),
          ),
        ],
      );

      addTearDown(container.dispose);
      addTearDown(router.dispose);
      addTearDown(runtime.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Metronome'));
      await tester.pumpAndSettle();

      final metronomeState = container.read(metronomeProvider);
      // metronome is a pushed route: the router's reported URI goes stale,
      // so the rendered marker is the navigation signal.
      expect(find.text('route:metronome'), findsOneWidget);
      expect(metronomeState.loadedSong?.id, 'metronome-song');
      expect(metronomeState.bpm, 142);
      expect(metronomeState.accentBeats, 5);
      expect(metronomeState.regularBeats, 2);
      expect(metronomeState.beatModes, song.beatModes);
      expect(metronomeState.isPlaying, isFalse);
    });

    testWidgets('user can pick which quick action is pinned', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(
          songs: Stream<List<Song>>.value([createTestSong()]),
        ),
      );

      expect(find.byTooltip('Metronome'), findsOneWidget);

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quick action…'));
      await tester.pumpAndSettle();
      expect(find.text('Quick action'), findsOneWidget);
      expect(
        find.text('Sets what the pinned button on song cards does'),
        findsOneWidget,
      );
      await tester.tap(find.text('Open in Tuner'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Open in Tuner'), findsOneWidget);
      expect(find.byTooltip('Metronome'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SongQuickActionNotifier.prefsKey), 'tuner');
    });

    testWidgets('"Add to band…" opens a picker listing all bands', (
      tester,
    ) async {
      // "Add to band…" only offers bands the user can write to (editor/admin
      // in the derived uid arrays), so the fixtures need a membership.
      final bands = [
        Band(
          id: 'band-1',
          name: 'First Band',
          createdBy: 'test-user-id',
          createdAt: DateTime(2024),
          members: [BandMember(uid: mockUser.uid, role: BandMember.roleEditor)],
        ),
        Band(
          id: 'band-2',
          name: 'Second Band',
          createdBy: 'test-user-id',
          createdAt: DateTime(2024),
          members: [BandMember(uid: mockUser.uid, role: BandMember.roleAdmin)],
        ),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(
          songs: Stream<List<Song>>.value([createTestSong()]),
          bands: Stream<List<Band>>.value(bands),
        ),
      );

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      // One menu entry, not one per band.
      expect(find.text('Add to band…'), findsOneWidget);
      expect(find.text('First Band'), findsNothing);

      await tester.tap(find.text('Add to band…'));
      await tester.pumpAndSettle();
      expect(find.text('First Band'), findsOneWidget);
      expect(find.text('Second Band'), findsOneWidget);
      // Frame: heading, the song named in the sub line, member count and the
      // narrower role; admins are implied.
      expect(find.text('Add to band…'), findsOneWidget);
      expect(
        find.text('Choose the band to save "${createTestSong().title}" to'),
        findsOneWidget,
      );
      expect(find.text("1 member · You're editor"), findsOneWidget);
      expect(find.text('1 member'), findsOneWidget);
    });

    testWidgets('"Add to band…" tells a viewer why it cannot add', (
      tester,
    ) async {
      // UX audit P1-11: the entry stays, and tapping it gives the reason.
      final bands = [
        Band(
          id: 'band-1',
          name: 'First Band',
          createdBy: 'someone-else',
          createdAt: DateTime(2024),
          members: [BandMember(uid: mockUser.uid, role: BandMember.roleViewer)],
        ),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(
          songs: Stream<List<Song>>.value([createTestSong()]),
          bands: Stream<List<Band>>.value(bands),
        ),
      );

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to band…'));
      await tester.pumpAndSettle();

      expect(find.text('First Band'), findsNothing);
      expect(
        find.textContaining('Only band editors can add songs'),
        findsOneWidget,
      );
    });

    testWidgets('filters songs by title', (tester) async {
      final songs = [
        createTestSong(id: '1', title: 'Ballad', artist: 'A'),
        createTestSong(id: '2', title: 'Anthem', artist: 'B'),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      await tester.enterText(find.byType(TextField), 'Ballad');
      await tester.pump();

      expect(find.text('Ballad'), findsWidgets);
      expect(find.text('Anthem'), findsNothing);
    });

    testWidgets('shows search empty state when no songs match', (tester) async {
      final songs = [createTestSong(id: '1', title: 'Ballad', artist: 'A')];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      await tester.enterText(find.byType(TextField), 'missing');
      await tester.pump();

      expect(find.text('No results found'), findsOneWidget);
      expect(
        find.text('Nothing matches "missing". Try fewer or different words.'),
        findsOneWidget,
      );
    });

    testWidgets(
      'library actions survive the branch first mounting under a child route',
      (tester) async {
        // Regression (device 2026-07-16): entering the songs branch for the
        // first time BELOW its root (e.g. Practice → a song's Lab) made the
        // songs root register its menu under the child's uri — the Songs
        // tab's ⋮ then showed only the global Profile/Settings rows.
        await pumpRoutedTestApp(
          tester,
          initialLocation: '/main/songs/add', // deep entry, root never visited
          overrides: overridesFor(
            songs: Stream<List<Song>>.value([createTestSong()]),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('route:add-song'), findsOneWidget);

        // Back to the songs root, open the bottom-bar menu.
        await tester.tap(find.byIcon(Icons.arrow_back));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Library actions'));
        await tester.pumpAndSettle();

        expect(find.text('Find duplicates'), findsOneWidget);
        expect(find.text('Browse catalog'), findsOneWidget);
      },
    );

    testWidgets('a message does not cover the add button', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream.value([])),
        themeMode: ThemeMode.light,
      );
      await tester.pumpAndSettle();
      showAppSnackBar(
        tester.element(find.byType(FloatingActionButton)),
        'Song deleted',
        actionLabel: 'Undo',
        onAction: () {},
      );
      await tester.pumpAndSettle();

      final message = find.descendant(
        of: find.byType(SnackBar),
        matching: find.byType(Material),
      );
      expect(find.text('Song deleted'), findsOneWidget);
      expect(
        tester
            .getRect(message.first)
            .overlaps(tester.getRect(find.byType(FloatingActionButton))),
        isFalse,
      );
    });

    testWidgets('navigates to add song from FAB', (tester) async {
      final router = await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value([])),
      );

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();

      expect(currentRouterUri(router).path, '/main/songs/add');
      expect(find.text('route:add-song'), findsOneWidget);
    });

    testWidgets('navigates to add song from empty state CTA', (tester) async {
      final router = await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value([])),
      );

      await tester.tap(find.widgetWithText(OutlinedButton, 'Add Song'));
      await tester.pumpAndSettle();

      expect(currentRouterUri(router).path, '/main/songs/add');
      expect(find.text('route:add-song'), findsOneWidget);
    });

    testWidgets('opens CSV import dialog from library actions', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value([])),
      );

      await tester.tap(find.byTooltip('Library actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Import songs'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Import songs (CSV or JSON)'), findsOneWidget);
      expect(find.text('Select CSV file'), findsOneWidget);
      expect(find.text('Paste from clipboard'), findsOneWidget);
    });

    testWidgets('opens CSV export dialog from library actions', (tester) async {
      final songs = [
        createTestSong(id: '1', title: 'Song One', artist: 'Artist One'),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      await tester.tap(find.byTooltip('Library actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export songs'));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Export Songs'), findsOneWidget);
      expect(find.text('Export 1 song(s) to CSV file:'), findsOneWidget);
      expect(find.text('Save to Device'), findsOneWidget);
      // Save is the one filled button; Share is the outlined one.
      expect(find.widgetWithText(OutlinedButton, 'Share'), findsOneWidget);
      expect(
        find.widgetWithText(ElevatedButton, 'Save to Device'),
        findsOneWidget,
      );
    });

    testWidgets('song card menu ends with Delete below a divider', (
      tester,
    ) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(
          songs: Stream<List<Song>>.value([createTestSong()]),
        ),
      );
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      final divider = tester.getCenter(find.byType(PopupMenuDivider)).dy;
      expect(
        tester.getCenter(find.text('Quick action…')).dy,
        lessThan(divider),
      );
      expect(tester.getCenter(find.text('Delete')).dy, greaterThan(divider));
    });

    testWidgets('shows loading indicator while songs are loading', (
      tester,
    ) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: const Stream<List<Song>>.empty()),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets(
      'key filter matches a flat-stored key against its sharp chip (Ab == G#)',
      (tester) async {
        final songs = [
          createTestSong(
            id: '1',
            title: 'Flat Song',
            artist: 'A',
            ourKey: 'Ab',
          ),
          createTestSong(id: '2', title: 'C Song', artist: 'B', ourKey: 'C'),
          createTestSong(id: '3', title: 'No Key Song', artist: 'D'),
        ];

        await pumpRoutedTestApp(
          tester,
          initialLocation: '/main/songs',
          overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
        );

        // Open the Key / BPM filter sheet, choose Major and select G#.
        await tester.tap(find.text('Key / BPM'));
        await tester.pumpAndSettle();
        // Frame: BPM input with the "Any BPM" hint and a visible clear button.
        expect(find.text('Any BPM'), findsOneWidget);
        expect(find.text('Clear All Filters'), findsOneWidget);
        // Root chips stay hidden until Major or Minor is chosen.
        expect(find.textContaining('G#'), findsNothing);
        await tester.tap(find.text('Major'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('G#'));
        await tester.pumpAndSettle();

        // Dismiss the bottom sheet via the barrier.
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        expect(find.text('Flat Song'), findsOneWidget);
        expect(find.text('C Song'), findsNothing);
        // A song with no key must never match a specific key filter.
        expect(find.text('No Key Song'), findsNothing);
      },
    );

    testWidgets('Major/Minor toggle produces a minor-suffixed key filter', (
      tester,
    ) async {
      final songs = [
        createTestSong(id: '1', title: 'Minor Song', artist: 'A', ourKey: 'cm'),
        createTestSong(id: '2', title: 'Major Song', artist: 'B', ourKey: 'C'),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      await tester.tap(find.text('Key / BPM'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Minor'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cm'));
      await tester.pumpAndSettle();

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(find.text('Minor Song'), findsOneWidget);
      expect(find.text('Major Song'), findsNothing);
    });

    testWidgets('BPM input offers exact BPMs and Any BPM clears the filter', (
      tester,
    ) async {
      final songs = [
        createTestSong(id: '1', title: 'Slow Song', artist: 'A', ourBPM: 60),
        createTestSong(id: '2', title: 'Fast Song', artist: 'B', ourBPM: 140),
      ];

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/songs',
        overrides: overridesFor(songs: Stream<List<Song>>.value(songs)),
      );

      await tester.tap(find.text('Key / BPM'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CustomTextField));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exact 140 BPM'));
      await tester.pumpAndSettle();
      expect(find.text('Exact 140 BPM'), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.text('Fast Song'), findsOneWidget);
      expect(find.text('Slow Song'), findsNothing);
    });
  });

  test('key and BPM filters can be cleared again', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final n = c.read(songsFilterSortProvider.notifier);
    n.setKeyFilter('G');
    n.setBpmFilter(100);
    expect(c.read(songsFilterSortProvider).keyFilter, 'G');
    expect(c.read(songsFilterSortProvider).bpmFilter, 100);
    n.setKeyFilter(null);
    n.setBpmFilter(null);
    expect(c.read(songsFilterSortProvider).keyFilter, isNull);
    expect(c.read(songsFilterSortProvider).bpmFilter, isNull);
  });
}
