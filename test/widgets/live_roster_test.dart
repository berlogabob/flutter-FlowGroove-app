import 'dart:async';

import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/repositories/live_session_repository.dart';
import 'package:flowgroove/screens/live/live_follow_screen.dart';
import 'package:flowgroove/services/server_clock.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/live/live_roster.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/metronome_test_runtime.dart';
import '../providers/auth_provider_test.mocks.dart';

const _now = 1000000;

class _FakeRepository extends Fake implements LiveSessionRepository {
  final parts = <String, String>{};
  final removed = <String>[];
  int writes = 0;

  /// Set to let a write wait for the server.
  Completer<void>? answer;

  @override
  Future<void> setPlayer(
    String id, {
    required String uid,
    required String name,
    required String role,
  }) async {
    parts[uid] = role;
    writes++;
    await answer?.future;
  }

  @override
  Future<void> removePlayer(String id, String uid) async {
    removed.add(uid);
  }
}

LiveSession _jam({bool playing = false, String status = 'live'}) => LiveSession(
  id: 's1',
  hostUid: 'organizer',
  hostName: 'Organizer',
  hostRole: 'Keys',
  status: status,
  song: const LiveSong(
    title: '',
    artist: '',
    bpm: 96,
    beatsPerBar: 4,
    sections: [],
    spans: [],
  ),
  transport: LiveTransport(
    playing: playing,
    bpm: 96,
    beatsPerBar: 4,
    anchorBar: 0,
    anchorServerMs: _now,
  ),
);

void main() {
  test('a session with no song is a jam', () {
    expect(_jam().isJam, isTrue);
    final players = sortedRoster(const [
      LivePlayer(uid: 'a', name: 'Zed', role: 'Drums'),
      LivePlayer(uid: 'b', name: 'Amy', role: 'Drums'),
      LivePlayer(uid: 'c', name: 'Bo', role: 'Vocals'),
      LivePlayer(uid: 'd', name: 'Cy', role: 'Kazoo'),
    ]);
    expect(players.map((p) => p.name), ['Bo', 'Amy', 'Zed', 'Cy']);
    const stale = LivePlayer(uid: 'a', name: 'A', role: 'Bass', updatedMs: 0);
    expect(stale.gone(LiveSession.staleAfter.inMilliseconds + 1), isTrue);
    expect(stale.gone(LiveSession.staleAfter.inMilliseconds), isFalse);
  });

  testWidgets(
    'drummer joins a jam, picks a part, sees who plays what, leaves',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final auth = MockFirebaseAuth();
      final user = MockUser();
      when(auth.currentUser).thenReturn(user);
      when(user.uid).thenReturn('drummer');
      final sessions = StreamController<LiveSession?>();
      final players = StreamController<List<LivePlayer>>();
      final repository = _FakeRepository();
      final runtime = MetronomeTestRuntime();
      final container = ProviderContainer(
        overrides: [
          ...runtime.overrides,
          firebaseAuthProvider.overrideWithValue(auth),
          liveSessionRepositoryProvider.overrideWithValue(repository),
          liveSessionProvider('s1').overrideWith((ref) => sessions.stream),
          livePlayersProvider('s1').overrideWith((ref) => players.stream),
          serverClockProvider.overrideWithValue(
            ServerClock(fetchServerMs: () async => _now, now: () => _now),
          ),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await runtime.dispose();
        await sessions.close();
        await players.close();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: MonoPulseTheme.theme,
            home: const LiveFollowScreen(sessionId: 's1'),
          ),
        ),
      );
      sessions.add(_jam());
      players.add(const []);
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Jam session'), findsOneWidget);
      expect(find.text('Jam · waiting for the host to start'), findsOneWidget);
      expect(find.text('Your part'), findsOneWidget);
      // The host's part comes from the session itself.
      expect(find.text('Organizer · host'), findsOneWidget);

      await tester.tap(find.text('Drums'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(repository.parts, {'drummer': 'Drums'});
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(jamRolePrefKey), 'Drums');

      players.add(const [
        LivePlayer(
          uid: 'drummer',
          name: 'Drummer',
          role: 'Drums',
          updatedMs: _now,
        ),
        LivePlayer(uid: 'gone', name: 'Ghost', role: 'Bass', updatedMs: 0),
      ]);
      sessions.add(_jam(playing: true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Drummer · you'), findsOneWidget);
      expect(find.text('Ghost'), findsNothing);
      expect(find.text('Jam · following host'), findsOneWidget);
      expect(find.text('96 BPM'), findsOneWidget);

      // The host ends: the roster goes, and leaving clears the part.
      sessions.add(_jam(status: 'ended'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Your part'), findsNothing);
      expect(repository.removed, ['drummer']);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a remembered part is picked again on the next jam', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({jamRolePrefKey: 'Bass'});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('newcomer');
    final repository = _FakeRepository();
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        liveSessionProvider('s1').overrideWith((ref) => Stream.value(_jam())),
        livePlayersProvider('s1')
            .overrideWith((ref) => Stream.value(const <LivePlayer>[])),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => _now, now: () => _now),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const Scaffold(body: LiveRoster(sessionId: 's1')),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(repository.parts, {'newcomer': 'Bass'});
    await tester.pumpWidget(const SizedBox());
    expect(repository.removed, ['newcomer']);
  });

  testWidgets('who leaves while the part is being sent stays away', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({jamRolePrefKey: 'Bass'});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('newcomer');
    final answer = Completer<void>();
    final repository = _FakeRepository()..answer = answer;
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        liveSessionProvider('s1').overrideWith((ref) => Stream.value(_jam())),
        livePlayersProvider('s1')
            .overrideWith((ref) => Stream.value(const <LivePlayer>[])),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const Scaffold(body: LiveRoster(sessionId: 's1')),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(repository.writes, 1);
    await tester.pumpWidget(const SizedBox());
    answer.complete();
    await tester.pump(LiveSession.heartbeatInterval * 2);
    expect(tester.takeException(), isNull);
    // A timer that still ran would fail the test here.
    expect(repository.writes, 1);
  });
}
