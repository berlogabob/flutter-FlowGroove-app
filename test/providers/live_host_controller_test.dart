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
import 'package:flowgroove/repositories/live_session_repository.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flowgroove/services/server_clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_provider_test.mocks.dart';

class FakeLiveSessionRepository extends Fake implements LiveSessionRepository {
  final updates = <LiveTransport>[];
  final ended = <String>[];
  final heartbeats = <String>[];
  final songs = <({LiveSong song, int? index, LiveTransport transport})>[];
  final hostRoles = <String>[];
  final createdBandIds = <String?>[];
  final setBands = <String>[];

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
    return 'session';
  }

  @override
  Future<void> updateTransport(String id, LiveTransport transport) async {
    updates.add(transport);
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
  }

  @override
  Future<void> end(String id) async {
    ended.add(id);
  }
}

class FakeBackingTransport extends BackingTransportNotifier {
  @override
  BackingTransportState build() => const BackingTransportState();

  void setBar(int bar) => state = state.copyWith(songBar: bar);
  void spans(List<SectionSpan> spans) => state = state.copyWith(spans: spans);
  void queue(String id) => state = state.copyWith(queuedId: id);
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
  void play() => state = state.copyWith(isPlaying: true);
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
}
