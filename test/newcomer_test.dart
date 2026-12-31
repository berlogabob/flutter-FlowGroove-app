// A model tries one job of test/newcomer/jobs.yaml on the running app and sees
// only the screen: dart run button_walk newcomer add <out-dir> --as hurried.
// A plain `flutter test` skips it. More: docs/testing/every-button.md.
import 'dart:async';
import 'dart:io';

import 'package:button_walk/button_walk.dart';
import 'package:button_walk/newcomer_phone.dart';
import 'package:clock/clock.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart'
    show demoAccountEmail;
import 'package:flowgroove/providers/song_autocomplete_provider.dart';
import 'package:flowgroove/screens/live/live_follow_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart' show when;

import 'design_render/fixtures.dart';
import 'design_render/fonts.dart';
import 'helpers/metronome_test_runtime.dart';
import 'helpers/mocks.dart';
import 'helpers/mocks.mocks.dart';
import 'helpers/routed_test_harness.dart';
import 'helpers/test_helpers.dart';
import 'repositories/mock_repositories.dart';

void main() {
  setUpAll(loadAppFonts);
  final folder = walkFolder();
  testWidgets(
    'newcomer',
    (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(412 * 3, 915 * 3);
      addTearDown(tester.view.reset);
      await setupRenderApiKeys();
      final system = SystemAnswers(tester.binding.defaultBinaryMessenger);
      final outcome = await withClock(
        Clock.fixed(DateTime(2026, 1, 15, 10)),
        () => newcomerIn(folder!, tester, _FlowGroove(folder)),
      );
      system.release();
      debugPrint('$outcome');
    },
    skip: folder == null,
    timeout: Timeout.none,
  );

  // Without a model: every job starts, and none is reached before it began.
  for (final job in const ['add', 'setlist', 'live', 'link', 'beat']) {
    testWidgets('the job $job starts and is not reached yet', (tester) async {
      tester.view
        ..devicePixelRatio = 3
        ..physicalSize = const Size(412 * 3, 915 * 3);
      addTearDown(tester.view.reset);
      await setupRenderApiKeys();
      final app = _FlowGroove(Directory.systemTemp);
      await app.start(tester, job);
      await tester.pump(const Duration(seconds: 1));
      expect(await app.reached(job, const []), isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }
}

/// The app on a made-up phone. What is saved stays, in memory only.
class _FlowGroove extends NewcomerApp {
  _FlowGroove(Directory box)
    : phone = NewcomerPhone(
        manifest: '',
        downloads: [],
        sent: PhoneFile(File('${box.path}/Songs.pdf'), 'application/pdf'),
        give: (_) async {},
        appName: 'FlowGroove',
        appIcon: Icons.music_note,
      )..place = PhonePlace.app;

  final NewcomerPhone phone;
  final songs = _Songs();
  final setlists = _Setlists();
  late final WidgetTester tester;

  @override
  Future<void> start(WidgetTester tester, String job) async {
    this.tester = tester;
    // The one who learned a first song has no other in the app yet.
    if (job != 'add') {
      for (final (id, title, bpm) in [
        ('song1', 'First Song', 87),
        ('song2', 'Second Song', 124),
        ('song3', 'Third Song', 106),
      ]) {
        await songs.saveSong(
          MockDataHelper.createMockSong(
            id: id,
            title: title,
            originalBPM: bpm,
            ourBPM: bpm,
          ),
        );
      }
    }
    final signedOut = job == 'link';
    await pumpRoutedTestApp(
      tester,
      initialLocation: signedOut ? '/login' : '/main/home',
      overrides: _overrides(live: job == 'live', signedOut: signedOut),
      themeMode: ThemeMode.dark,
      productionRoutes: true,
      around: (app) => NewcomerPhoneView(phone: phone, app: app),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  List<Object> _overrides({required bool live, required bool signedOut}) {
    final auth = _Auth(_user(), signedIn: !signedOut);
    final all = <Object>[
      ...renderOverrides(key: 'live_follow'),
      ...buildMetronomeTestOverrides(),
      firebaseAuthProvider.overrideWithValue(auth),
      authStateProvider.overrideWith((ref) => auth.authStateChanges()),
      currentUserProvider.overrideWith((ref) => ref.watch(authStateProvider)),
      pendingLiveSessionStoreProvider.overrideWithValue(
        FakePendingLiveSessionStore(signedOut ? 's1' : null),
      ),
      pendingJoinCodeStoreProvider.overrideWithValue(
        FakePendingJoinCodeStore(),
      ),
      pendingEventTokenStoreProvider.overrideWithValue(
        FakePendingEventTokenStore(),
      ),
      analyticsClientProvider.overrideWithValue(FakeAnalyticsClient()),
      myLiveSessionsProvider.overrideWith(
        (ref) async => [
          if (live)
            const BandLiveSession(
              sessionId: 's1',
              bandId: 'band1',
              bandName: 'Test Band',
              setlistId: 'setlist1',
              setlistName: 'Jam night',
              hostName: 'Organizer',
              isHost: false,
            ),
        ],
      ),
      songRepositoryProvider.overrideWithValue(songs),
      songsProvider.overrideWith((ref) => songs.watchSongs('test-user-id')),
      setlistRepositoryProvider.overrideWithValue(setlists),
      setlistsProvider.overrideWith(
        (ref) => setlists.watchSetlists('test-user-id'),
      ),
      firestoreProvider.overrideWithValue(_Service(setlists)),
      autocompleteSearchProvider.overrideWith(_NothingFound.new),
    ];
    // The renders freeze the metronome; here it runs, without sound.
    return {
      for (final o in all)
        if ((o as dynamic).origin != metronomeProvider)
          (o as dynamic).origin: o,
    }.values.toList();
  }

  static User _user() {
    final user = MockUser();
    when(user.uid).thenReturn('test-user-id');
    when(user.email).thenReturn('robin@example.com');
    when(user.displayName).thenReturn('Robin');
    when(user.providerData).thenReturn(const []);
    return user;
  }

  @override
  Future<void> back() async {
    if (phone.back()) return;
    if (!await tester.binding.handlePopRoute()) await home();
  }

  @override
  Future<void> home() async => phone.go(PhonePlace.home);

  // Read from the app's data: what the player says does not count.
  @override
  Future<bool> reached(String job, Iterable<String> seen) async {
    switch (job) {
      case 'add':
        return songs.songs.any(
          (song) => song.title.toLowerCase().contains('harbour lights'),
        );
      case 'setlist':
        return (await setlists.watchSetlists('').first).any(
          (list) => list.songIds.join(' ') == 'song3 song1',
        );
      case 'beat':
        final metronome = ProviderScope.containerOf(
          tester.element(find.byType(Navigator, skipOffstage: false).last),
        ).read(metronomeProvider);
        return metronome.isPlaying && metronome.bpm == 87;
      default:
        return find.byType(LiveFollowScreen).evaluate().isNotEmpty;
    }
  }
}

/// Someone who may have no account yet: signing up signs them in.
class _Auth extends Fake implements FirebaseAuth {
  _Auth(this._user, {required this.signedIn});

  final User _user;
  bool signedIn;
  final _changes = StreamController<User?>.broadcast();

  @override
  User? get currentUser => signedIn ? _user : null;

  @override
  Stream<User?> authStateChanges() async* {
    yield currentUser;
    yield* _changes.stream;
  }

  @override
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    signedIn = true;
    _changes.add(_user);
    return createMockUserCredential();
  }

  @override
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    if (email != demoAccountEmail) {
      throw FirebaseAuthException(code: 'invalid-credential');
    }
    signedIn = true;
    _changes.add(_user);
    return createMockUserCredential();
  }
}

/// Sends the list again after every change, as Firestore does.
mixin _Watched<T> {
  final _changes = StreamController<void>.broadcast();

  Stream<List<T>> live(List<T> Function() now) async* {
    yield now();
    yield* _changes.stream.map((_) => now());
  }

  Future<R> saved<R>(Future<R> write) async {
    final result = await write;
    _changes.add(null);
    return result;
  }
}

class _Songs extends MockSongRepository with _Watched<Song> {
  @override
  Stream<List<Song>> watchSongs(String uid) => live(() => songs);

  @override
  Future<void> saveSong(Song song, {String? uid}) =>
      saved(super.saveSong(song));

  @override
  Future<void> updateSong(Song song, {String? uid}) =>
      saved(super.updateSong(song));

  @override
  Future<void> deleteSong(String songId, {String? uid}) =>
      saved(super.deleteSong(songId));
}

class _Setlists extends MockSetlistRepository with _Watched<Setlist> {
  final _all = <String, Setlist>{};

  @override
  Stream<List<Setlist>> watchSetlists(String uid) =>
      live(() => _all.values.toList());

  @override
  Future<void> saveSetlist(Setlist setlist, {String? uid}) =>
      saved(Future.sync(() => _all[setlist.id] = setlist));

  @override
  Future<void> deleteSetlist(String setlistId, {String? uid}) =>
      saved(Future.sync(() => _all.remove(setlistId)));
}

/// New setlists go through the older service.
class _Service extends MockFirestoreService {
  _Service(this._setlists);

  final _Setlists _setlists;

  @override
  Future<void> saveSetlist(Setlist? setlist, {String? uid}) =>
      _setlists.saveSetlist(setlist!);

  @override
  Future<void> deleteSetlist(String? setlistId, {String? uid}) =>
      _setlists.deleteSetlist(setlistId!);
}

/// The song of the job is made up: no catalog knows it.
class _NothingFound extends AutocompleteSearchNotifier {
  @override
  AutocompleteSearchState build() => const AutocompleteSearchState.initial();

  @override
  void init({String? userId, String? bandId}) {}

  @override
  void updateQuery(String query, {int debounceMs = 300}) =>
      state = AutocompleteSearchState(query: query, searched: query.length > 1);
}
