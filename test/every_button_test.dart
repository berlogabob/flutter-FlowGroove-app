// Presses every button, long press and text field of the app, on the made-up
// band of the design renders: no phone, no login, no network. Left out of a
// plain `flutter test`; docs/testing/every-button.md says how to run it.
import 'package:button_walk/button_walk.dart';
import 'package:clock/clock.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/repositories/rehearsal_repository.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/screens/songs/components/collapsible_section.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart' show when;

import 'design_render/fixtures.dart';
import 'design_render/fonts.dart';
import 'helpers/metronome_test_runtime.dart';
import 'helpers/mocks.dart';
import 'helpers/mocks.mocks.dart';
import 'helpers/routed_test_harness.dart';
import 'repositories/mock_repositories.dart' show MockSetlistRepository;

void main() {
  final folder = walkFolder();

  if (folder != null) setUpAll(loadAppFonts);

  testWidgets(
    'every button',
    (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(412 * 3, 915 * 3);
      addTearDown(tester.view.reset);
      await setupRenderApiKeys();
      final system = SystemAnswers(tester.binding.defaultBinaryMessenger);
      final report = await withClock(
        Clock.fixed(DateTime(2026, 1, 15, 10)),
        () => walkIn(folder!, tester, _FlowGroove(tester, system)),
      );
      system.release();
      expect(report['errors'], isEmpty);
      expect(report['problems'], isEmpty);
    },
    skip: folder == null, // started by `dart run button_walk test <out-dir>`
    timeout: Timeout.none,
  );
}

class _FlowGroove extends WalkApp {
  _FlowGroove(this.tester, this.system);

  final WidgetTester tester;
  final SystemAnswers system;
  late GoRouter _router;

  @override
  String get package => 'flowgroove';

  @override
  Future<void> start(WidgetController _) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    CollapsibleSection.remembered.clear(); // else a new start is not fresh
    _router = await pumpRoutedTestApp(
      tester,
      initialLocation: '/main/home',
      overrides: _overrides(),
      themeMode: ThemeMode.dark,
      productionRoutes: true,
    );
    await tester.pump(const Duration(seconds: 1));
  }

  /// The renders' band, with everything that one can have at once: songs with
  /// sections, recordings, drums. A later override of a provider wins.
  static List<Object> _overrides() {
    final user = MockUser();
    when(user.uid).thenReturn('test-user-id');
    when(user.email).thenReturn('riley@example.com');
    when(user.displayName).thenReturn('Test User');
    when(user.providerData).thenReturn(const []);
    final auth = MockFirebaseAuth();
    when(auth.currentUser).thenReturn(user);
    final band = _songs('band1');
    final all = <Object>[
      ...renderOverrides(key: 'metronome_launchpad'),
      ...kKeyOverrides['recorder']!(),
      ...kKeyOverrides['drum_grid_editor']!(),
      ...buildMetronomeTestOverrides(),
      firebaseAuthProvider.overrideWithValue(auth),
      currentUserProvider.overrideWith((ref) => AsyncValue.data(user)),
      songsProvider.overrideWith((ref) => Stream.value(_songs(null))),
      bandSongsProvider('band1').overrideWith((ref) => Stream.value(band)),
      labRepositoryProvider.overrideWith((ref) => _Lab()),
      rehearsalRepositoryProvider.overrideWith((ref) => _Rehearsals()),
      setlistRepositoryProvider.overrideWith((ref) => MockSetlistRepository()),
      songRepositoryProvider.overrideWith((ref) => _Songs()),
    ];
    // The renders freeze the metronome and the backing track; here they run,
    // without sound.
    final frozen = {metronomeProvider, backingTransportProvider};
    return {
      for (final o in all)
        if (!frozen.contains((o as dynamic).origin)) (o as dynamic).origin: o,
    }.values.toList();
  }

  static List<Song> _songs(String? band) => [
    for (final (i, title) in [
      'First Song',
      'Second Song',
      'Third Song',
    ].indexed)
      MockDataHelper.createMockSong(
        id: 'song${i + 1}',
        title: title,
        bandId: band,
      ).copyWith(
        sections: [
          Section(id: 'verse', name: 'Verse', duration: 16, chordChart: 'Am F'),
          Section(id: 'chorus', name: 'Chorus', duration: 8),
        ],
      ),
  ];

  @override
  Future<bool> home(WidgetController _) async {
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .popUntil((route) => route.isFirst);
    _router.go('/main/home');
    await tester.pump(const Duration(milliseconds: 300));
    return true;
  }

  /// The main tabs, so that the way to every page is short, and what a visitor
  /// without an account or a shared link opens.
  @override
  Map<String, Future<void> Function()> get doors => {
    for (final place in const [
      '/main/songs',
      '/main/bands',
      '/main/setlists',
      '/main/profile',
      '/login',
      '/register',
      '/forgot-password',
      '/join-welcome?code=ABC123',
      '/live?s=live1',
      '/event?t=setlist1.secret',
    ])
      place: () async => _router.go(place),
  };

  @override
  List<String> takeOutside() => system.take();
}

/// These take what is saved; the lists come from the overrides.
class _Lab extends Fake implements FirestoreLabRepository {
  @override
  Stream<List<SongLabEntry>> watchEntries(String songId, {String? bandId}) =>
      Stream.value(const []);

  @override
  Stream<List<SongTask>> watchTasks(String songId, {String? bandId}) =>
      Stream.value(const []);

  @override
  Stream<List<SongVersion>> watchVersions(String songId, {String? bandId}) =>
      Stream.value(const []);

  @override
  Future<List<SongTask>> listOpenTasks(String songId, {String? bandId}) async =>
      const [];

  @override
  Future<int> openTaskCount(String songId, {String? bandId}) async => 0;

  @override
  Future<bool> isStorageUrlReferenced(String url) async => true;

  @override
  Future<void> saveEntry(SongLabEntry entry, {String? bandId}) async {}

  @override
  Future<void> saveChanges(
    SongLabEntry before,
    SongLabEntry after, {
    String? bandId,
  }) async {}

  @override
  Future<void> saveTask(SongTask task, {String? bandId}) async {}

  @override
  Future<void> saveVersion(SongVersion version, {String? bandId}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Songs extends Fake implements SongRepository {
  @override
  Future<bool> updateSongFields(
    String songId, {
    Map<String, dynamic> fields = const {},
    List<String> addTags = const [],
    String? uid,
    String? bandId,
  }) async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Rehearsals extends Fake implements RehearsalRepository {
  @override
  Future<void> saveRehearsal(Rehearsal rehearsal) async {}

  @override
  Future<Set<String>> saveRehearsalEdit(
    Rehearsal edited, {
    required Rehearsal original,
  }) async => const {};

  @override
  Future<void> deleteRehearsal(String bandId, String rehearsalId) async {}

  @override
  Future<void> saveVote(
    String bandId,
    String rehearsalId,
    RehearsalVote vote,
  ) async {}
}
