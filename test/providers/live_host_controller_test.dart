import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart'
    show SharedBeat;
import 'package:flowgroove/repositories/live_session_repository.dart';
import 'package:flowgroove/services/cache_service.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flowgroove/services/server_clock.dart';
import 'package:flowgroove/utils/live_clock.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_provider_test.mocks.dart';

class _Cache extends Fake implements CacheService {
  @override
  Future<void> clearAllUserCache(String uid) async {}
}

class FakeLiveSessionRepository extends Fake implements LiveSessionRepository {
  final updates = <LiveTransport>[];
  final ended = <String>[];
  final heartbeats = <String>[];
  final songs = <({LiveSong song, int? index, LiveTransport transport})>[];
  final hostRoles = <String>[];
  final createdBandIds = <String?>[];
  final setBands = <String>[];

  /// Set to keep every write without an answer, as with no network.
  Completer<void>? noAnswer;
  Object? endError;
  LiveTransport? created;

  @override
  Future<void> setBand(String id, String bandId) async {
    setBands.add(bandId);
  }

  @override
  Future<void> setHostRole(String id, String role) async {
    hostRoles.add(role);
  }

  @override
  Future<String> create({
    required String hostUid,
    required LiveSong song,
    required LiveTransport transport,
    LiveSetlist? setlist,
    String hostName = '',
    String? bandId,
  }) async {
    createdBandIds.add(bandId);
    created = transport;
    return 'session';
  }

  @override
  Future<void> updateTransport(String id, LiveTransport transport) async {
    updates.add(transport);
    await noAnswer?.future;
  }

  @override
  Future<void> changeSong(
    String id, {
    required LiveSong song,
    required int? index,
    required LiveTransport transport,
  }) async {
    songs.add((song: song, index: index, transport: transport));
  }

  @override
  Future<void> heartbeat(String id) async {
    heartbeats.add(id);
    await noAnswer?.future;
  }

  @override
  Future<void> end(String id) async {
    ended.add(id);
    if (endError case final error?) throw error;
    await noAnswer?.future;
  }
}

class FakeBackingTransport extends BackingTransportNotifier {
  @override
  BackingTransportState build() => const BackingTransportState();

  void setBar(int bar) => state = state.copyWith(songBar: bar);
  void spans(List<SectionSpan> spans) => state = state.copyWith(spans: spans);
  void queue(String id, {int? atBar}) =>
      state = state.copyWith(queuedId: id, queuedAtBar: atBar);
  void pad(String id, int bar) => state = state.copyWith(
    playingId: id,
    queuedId: null,
    queuedAtBar: null,
    songBar: bar,
  );
}

class FakeMetronome extends MetronomeNotifier {
  @override
  MetronomeState build() => MetronomeState.initial();

  void songs(List<Song> songs) =>
      state = state.copyWith(loadedSetlistSongs: songs);
  void index(int index) =>
      state = state.copyWith(currentSetlistIndex: index, bpm: 130);
  void beat(int beat) => state = state.copyWith(currentBeat: beat);
  void tempo(int bpm) => state = state.copyWith(bpm: bpm);
  void exactTempo(double bpm) =>
      state = state.copyWith(bpm: bpm.round(), exactBpm: bpm);
  void play() => state = state.copyWith(isPlaying: true, currentBeat: -1);

  final shared = <SharedBeat?>[];
  @override
  void shareBeat(SharedBeat? beat) => shared.add(beat);

  /// The click is heard: part [index] of bar [bar].
  void tick(int index, {int bar = 0}) =>
      state = state.copyWith(currentBeat: index, completedBars: bar);
}

void main() {
  // The shared clock measures again when the app comes back.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('event live state follows the hosted session lifecycle', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final calls = <({String name, Map<String, dynamic> args})>[];
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(FakeMetronome.new),
        liveSessionRepositoryProvider.overrideWithValue(
          FakeLiveSessionRepository(),
        ),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 1000, now: () => 1000),
        ),
        eventShareServiceProvider.overrideWithValue(
          EventShareService(
            invoker: (name, args) async {
              calls.add((name: name, args: args));
              return {};
            },
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(
      const LiveSong(
        title: 'Song',
        artist: 'Artist',
        bpm: 120,
        beatsPerBar: 4,
        sections: [],
        spans: [],
      ),
      event: (bandId: 'band', ownerUid: null, setlistId: 'gig'),
    );
    await Future<void>.delayed(Duration.zero);
    expect(calls, hasLength(1));
    expect(calls.single.name, 'setEventLive');
    expect(calls.single.args, {
      'bandId': 'band',
      'setlistId': 'gig',
      'sessionId': 'session',
    });
    await controller.end();
    expect(calls, hasLength(2));
    expect(calls.last.args, {
      'bandId': 'band',
      'setlistId': 'gig',
      'sessionId': null,
      'endedSessionId': 'session',
    });
  });

  test('sign-out ends the live session while still signed in', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final endedAtSignOut = <String>[];
    when(auth.signOut()).thenAnswer((_) async {
      endedAtSignOut.addAll(repository.ended);
    });
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        authStateProvider.overrideWith((ref) => Stream.value(null)),
        cacheServiceProvider.overrideWithValue(_Cache()),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(FakeMetronome.new),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 1000, now: () => 1000),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container
        .read(liveHostControllerProvider.notifier)
        .start(liveJamSong(container.read(metronomeProvider)));

    await container.read(appUserProvider.notifier).signOut();

    expect(endedAtSignOut, ['session']);
    expect(container.read(liveHostControllerProvider), isNull);
  });

  testWidgets('what the host publishes follows the shared clock', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final metronome = FakeMetronome();
    var serverMs = 1500;
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(() => metronome),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => serverMs, now: () => 1000),
        ),
      ],
    );
    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(liveJamSong(container.read(metronomeProvider)));
    metronome.tempo(121);
    await tester.pump();
    expect(repository.updates.last.anchorServerMs, 1500);

    serverMs = 1540;
    await tester.pump(ServerClock.resyncEvery);
    await tester.pump();
    metronome.tempo(122);
    await tester.pump();
    expect(repository.updates.last.anchorServerMs, 1540);
    container.dispose();
  });

  test('a personal event without ownerUid is linked to the host', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final calls = <({String name, Map<String, dynamic> args})>[];
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(FakeMetronome.new),
        liveSessionRepositoryProvider.overrideWithValue(
          FakeLiveSessionRepository(),
        ),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 1000, now: () => 1000),
        ),
        eventShareServiceProvider.overrideWithValue(
          EventShareService(
            invoker: (name, args) async {
              calls.add((name: name, args: args));
              return {};
            },
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(
      const LiveSong(
        title: 'Song',
        artist: 'Artist',
        bpm: 120,
        beatsPerBar: 4,
        sections: [],
        spans: [],
      ),
      event: (bandId: null, ownerUid: null, setlistId: 'gig'),
    );
    await Future<void>.delayed(Duration.zero);
    expect(calls, hasLength(1));
    expect(calls.single.name, 'setEventLive');
    expect(calls.single.args, {
      'ownerUid': 'host',
      'setlistId': 'gig',
      'sessionId': 'session',
    });
    await controller.end();
    expect(calls, hasLength(2));
    expect(calls.last.args, {
      'ownerUid': 'host',
      'setlistId': 'gig',
      'sessionId': null,
      'endedSessionId': 'session',
    });
  });

  test('a failed setEventLive does not fail starting a session', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(FakeMetronome.new),
        liveSessionRepositoryProvider.overrideWithValue(
          FakeLiveSessionRepository(),
        ),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 1000, now: () => 1000),
        ),
        eventShareServiceProvider.overrideWithValue(
          EventShareService(
            invoker: (name, args) async => throw StateError('offline'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final id = await container
        .read(liveHostControllerProvider.notifier)
        .start(
          const LiveSong(
            title: 'Song',
            artist: 'Artist',
            bpm: 120,
            beatsPerBar: 4,
            sections: [],
            spans: [],
          ),
          event: (bandId: null, ownerUid: 'owner', setlistId: 'gig'),
        );
    expect(id, 'session');
  });

  test('song changes write once and late spans republish once', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final backing = FakeBackingTransport();
    final metronome = FakeMetronome();
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 1000, now: () => 1000),
        ),
        backingTransportProvider.overrideWith(() => backing),
        metronomeProvider.overrideWith(() => metronome),
      ],
    );
    addTearDown(container.dispose);
    final now = DateTime(2020);
    final songs = [
      Song(
        id: '1',
        title: 'First',
        artist: 'A',
        createdAt: now,
        updatedAt: now,
      ),
      Song(
        id: '2',
        title: 'Second',
        artist: 'B',
        sections: [Section(id: 'verse', name: 'Verse')],
        createdAt: now,
        updatedAt: now,
      ),
    ];
    container.read(metronomeProvider);
    metronome.songs(songs);
    await container
        .read(liveHostControllerProvider.notifier)
        .start(
          liveSongFrom(songs.first, container.read(metronomeProvider), []),
          setlist: const LiveSetlist(title: 'Set', items: [], index: 0),
        );
    backing.setBar(4);
    metronome.index(1);
    await Future<void>.delayed(Duration.zero);
    expect(repository.songs, hasLength(1));
    expect(repository.updates, isEmpty);
    expect(repository.songs.single.index, 1);
    expect(repository.songs.single.song.title, 'Second');
    expect(repository.songs.single.transport.playing, isFalse);
    expect(repository.songs.single.transport.anchorBar, 4);
    metronome.beat(1);
    backing.setBar(5);
    await Future<void>.delayed(Duration.zero);
    expect(repository.songs, hasLength(1));
    const spans = [SectionSpan(sectionId: 'verse', startBar: 0, bars: 4)];
    backing.spans(spans);
    await Future<void>.delayed(Duration.zero);
    expect(repository.songs, hasLength(2));
    expect(repository.songs.last.song.spans, spans);
    backing.spans([]);
    await Future<void>.delayed(Duration.zero);
    expect(repository.songs, hasLength(2));
  });

  test('publishes transport changes but not bar changes', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final backing = FakeBackingTransport();
    final metronome = FakeMetronome();
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 1000, now: () => 1000),
        ),
        backingTransportProvider.overrideWith(() => backing),
        metronomeProvider.overrideWith(() => metronome),
      ],
    );
    addTearDown(container.dispose);

    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(
      const LiveSong(
        title: 'Song',
        artist: 'Artist',
        bpm: 120,
        beatsPerBar: 4,
        sections: [],
        spans: [],
      ),
    );

    for (var bar = 1; bar <= 4; bar++) {
      backing.setBar(bar);
    }
    await Future<void>.delayed(Duration.zero);
    expect(repository.updates, isEmpty);

    backing.queue('chorus');
    await Future<void>.delayed(Duration.zero);
    expect(repository.updates, hasLength(1));
    expect(repository.updates.single.queuedId, 'chorus');
    expect(repository.updates.single.anchorBar, 4);

    metronome.tempo(130);
    await Future<void>.delayed(Duration.zero);
    expect(repository.updates, hasLength(2));
    expect(repository.updates.last.bpm, 130);

    await controller.end();
    expect(repository.ended, ['session']);
  });

  test(
    're-anchors when playback starts, on its first bar and on a loop wrap',
    () async {
      SharedPreferences.setMockInitialValues({});
      final auth = MockFirebaseAuth();
      final user = MockUser();
      when(auth.currentUser).thenReturn(user);
      when(user.uid).thenReturn('host');
      final repository = FakeLiveSessionRepository();
      final backing = FakeBackingTransport();
      final metronome = FakeMetronome();
      var now = 1000;
      final container = ProviderContainer(
        overrides: [
          firebaseAuthProvider.overrideWithValue(auth),
          liveSessionRepositoryProvider.overrideWithValue(repository),
          serverClockProvider.overrideWithValue(
            ServerClock(fetchServerMs: () async => now, now: () => now),
          ),
          backingTransportProvider.overrideWith(() => backing),
          metronomeProvider.overrideWith(() => metronome),
        ],
      );
      addTearDown(container.dispose);
      await container
          .read(liveHostControllerProvider.notifier)
          .start(
            const LiveSong(
              title: 'Song',
              artist: 'Artist',
              bpm: 120,
              beatsPerBar: 4,
              sections: [],
              spans: [],
            ),
          );

      // Play long after going live: the anchor is the play moment, not go-live.
      now = 40000;
      metronome.play();
      await Future<void>.delayed(Duration.zero);
      expect(repository.updates.last.playing, isTrue);
      expect(repository.updates.last.anchorServerMs, 40000);
      expect(repository.updates.last.anchorBar, 0);

      // The first real bar tick corrects the anchor once.
      now = 42000;
      backing.setBar(1);
      await Future<void>.delayed(Duration.zero);
      expect(repository.updates.last.anchorServerMs, 42000);
      expect(repository.updates.last.anchorBar, 1);
      final count = repository.updates.length;

      // Ordinary bars are not written.
      now = 44000;
      backing.setBar(2);
      now = 46000;
      backing.setBar(3);
      await Future<void>.delayed(Duration.zero);
      expect(repository.updates, hasLength(count));

      // A loop wrap jumps back, so followers get a fresh anchor.
      now = 48000;
      backing.setBar(0);
      await Future<void>.delayed(Duration.zero);
      expect(repository.updates, hasLength(count + 1));
      expect(repository.updates.last.anchorBar, 0);
      expect(repository.updates.last.anchorServerMs, 48000);
    },
  );
  testWidgets('a host sends a heartbeat every minute until it ends', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 1000, now: () => 1000),
        ),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(FakeMetronome.new),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(
      const LiveSong(
        title: 'Song',
        artist: 'Artist',
        bpm: 120,
        beatsPerBar: 4,
        sections: [],
        spans: [],
      ),
    );

    await tester.pump(LiveSession.heartbeatInterval);
    await tester.pump(LiveSession.heartbeatInterval);
    expect(repository.heartbeats, ['session', 'session']);

    await controller.end();
    expect(repository.ended, ['session']);
    await tester.pump(LiveSession.heartbeatInterval * 3);
    expect(repository.heartbeats, hasLength(2));
  });

  test('a jam starts without a song and keeps the host part', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(FakeMetronome.new),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 0, now: () => 0),
        ),
      ],
    );
    addTearDown(container.dispose);
    final metronome = container.read(metronomeProvider);
    final song = liveJamSong(metronome);
    expect(song.title, isEmpty);
    expect(song.bpm, metronome.bpm.toDouble());
    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(song);
    await controller.setRole('Keys');
    expect(repository.hostRoles, ['Keys']);
    await controller.end();
    expect(repository.ended, ['session']);
  });

  test('a one-song session carries its band for "Live now"', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(FakeMetronome.new),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 0, now: () => 0),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(
      const LiveSong(
        title: 'Song',
        artist: '',
        bpm: 120,
        beatsPerBar: 4,
        sections: [],
        spans: [],
      ),
      bandId: 'band',
    );
    expect(repository.createdBandIds, ['band']);
    await controller.end();
  });

  test('a jam that loads a band song is tagged with the band once', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('host');
    final repository = FakeLiveSessionRepository();
    final metronome = FakeMetronome();
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        backingTransportProvider.overrideWith(FakeBackingTransport.new),
        metronomeProvider.overrideWith(() => metronome),
        liveSessionRepositoryProvider.overrideWithValue(repository),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => 0, now: () => 0),
        ),
      ],
    );
    addTearDown(container.dispose);
    final controller = container.read(liveHostControllerProvider.notifier);
    await controller.start(liveJamSong(container.read(metronomeProvider)));
    expect(repository.createdBandIds, [null]);
    final now = DateTime(2020);
    for (final id in ['1', '2']) {
      container
          .read(metronomeProvider.notifier)
          .loadSongTempo(
            Song(
              id: id,
              title: 'Song $id',
              artist: '',
              bandId: 'band',
              createdAt: now,
              updatedAt: now,
            ),
            sourceBandId: 'band',
          );
      await Future<void>.delayed(Duration.zero);
    }
    expect(repository.setBands, ['band']);
    expect(repository.songs, hasLength(2));
    await controller.end();
  });

  group('a host', () {
    late FakeLiveSessionRepository repository;
    late FakeMetronome metronome;
    late FakeBackingTransport backing;
    late StreamController<User?> signIns;
    late MockFirebaseAuth auth;
    late ProviderContainer container;
    late LiveHostController controller;
    var now = 0;

    Future<void> goLive(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({});
      now = 40000;
      repository = FakeLiveSessionRepository();
      metronome = FakeMetronome();
      backing = FakeBackingTransport();
      signIns = StreamController<User?>.broadcast();
      auth = MockFirebaseAuth();
      final user = MockUser();
      when(user.uid).thenReturn('host');
      when(auth.currentUser).thenReturn(user);
      when(auth.authStateChanges()).thenAnswer((_) => signIns.stream);
      container = ProviderContainer(
        overrides: [
          firebaseAuthProvider.overrideWithValue(auth),
          liveSessionRepositoryProvider.overrideWithValue(repository),
          serverClockProvider.overrideWithValue(
            ServerClock(fetchServerMs: () async => now, now: () => now),
          ),
          backingTransportProvider.overrideWith(() => backing),
          metronomeProvider.overrideWith(() => metronome),
        ],
      );
      controller = container.read(liveHostControllerProvider.notifier);
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          home: const Scaffold(),
        ),
      );
      await controller.start(liveJamSong(container.read(metronomeProvider)));
      await tester.pump();
    }

    Future<void> leave(WidgetTester tester) async {
      container.dispose();
      await signIns.close();
      await tester.pump(const Duration(minutes: 1));
    }

    testWidgets('without network sends only the newest position later', (
      tester,
    ) async {
      await goLive(tester);
      final offline = repository.noAnswer = Completer<void>();
      for (final bpm in [100, 110, 90, 140]) {
        metronome.tempo(bpm);
        await tester.pump();
      }
      expect(repository.updates, hasLength(1));
      await tester.pump(LiveSession.heartbeatInterval * 5);
      expect(repository.heartbeats, hasLength(1));

      repository.noAnswer = null;
      offline.complete();
      await tester.pump();
      expect(repository.updates, hasLength(2));
      expect(repository.updates.last.bpm, 140);
      await leave(tester);
    });

    testWidgets('without network can still end, and is told', (tester) async {
      await goLive(tester);
      repository.noAnswer = Completer<void>();
      metronome.tempo(100);
      await tester.pump();
      unawaited(controller.end());
      await tester.pump(const Duration(seconds: 6));
      expect(repository.ended, ['session']);
      expect(container.read(liveHostControllerProvider), isNull);
      expect(find.textContaining("You're offline"), findsOneWidget);
      await leave(tester);
    });

    testWidgets('is told when End is refused, and stays live', (tester) async {
      await goLive(tester);
      repository.endError = StateError('refused');
      await controller.end();
      await tester.pump();
      expect(container.read(liveHostControllerProvider), 'session');
      expect(
        find.textContaining('Could not end the live session'),
        findsOneWidget,
      );
      await leave(tester);
    });

    testWidgets('who signs out hosts no more', (tester) async {
      await goLive(tester);
      when(auth.currentUser).thenReturn(null);
      signIns.add(null);
      await tester.pump();
      expect(container.read(liveHostControllerProvider), isNull);
      await tester.pump(LiveSession.heartbeatInterval * 2);
      expect(repository.heartbeats, isEmpty);
      metronome.tempo(100);
      await tester.pump();
      expect(repository.updates, isEmpty);
      await leave(tester);
    });

    testWidgets('sends the exact tempo of a song', (tester) async {
      await goLive(tester);
      metronome.exactTempo(169.6);
      await tester.pump();
      expect(repository.updates.last.bpm, 169.6);
      await leave(tester);
    });

    testWidgets(
      'announces a new tempo for a bar line, with what comes before',
      (tester) async {
        await goLive(tester);
        metronome.play();
        now += 100;
        metronome.tick(0);
        await tester.pump();
        expect(repository.updates.last.anchorServerMs, 40100);

        // Bar 3 begins in 300 ms: too soon to tell everyone.
        now = 40100 + 5700;
        metronome.tempo(60);
        await tester.pump();
        var sent = repository.updates.last;
        expect((sent.bpm, sent.anchorBar, sent.anchorServerMs), (60, 4, 48100));
        expect(sent.before!.bpm, 120);
        expect(livePosition(sent, now).bar, 2);

        // Changed again before that: the same bar line.
        metronome.tempo(80);
        await tester.pump();
        sent = repository.updates.last;
        expect((sent.bpm, sent.anchorBar, sent.anchorServerMs), (80, 4, 48100));
        expect(sent.before!.bpm, 120);
        await leave(tester);
      },
    );

    testWidgets('counts the next song from its first bar line', (tester) async {
      await goLive(tester);
      final made = DateTime(2020);
      metronome.play();
      metronome.tick(0);
      now += 1000;
      metronome.loadSongTempo(
        Song(
          id: '1',
          title: 'Next',
          artist: '',
          ourBPM: 90,
          createdAt: made,
          updatedAt: made,
        ),
      );
      await tester.pump();
      final sent = repository.songs.single.transport;
      expect((sent.bpm, sent.anchorBar, sent.anchorServerMs), (90, 0, 42000));
      expect(sent.before!.anchorBar, 0);
      await leave(tester);
    });

    testWidgets('with a pad playing changes the tempo at the next click', (
      tester,
    ) async {
      await goLive(tester);
      metronome.play();
      metronome.tick(0);
      backing.pad('verse', 0);
      now += 600;
      metronome.tempo(60);
      await tester.pump();
      final sent = repository.updates.last;
      // Beat 3 stays where it was, at 41000; the beats after it take longer.
      expect(sent.before, isNull);
      expect(sent.anchorServerMs, 41000 - 2000);
      await leave(tester);
    });

    testWidgets('tells the bar of a waiting pad in the bars of the song', (
      tester,
    ) async {
      await goLive(tester);
      metronome.play();
      metronome.tick(0);
      now += 2 * 2000;
      metronome.tick(0, bar: 2);
      backing.pad('chorus', 8);
      backing.queue('verse', atBar: 4);
      await tester.pump();
      final sent = repository.updates.last;
      expect((sent.anchorBar, sent.queuedAtBar), (8, 10));
      await leave(tester);
    });

    testWidgets('corrects the beat when its click has drifted', (tester) async {
      await goLive(tester);
      metronome.play();
      metronome.tick(0);
      await tester.pump();
      final before = repository.updates.length;
      for (var beat = 1; beat <= 8; beat++) {
        // 8 ms late for good; one report comes much later than that.
        now = 40000 + beat * 500 + (beat == 3 ? 90 : 8);
        metronome.tick(beat % 4, bar: beat ~/ 4);
        await tester.pump();
      }
      expect(repository.updates, hasLength(before + 1));
      expect(repository.updates.last.anchorServerMs, 40008);
      await leave(tester);
    });
  });
}
