import 'dart:async';

import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/tempo_ramp.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/repositories.dart';
import 'package:flowgroove/screens/metronome_screen.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/annotations.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/metronome_test_runtime.dart';
import '../helpers/mocks.mocks.dart';
@GenerateMocks([SongRepository])
import 'metronome_tempo_autosave_test.mocks.dart';

/// Fixed-identity AppUser so `canEditBandProvider` can resolve without a
/// live auth stream — mirrors `_HomeTestAppUserNotifier` in
/// home_quick_actions_test.dart.
class _TestAppUserNotifier extends AppUserNotifier {
  _TestAppUserNotifier(this.user);

  final AppUser? user;

  @override
  AsyncValue<AppUser?> build() => AsyncValue.data(user);
}

void main() {
  group('Metronome tempo auto-save', () {
    const uid = 'user-1';

    late MetronomeTestRuntime runtime;
    late MockFirebaseAuth mockAuth;
    late MockUser mockFirebaseUser;
    late MockSongRepository mockSongRepository;
    late ProviderContainer container;

    Song buildSong({int? ourBPM = 120, int? originalBPM}) => Song(
      id: 'song-1',
      title: 'Loaded Song',
      artist: 'Artist',
      ourBPM: ourBPM,
      originalBPM: originalBPM,
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
    );

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      runtime = MetronomeTestRuntime();
      mockAuth = MockFirebaseAuth();
      mockFirebaseUser = MockUser();
      when(mockAuth.currentUser).thenReturn(mockFirebaseUser);
      when(mockFirebaseUser.uid).thenReturn(uid);

      mockSongRepository = MockSongRepository();
      when(mockSongRepository.updateSong(any, uid: anyNamed('uid')))
          .thenAnswer((_) async {});
      when(mockSongRepository.updateBandSong(any, any))
          .thenAnswer((_) async {});
    });

    tearDown(() async {
      container.dispose();
      await runtime.dispose();
    });

    /// Builds the screen with the given [extraOverrides] (auth + permission
    /// wiring varies per scenario) and loads [song] into the metronome
    /// before the first pump, matching the pattern used by the existing
    /// "edit song menu" widget test.
    Future<void> pumpLoadedScreen(
      WidgetTester tester, {
      required Song song,
      required List<Override> extraOverrides,
      String? sourceBandId,
    }) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      container = ProviderContainer(
        overrides: [
          ...runtime.overrides,
          firebaseAuthProvider.overrideWithValue(mockAuth),
          songRepositoryProvider.overrideWithValue(mockSongRepository),
          ...extraOverrides,
        ],
      );

      container
          .read(metronomeProvider.notifier)
          .loadSongTempo(song, sourceBandId: sourceBandId);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(size: Size(400, 800)),
              child: MetronomeScreen(),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('demo personal tempo changes do not write', (tester) async {
      await pumpLoadedScreen(
        tester,
        song: buildSong(),
        extraOverrides: [isDemoUserProvider.overrideWith((ref) => true)],
      );
      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pump(const Duration(seconds: 3));
      verifyNever(mockSongRepository.updateSong(any, uid: anyNamed('uid')));
    });

    testWidgets('personal song: debounced tempo change saves via updateSong', (
      tester,
    ) async {
      final song = buildSong();

      await pumpLoadedScreen(tester, song: song, extraOverrides: const []);

      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pump(const Duration(seconds: 3));

      final captured = verify(
        mockSongRepository.updateSong(captureAny, uid: uid),
      ).captured;
      expect(captured, hasLength(1));
      expect((captured.single as Song).ourBPM, 140);

      verifyNever(mockSongRepository.updateBandSong(any, any));
    });

    testWidgets('a second tempo change saves with the commit of the first', (
      tester,
    ) async {
      final song = buildSong();
      when(mockSongRepository.getSongs(uid))
          .thenAnswer((_) async => [song.copyWith(latestCommitId: 'commit-2')]);
      await pumpLoadedScreen(tester, song: song, extraOverrides: const []);

      final metronome = container.read(metronomeProvider.notifier);
      metronome.setBpm(140);
      await tester.pump(const Duration(seconds: 3));
      metronome.setBpm(150);
      await tester.pump(const Duration(seconds: 3));

      final saved = verify(mockSongRepository.updateSong(captureAny, uid: uid))
          .captured
          .cast<Song>();
      expect(saved, hasLength(2));
      expect(saved.last.ourBPM, 150);
      expect(saved.last.latestCommitId, 'commit-2');
    });

    testWidgets('without an answer a tempo is stored after 3 seconds, on top '
        'of the song on this phone', (tester) async {
      final song = buildSong();
      when(mockSongRepository.getSongs(uid))
          .thenAnswer((_) => Completer<List<Song>>().future);
      await pumpLoadedScreen(
        tester,
        song: song,
        extraOverrides: [
          songsProvider.overrideWith(
            (ref) => Stream.value([song.copyWith(notes: 'newer notes')]),
          ),
        ],
      );
      await tester.pump();

      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));

      final saved = verify(mockSongRepository.updateSong(captureAny, uid: uid))
          .captured
          .cast<Song>();
      expect(saved.single.ourBPM, 140);
      expect(saved.single.notes, 'newer notes');
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a tempo save keeps edits saved since the song was loaded', (
      tester,
    ) async {
      final song = buildSong();
      // A bandmate (or another device) changed the notes after this screen
      // loaded the song. The tempo save must not put the old notes back.
      when(mockSongRepository.getSongs(uid)).thenAnswer(
        (_) async => [song.copyWith(notes: 'newer notes', ourBPM: 100)],
      );
      await pumpLoadedScreen(tester, song: song, extraOverrides: const []);

      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pump(const Duration(seconds: 3));

      final saved = verify(mockSongRepository.updateSong(captureAny, uid: uid))
          .captured
          .cast<Song>();
      expect(saved.first.notes, 'newer notes');
      expect(saved.first.ourBPM, 140);
    });

    testWidgets(
      'band song with edit rights: debounced tempo change saves via updateBandSong',
      (tester) async {
        final song = buildSong();
        final band = Band(
          id: 'b1',
          name: 'Test Band',
          createdBy: uid,
          createdAt: DateTime(2024),
          editorUids: [uid],
        );
        final appUser = AppUser(uid: uid, createdAt: DateTime(2024));

        await pumpLoadedScreen(
          tester,
          song: song,
          sourceBandId: 'b1',
          extraOverrides: [
            appUserProvider.overrideWith(() => _TestAppUserNotifier(appUser)),
            bandsProvider.overrideWith((ref) => Stream.value([band])),
          ],
        );

        container.read(metronomeProvider.notifier).setBpm(140);
        await tester.pump(const Duration(seconds: 3));

        final captured = verify(
          mockSongRepository.updateBandSong(captureAny, 'b1'),
        ).captured;
        expect(captured, hasLength(1));
        expect((captured.single as Song).ourBPM, 140);

        verifyNever(mockSongRepository.updateSong(any, uid: anyNamed('uid')));
      },
    );

    testWidgets('band song without edit rights: tempo change never saves', (
      tester,
    ) async {
      final song = buildSong();
      // Band exists, but the signed-in user is neither admin nor editor.
      final band = Band(
        id: 'b1',
        name: 'Test Band',
        createdBy: 'someone-else',
        createdAt: DateTime(2024),
      );
      final appUser = AppUser(uid: uid, createdAt: DateTime(2024));

      await pumpLoadedScreen(
        tester,
        song: song,
        sourceBandId: 'b1',
        extraOverrides: [
          appUserProvider.overrideWith(() => _TestAppUserNotifier(appUser)),
          bandsProvider.overrideWith((ref) => Stream.value([band])),
        ],
      );

      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pump(const Duration(seconds: 3));

      verifyNever(mockSongRepository.updateBandSong(any, any));
      verifyNever(mockSongRepository.updateSong(any, uid: anyNamed('uid')));
    });

    testWidgets('coalesces rapid tempo changes into a single write', (
      tester,
    ) async {
      final song = buildSong();

      await pumpLoadedScreen(tester, song: song, extraOverrides: const []);

      container.read(metronomeProvider.notifier).setBpm(130);
      await tester.pump(const Duration(milliseconds: 500));
      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pump(const Duration(seconds: 3));

      final captured = verify(
        mockSongRepository.updateSong(captureAny, uid: uid),
      ).captured;
      expect(captured, hasLength(1));
      expect((captured.single as Song).ourBPM, 140);
    });

    testWidgets(
      "no write when BPM settles back on the song's existing ourBPM",
      (tester) async {
        final song = buildSong();

        await pumpLoadedScreen(tester, song: song, extraOverrides: const []);

        // Change away, then back — the listener fires both times (the
        // selected bpm value changes twice), but the debounced save that
        // ultimately fires must see the tempo back where the song already
        // has it and skip the write.
        container.read(metronomeProvider.notifier).setBpm(135);
        await tester.pump(const Duration(milliseconds: 200));
        container.read(metronomeProvider.notifier).setBpm(120);
        await tester.pump(const Duration(seconds: 3));

        verifyNever(mockSongRepository.updateSong(any, uid: anyNamed('uid')));
        verifyNever(mockSongRepository.updateBandSong(any, any));
      },
    );

    testWidgets('a running ramp, or one just stopped, saves nothing', (
      tester,
    ) async {
      await pumpLoadedScreen(
        tester,
        song: buildSong(),
        extraOverrides: const [],
      );
      final metronome = container.read(metronomeProvider.notifier);

      metronome.startTempoRamp(
        const TempoRamp(
          id: 'ramp',
          name: 'Ramp',
          startBpm: 60,
          targetBpm: 120,
          stepBpm: 5,
          cadence: TempoRampCadence.bars,
          every: 1,
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      metronome.stopTempoRamp();
      await tester.pump(const Duration(seconds: 3));

      verifyNever(mockSongRepository.updateSong(any, uid: anyNamed('uid')));
    });

    testWidgets('leaving at once still saves the new tempo', (tester) async {
      await pumpLoadedScreen(
        tester,
        song: buildSong(),
        extraOverrides: const [],
      );

      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SizedBox()),
        ),
      );
      await tester.pump(const Duration(seconds: 3));

      final saved = verify(mockSongRepository.updateSong(captureAny, uid: uid))
          .captured
          .cast<Song>();
      expect(saved.single.ourBPM, 140);
    });

    testWidgets('loading another song at once still saves the first one', (
      tester,
    ) async {
      await pumpLoadedScreen(
        tester,
        song: buildSong(),
        extraOverrides: const [],
      );
      final metronome = container.read(metronomeProvider.notifier);

      metronome.setBpm(140);
      await tester.pump(const Duration(milliseconds: 500));
      metronome.loadSongTempo(
        buildSong(ourBPM: 90).copyWith(id: 'song-2', title: 'Next Song'),
      );
      await tester.pump(const Duration(seconds: 3));

      final saved = verify(mockSongRepository.updateSong(captureAny, uid: uid))
          .captured
          .cast<Song>();
      expect(saved.single.id, 'song-1');
      expect(saved.single.ourBPM, 140);
      expect(container.read(metronomeProvider).activeSong!.id, 'song-2');
    });

    testWidgets('a refused tempo is kept and reported', (tester) async {
      when(mockSongRepository.updateSong(any, uid: anyNamed('uid')))
          .thenAnswer((_) async => throw Exception('refused'));
      await pumpLoadedScreen(
        tester,
        song: buildSong(),
        extraOverrides: [
          currentUserProvider.overrideWithValue(
            AsyncValue.data(mockFirebaseUser),
          ),
          isDemoUserProvider.overrideWith((ref) => false),
        ],
      );
      final saves = container.listen(savesProvider, (_, _) {});

      container.read(metronomeProvider.notifier).setBpm(140);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SizedBox()),
        ),
      );
      await tester.pump(const Duration(seconds: 3));

      verify(mockSongRepository.updateSong(any, uid: uid)).called(1);
      expect(saves.read().refused.single.text, '140 BPM');
    });

    testWidgets('Save New Song is offered with no song loaded', (tester) async {
      container = ProviderContainer(
        // Firebase is not there in a test; do not keep retrying.
        retry: (_, _) => null,
        overrides: [
          ...runtime.overrides,
          appUserProvider.overrideWith(
            () => _TestAppUserNotifier(
              AppUser(uid: uid, createdAt: DateTime(2024)),
            ),
          ),
        ],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: MetronomeScreen()),
        ),
      );
      await tester.pump();

      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();

      final row = find.ancestor(
        of: find.text('Save New Song'),
        matching: find.byType(ListTile),
      );
      expect(tester.widget<ListTile>(row).onTap, isNotNull);
    });
  });
}
