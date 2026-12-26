import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/services/audio/midi/drum_samples.dart';
import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/metronome_session.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/providers/practice_stats_provider.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/repositories/metronome_session_repository.dart';
import 'package:flowgroove/screens/practice_regions/song_map/song_map_letters.dart';
import 'package:flowgroove/screens/practice_regions/song_map/song_map_pads.dart';
import 'package:flowgroove/screens/practice_regions/song_map/song_map_tempo_banner.dart';
import 'package:flowgroove/screens/practice_regions/song_map/song_map_timeline.dart';
import 'package:flowgroove/screens/practice_regions/song_map/song_map_transport.dart';
import 'package:flowgroove/screens/practice_regions_screen.dart';
import 'package:flowgroove/services/audio/audio_file_cache.dart';
import 'package:flowgroove/services/audio/audio_note_recorder.dart';
import 'package:flowgroove/services/audio/backing_engine.dart';
import 'package:flowgroove/services/audio/song_peaks.dart';
import 'package:flowgroove/widgets/custom_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show AudioPlayer;
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.mocks.dart';
import '../providers/backing_transport_test.dart'
    show FakeBackingEngine, FakeMetronome;

/// A platform player that loads instantly and reports a fixed duration, so the
/// screen can be built without any of just_audio's native plumbing.
class _FakeAudioPlayer extends AudioPlayerPlatform {
  _FakeAudioPlayer(super.id);

  final _events = StreamController<PlaybackEventMessage>.broadcast();
  Duration position = Duration.zero;
  Duration loadedDuration = duration;
  static Duration sourceDuration = duration;
  ClippingAudioSourceMessage? clip;
  LoopModeMessage? loopMode;
  int playCalls = 0;
  int pauseCalls = 0;
  int loadCalls = 0;
  double speed = 1;
  String? loadedUri;
  Future<void>? loadGate;
  Future<void>? pauseGate;
  bool playing = false;
  final calls = <String>[];

  /// Calls the phone's player refuses, by name.
  final refused = <String>{};
  int currentIndex = 0;

  void _answer(String call) {
    if (refused.contains(call)) throw StateError('player refused $call');
  }

  static const duration = Duration(seconds: 20);

  void emit({
    Duration? reportedDuration,
    ProcessingStateMessage processingState = ProcessingStateMessage.ready,
  }) => _events.add(
    PlaybackEventMessage(
      processingState: processingState,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: loadedDuration,
      duration: reportedDuration ?? loadedDuration,
      icyMetadata: null,
      currentIndex: currentIndex,
      androidAudioSessionId: null,
    ),
  );

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    loadCalls++;
    _answer('load');
    if (loadGate case final gate?) await gate;
    var source = request.audioSourceMessage;
    if (source is ConcatenatingAudioSourceMessage) {
      source = source.children.single;
    }
    clip = source is ClippingAudioSourceMessage ? source : null;
    calls.add(clip == null ? 'load' : 'setClip');
    currentIndex = 0;
    final uriSource = clip?.child ?? source;
    loadedUri = uriSource is UriAudioSourceMessage ? uriSource.uri : null;
    loadedDuration = clip == null
        ? sourceDuration
        : (clip!.end ?? sourceDuration) - (clip!.start ?? Duration.zero);
    position = request.initialPosition ?? Duration.zero;
    // On a timer, not a microtask: the event stream is a broadcast stream and
    // just_audio subscribes after load() returns, so an immediate emit is
    // dropped and the load never resolves.
    Timer(const Duration(milliseconds: 5), emit);
    return LoadResponse(duration: loadedDuration);
  }

  @override
  Future<PlayResponse> play(PlayRequest request) async {
    playCalls++;
    calls.add('play');
    playing = true;
    return PlayResponse();
  }

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    pauseCalls++;
    calls.add('pause');
    if (pauseGate case final gate?) await gate;
    playing = false;
    return PauseResponse();
  }

  // just_audio configures the player on every activation and the base class
  // throws for anything unimplemented, which would fail the load before it
  // starts. None of these affect what the screen shows.
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    speed = request.speed;
    return SetSpeedResponse();
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async => SetSkipSilenceResponse();

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
    ConcatenatingInsertAllRequest request,
  ) async {
    _answer('queue');
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    ConcatenatingRemoveRangeRequest request,
  ) async {
    _answer('unqueue');
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async {
    _answer('loopMode');
    loopMode = request.loopMode;
    return SetLoopModeResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async => SetShuffleModeResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async => SetAndroidAudioAttributesResponse();

  @override
  Future<SetAutomaticallyWaitsToMinimizeStallingResponse>
  setAutomaticallyWaitsToMinimizeStalling(
    SetAutomaticallyWaitsToMinimizeStallingRequest request,
  ) async => SetAutomaticallyWaitsToMinimizeStallingResponse();

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    calls.add('seek');
    position = request.position ?? Duration.zero;
    emit();
    return SeekResponse();
  }

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    unawaited(_events.close());
    return DisposeResponse();
  }
}

class _FakeJustAudio extends JustAudioPlatform {
  _FakeJustAudio({this.refused});

  /// What a new player refuses, see [_FakeAudioPlayer.refused].
  final Set<String> Function()? refused;
  final players = <String, _FakeAudioPlayer>{};

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      players[request.id] = _FakeAudioPlayer(request.id)
        ..refused.addAll(refused?.call() ?? const {});

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async {
    players.remove(request.id);
    return DisposePlayerResponse();
  }

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(
    DisposeAllPlayersRequest request,
  ) async {
    players.clear();
    return DisposeAllPlayersResponse();
  }
}

class _SessionLog extends MetronomeSessionRepository {
  final saved = <MetronomeSession>[];

  @override
  Future<void> save(MetronomeSession session) async => saved.add(session);
}

/// In-memory stand-in so saves are observable without Firestore.
class _InMemoryLabRepo extends FirestoreLabRepository {
  // The base constructor resolves `.instance` when given nulls, which needs a
  // live Firebase app — hand it mocks instead.
  _InMemoryLabRepo()
    : super(firestore: MockFirebaseFirestore(), auth: MockFirebaseAuth());

  final saved = <SongLabEntry>[];
  final deleted = <String>[];

  @override
  Future<void> saveEntry(SongLabEntry entry, {String? bandId}) async =>
      saved.add(entry);

  @override
  Future<void> saveChanges(
    SongLabEntry before,
    SongLabEntry after, {
    String? bandId,
  }) => saveEntry(after, bandId: bandId);

  @override
  Future<void> deleteEntry(
    String songId,
    String entryId, {
    String? bandId,
  }) async => deleted.add(entryId);

  @override
  Stream<List<SongLabEntry>> watchEntries(String songId, {String? bandId}) =>
      const Stream.empty();
}

Int16List _clickTrack({int seconds = 20}) {
  const sampleRate = 22050;
  final pcm = Int16List(sampleRate * seconds);
  var beat = 0;
  for (
    var t = sampleRate * 300 ~/ 1000;
    t + 220 < pcm.length;
    t += sampleRate ~/ 2
  ) {
    final value = beat++ % 4 == 0 ? 30000 : 12000;
    for (var b = 0; b < 220; b++) {
      pcm[t + b] = b.isEven ? value : -value;
    }
  }
  return pcm;
}

const _regions = [
  AudioRegion(id: 'verse', name: 'Verse 2', startMs: 0, endMs: 10000),
  AudioRegion(id: 'chorus', name: 'Chorus', startMs: 10000, endMs: 20000),
];

const _entry = PracticeRegionsScreenFixture.entry;

class PracticeRegionsScreenFixture {
  PracticeRegionsScreenFixture({
    Duration duration = _FakeAudioPlayer.duration,
  }) {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      _FakeAudioPlayer.sourceDuration = duration;
      final previousAutoOpen = PracticeRegionsScreen.autoOpenSetup;
      PracticeRegionsScreen.autoOpenSetup = false;
      addTearDown(() => PracticeRegionsScreen.autoOpenSetup = previousAutoOpen);
      final previousCache = audioFileCache;
      audioFileCache = (_, _) async => null;
      addTearDown(() => audioFileCache = previousCache);
      final previousPlatform = JustAudioPlatform.instance;
      _audio = _FakeJustAudio();
      JustAudioPlatform.instance = _audio;
      addTearDown(() => JustAudioPlatform.instance = previousPlatform);
      _repo = _InMemoryLabRepo();
      _fetched = [];
      _sessions = _SessionLog();
      _engine = FakeBackingEngine();
      _offline = false;
    });
  }

  late _FakeJustAudio _audio;
  late _InMemoryLabRepo _repo;
  late List<String> _fetched;
  late _SessionLog _sessions;
  late FakeBackingEngine _engine;

  /// Every download of the recording fails while this is true.
  bool _offline = false;

  // ignore: unreachable_from_main, used by song_map_keys_test.dart.
  List<SongLabEntry> get savedEntries => _repo.saved;

  // ignore: unreachable_from_main, used by stability_test.dart.
  void emitPosition(int ms, {Duration? reportedDuration}) {
    _audio.players.values.single
      ..position = Duration(milliseconds: ms)
      ..emit(reportedDuration: reportedDuration);
  }

  // ignore: unreachable_from_main, used by play_resume_test.dart.
  void emitCompleted() {
    final player = _audio.players.values.single;
    player
      ..position = player.loadedDuration
      ..emit(processingState: ProcessingStateMessage.completed);
  }

  // ignore: unreachable_from_main, used by play_resume_test.dart.
  Duration get platformPosition => _audio.players.values.single.position;

  // ignore: unreachable_from_main, used by stability_test.dart.
  Completer<void> holdNextLoad() {
    final release = Completer<void>();
    _audio.players.values.single.loadGate = release.future;
    return release;
  }

  // ignore: unreachable_from_main, used by play_resume_test.dart.
  bool get platformPlaying => _audio.players.values.single.playing;

  // ignore: unreachable_from_main, used by play_resume_test.dart.
  Completer<void> holdNextPause() {
    final release = Completer<void>();
    _audio.players.values.single.pauseGate = release.future;
    return release;
  }

  // ignore: unreachable_from_main, used by stability_test.dart.
  void startQueuedBacking() => _engine.playing(_engine.commands.last);

  static SongLabEntry entry({
    String id = 'e1',
    String songId = '_inbox',
    List<AudioRegion> regions = _regions,
    AudioGrid? grid,
  }) => SongLabEntry(
    id: id,
    songId: songId,
    type: LabEntryType.recording,
    authorId: 'u1',
    createdAt: DateTime(2026, 7, 28),
    updatedAt: DateTime(2026, 7, 28),
    attachmentIds: const ['https://example.com/take.wav'],
    regions: regions,
    grid: grid,
  );

  Future<void> settleAudio(WidgetTester tester) async {
    // just_audio activates its platform on real async gaps that fake time
    // never reaches, so let real time pass between frames.
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pump(
    WidgetTester tester,
    SongLabEntry entry, {
    bool demo = false,
    Uint8List? bytes,
    ThemeData? theme,
    AudioPlayer? player,
    bool pushRoute = false,
    List<Override> overrides = const [],
    FirestoreLabRepository? repository,
  }) async {
    final screen = PracticeRegionsScreen(entry: entry, player: player);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          labRepositoryProvider.overrideWithValue(repository ?? _repo),
          isDemoUserProvider.overrideWithValue(demo),
          metronomeSessionRepositoryProvider.overrideWithValue(_sessions),
          backingEngineProvider.overrideWithValue(_engine),
          metronomeProvider.overrideWith(FakeMetronome.new),
          ...overrides,
          audioBytesFetcherProvider.overrideWithValue((url) async {
            _fetched.add(url);
            if (_offline) throw const SocketException('offline');
            return bytes ?? Uint8List(0);
          }),
        ],
        child: MaterialApp(
          theme: theme,
          home: pushRoute ? const SizedBox.shrink() : screen,
        ),
      ),
    );
    if (pushRoute) {
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push<void>(MaterialPageRoute(builder: (_) => screen)),
      );
      await tester.pumpAndSettle();
    }
    await settleAudio(tester);
  }
}

void main() {
  // Drum samples load once per process; load them on real async so a cached
  // future never belongs to one test's fake-async zone.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await preloadDrumSamples();
  });

  final fixture = PracticeRegionsScreenFixture();
  final pump = fixture.pump;
  final settleAudio = fixture.settleAudio;
  late _FakeJustAudio audio;
  late _InMemoryLabRepo repo;
  late List<String> fetched;
  late _SessionLog sessions;
  late FakeBackingEngine engine;
  setUp(() {
    audio = fixture._audio;
    repo = fixture._repo;
    fetched = fixture._fetched;
    sessions = fixture._sessions;
    engine = fixture._engine;
  });

  Future<void> showMore(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
  }

  Future<void> tapEdit(WidgetTester tester) async {
    await showMore(tester);
    final edit = find.byKey(const ValueKey('shift'));
    expect(edit.hitTestable(), findsOneWidget);
    await tester.tap(edit);
    await tester.pumpAndSettle();
  }

  Future<void> openMore(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await settleAudio(tester);
  }

  Future<void> runAnalysis(WidgetTester tester) async {
    await tester.tap(find.text('Analyze'));
    for (var i = 0; i < 20; i++) {
      await settleAudio(tester);
      if (find.text('Analyzing song…').evaluate().isEmpty) return;
    }
  }

  Future<void> selectRun(WidgetTester tester) async {
    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('region-pad-verse'))),
      pointer: 1,
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(
      find.byKey(const ValueKey('region-pad-chorus')),
      pointer: 2,
    );
    await hold.up();
    await settleAudio(tester);
  }

  Finder timeline() => find.byKey(const ValueKey('song-map-overview-waveform'));

  testWidgets('practice shows pads and discloses marker editing until Done', (
    tester,
  ) async {
    await pump(tester, _entry());
    expect(find.byType(SongMapPads), findsOneWidget);
    final addMarker = find.byKey(const ValueKey('add-marker'));
    expect(addMarker, findsNothing);
    expect(find.text('Snap to bar'), findsNothing);
    await showMore(tester);
    expect(addMarker, findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('marker-handle-0')), findsNothing);
    await tapEdit(tester);
    expect(find.text('Tap a pad to edit'), findsOneWidget);
    expect(addMarker, findsNothing);
    expect(find.byType(SongMapPads), findsOneWidget);
    expect(find.byKey(const ValueKey('marker-handle-0')), findsOneWidget);
    await showMore(tester);
    expect(addMarker.hitTestable(), findsOneWidget);
    expect(find.byTooltip('Add marker'), findsOneWidget);
    final edit = find.byKey(const ValueKey('shift'));
    expect(
      find.descendant(of: edit, matching: find.byIcon(Icons.done)),
      findsOneWidget,
    );
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await showMore(tester);
    expect(addMarker, findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(SongMapPads), findsOneWidget);
  });

  testWidgets('Shift + pad edits the slice end or deletes it', (tester) async {
    await pump(tester, _entry());
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await tester.pumpAndSettle();
    expect(find.text('Also start of Chorus'), findsOneWidget);
    expect(repo.saved, isEmpty);
    await tester.tap(find.text('Delete slice'));
    await settleAudio(tester);
    expect(repo.saved.last.regions.single.name, 'Chorus');
    expect(repo.saved.last.regions.single.startMs, 0);
  });

  testWidgets('Undo restores a deleted slice once', (tester) async {
    await pump(tester, _entry());
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete slice'));
    await settleAudio(tester);
    expect(repo.saved.last.regions, hasLength(1));
    await tester.tap(find.byTooltip('Undo'));
    await settleAudio(tester);
    expect(
      [for (final r in repo.saved.last.regions) r.name],
      ['Verse 2', 'Chorus'],
    );
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
          .onPressed,
      isNull,
    );
  });

  testWidgets('Shift name chips fill the first unnamed slice', (tester) async {
    await pump(
      tester,
      _entry(
        regions: const [
          AudioRegion(id: 'a', name: 'Intro', startMs: 0, endMs: 5000),
          AudioRegion(id: 'b', name: '', startMs: 5000, endMs: 10000),
          AudioRegion(id: 'c', name: '', startMs: 10000, endMs: 20000),
        ],
      ),
    );
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('name-chip-Verse')));
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('name-chip-Chorus')));
    await settleAudio(tester);
    expect(
      [for (final r in repo.saved.last.regions) r.name],
      ['Intro', 'Verse', 'Chorus'],
    );
    expect(find.byKey(const ValueKey('name-chip-Verse')), findsNothing);
  });

  test(
    'named section lookup matches numbered repeats and excludes unnamed',
    () {
      final letters = SongMapLetters(const [
        AudioRegion(id: 'chorus', name: 'Chorus 1', startMs: 0, endMs: 1000),
        AudioRegion(id: 'verse', name: 'Verse', startMs: 1000, endMs: 2000),
        AudioRegion(id: 'unnamed', name: '', startMs: 2000, endMs: 3000),
      ]);
      Color? colorForName(String name) => letters.forSectionName(name)?.color;
      expect(colorForName('Chorus 2'), letters[0].color);
      expect(colorForName('Chorus 2'), colorForName('chorus'));
      expect(colorForName('Verse'), isNot(colorForName('Chorus')));
      expect(colorForName(''), isNull);
    },
  );

  testWidgets('Loop seam plays the slice clip from its tail, then hands the '
      'loop back', (tester) async {
    await pump(tester, _entry());
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('slice-end')));
    await settleAudio(tester);
    final player = audio.players.values.single;
    await tester.ensureVisible(find.byKey(const ValueKey('loop-seam')));
    await tester.tap(find.byKey(const ValueKey('loop-seam')));
    await settleAudio(tester);
    expect(player.clip!.start, Duration.zero);
    expect(player.clip!.end, const Duration(seconds: 10));
    // Starts 1.5 s before the end: you hear the join first.
    expect(player.position, const Duration(milliseconds: 8500));
    expect(player.calls.last, 'play');
    await tester.ensureVisible(find.text('+10 ms'));
    await tester.tap(find.text('+10 ms'));
    await tester.pump(const Duration(milliseconds: 300));
    await settleAudio(tester);
    expect(player.clip!.end, const Duration(milliseconds: 10010));
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Done'));
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await settleAudio(tester);
    expect(repo.saved.last.regions.first.endMs, 10010);
    expect(find.text('Looping Verse 2'), findsOneWidget);
  });

  testWidgets('a quick hold + tap makes a run; the taps do not undo it', (
    tester,
  ) async {
    await pump(tester, _entry());
    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('region-pad-verse'))),
      pointer: 1,
    );
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(
      find.byKey(const ValueKey('region-pad-chorus')),
      pointer: 2,
    );
    await hold.up();
    await settleAudio(tester);
    expect(find.text('Looping Verse 2 → Chorus'), findsOneWidget);
  });

  testWidgets('Range stretches the loop across two pads', (tester) async {
    await pump(tester, _entry());
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('song-map-key-Range')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(find.text('Looping Verse 2 → Chorus'), findsOneWidget);
  });

  testWidgets('Skip hides the pad outside Shift and is saved', (tester) async {
    await pump(tester, _entry());
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('slice-skip')));
    await settleAudio(tester);
    expect(repo.saved.last.regions.first.skip, isTrue);
    expect(find.byKey(const ValueKey('region-pad-verse')), findsOneWidget);
    await tapEdit(tester);
    expect(find.byKey(const ValueKey('region-pad-verse')), findsNothing);
    expect(find.text('1 skipped'), findsOneWidget);
  });

  testWidgets('Skip N short marks slices under a bar as skipped', (
    tester,
  ) async {
    await pump(
      tester,
      _entry(
        grid: const AudioGrid(bpm: 120),
        regions: const [
          AudioRegion(id: 'a', name: '', startMs: 0, endMs: 800),
          AudioRegion(id: 'b', name: 'Verse', startMs: 800, endMs: 20000),
        ],
      ),
    );
    expect(find.text('⚠ 0.8 s'), findsOneWidget);
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('skip-short')));
    await settleAudio(tester);
    expect([for (final r in repo.saved.last.regions) r.skip], [true, false]);
  });

  testWidgets('Shift + pad focuses the zoom on the exact slice', (
    tester,
  ) async {
    await pump(tester, _entry());
    final overview = find.byKey(const ValueKey('song-map-overview'));
    final zoom = find.byKey(const ValueKey('song-map-zoom'));
    expect(tester.widget<SongMapOverview>(overview).viewport, (
      startMs: 0,
      endMs: 20000,
    ));
    expect(tester.widget<SongMapTimeline>(zoom).viewport, (
      startMs: 0,
      endMs: 10000,
    ));
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(tester.widget<SongMapOverview>(overview).viewport, (
      startMs: 0,
      endMs: 20000,
    ));
    expect(tester.widget<SongMapTimeline>(zoom).viewport, (
      startMs: 10000,
      endMs: 20000,
    ));
    await tapEdit(tester);
    expect(tester.widget<SongMapTimeline>(zoom).viewport, (
      startMs: 0,
      endMs: 10000,
    ));
  });

  testWidgets('a long song fits a small phone without scrolling the page', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(
      tester,
      _entry(
        regions: [
          for (var i = 0; i < 24; i++)
            AudioRegion(
              id: 'r$i',
              name: 'Part $i',
              startMs: i * 800,
              endMs: (i + 1) * 800,
            ),
        ],
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('Play').hitTestable(), findsOneWidget);
    expect(find.byTooltip('More').hitTestable(), findsOneWidget);
    await showMore(tester);
    expect(find.byKey(const ValueKey('shift')).hitTestable(), findsOneWidget);
  });

  testWidgets('empty practice offers Analyze song to editors', (tester) async {
    final previousDecode = PracticeRegionsScreen.decodePcm;
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => _clickTrack();
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    await pump(tester, _entry(regions: const []));
    expect(find.text('No sections yet'), findsOneWidget);
    await tester.tap(find.text('Analyze song'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(MaterialBanner, 'Analyze song'), findsOneWidget);
    await runAnalysis(tester);
    expect(find.textContaining(RegExp(r'\d+ found$')), findsOneWidget);
    expect(find.byType(SongMapTimeline), findsOneWidget);
    expect(repo.saved, isEmpty);
    await tester.tap(find.text('Done'));
    await settleAudio(tester);
    expect(repo.saved.single.regions, isNotEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await settleAudio(tester);
    await pump(tester, _entry(regions: const []), demo: true);
    expect(find.text('Analyze song'), findsNothing);
  });

  testWidgets('Analyze song prompts once per entry and waits for Analyze', (
    tester,
  ) async {
    PracticeRegionsScreen.autoOpenSetup = true;
    final previousDecode = PracticeRegionsScreen.decodePcm;
    var decodes = 0;
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decodes++;
          return null;
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    SongLabEntry entry(String id) => _entry(
      id: id,
      regions: const [],
    ).copyWith(peaks: List.filled(100, 32), peaksRms: true);
    final prompt = find.widgetWithText(MaterialBanner, 'Analyze song');
    await pump(tester, entry('e1'));
    expect(prompt, findsOneWidget);
    expect(find.text('Analyze'), findsOneWidget);
    expect(fetched, isEmpty);
    expect(decodes, 0);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(prompt, findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('practice_setup_seen_e1'), isTrue);
    expect(repo.saved, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await settleAudio(tester);
    await pump(tester, entry('e1'));
    expect(prompt, findsNothing);
    await tester.tap(find.text('Analyze song'));
    await tester.pumpAndSettle();
    expect(prompt, findsOneWidget);
    expect(fetched, isEmpty);
    expect(decodes, 0);
    await tester.tap(find.text('Analyze'));
    await settleAudio(tester);
    expect(fetched, ['https://example.com/take.wav']);
    expect(decodes, 1);
    expect(repo.saved, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await settleAudio(tester);
    await pump(tester, entry('e2'));
    expect(prompt, findsOneWidget);
    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();
    expect(prefs.getBool('practice_setup_seen_e2'), isTrue);
    expect(fetched, hasLength(1));
    expect(decodes, 1);
  });

  testWidgets('autoOpenSetup hook suppresses setup without marking it seen', (
    tester,
  ) async {
    _FakeAudioPlayer.sourceDuration = const Duration(seconds: 60);
    await pump(tester, _entry(regions: const []));
    expect(find.widgetWithText(MaterialBanner, 'Analyze song'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('practice_setup_seen_e1'), isFalse);
  });

  testWidgets('re-analysis keeps the old map until Done', (tester) async {
    const second = 22050;
    final pcm = _clickTrack(seconds: 48);
    for (var i = 0; i < pcm.length; i++) {
      if (pcm[i] != 0) continue;
      final frequency = (i ~/ (second * 16)).isEven ? 110 : 1760;
      pcm[i] = (4000 * math.sin(2 * math.pi * frequency * i / second)).round();
    }
    _FakeAudioPlayer.sourceDuration = const Duration(seconds: 48);
    final previousDecode = PracticeRegionsScreen.decodePcm;
    var decodes = 0;
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decodes++;
          return pcm;
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    await pump(tester, _entry());
    expect(decodes, 1);

    SongMapTimeline map() => tester.widget(find.byType(SongMapTimeline));
    Future<void> analyze() async {
      await openMore(tester, 'Analyze song');
      await runAnalysis(tester);
      expect(find.textContaining(RegExp(r'\d+ found$')), findsOneWidget);
      expect(map().view.regions, _regions);
      expect(map().candidateBoundariesMs, isNotEmpty);
      expect(repo.saved, isEmpty);
    }

    await analyze();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'\d+ found$')), findsNothing);
    expect(map().view.regions, _regions);
    expect(map().candidateBoundariesMs, isEmpty);
    expect(repo.saved, isEmpty);

    await analyze();
    await tester.tap(find.text('Done'));
    await settleAudio(tester);
    expect(find.textContaining(RegExp(r'\d+ found$')), findsNothing);
    expect(repo.saved.single.regions, isNot(equals(_regions)));
    expect(map().view.regions, repo.saved.single.regions);
    expect(map().candidateBoundariesMs, isEmpty);
    expect(decodes, 1);
  });

  testWidgets('the click follows a map as soon as Analyze has found it', (
    tester,
  ) async {
    final pcm = _clickTrack(seconds: 48);
    _FakeAudioPlayer.sourceDuration = const Duration(seconds: 48);
    final previousDecode = PracticeRegionsScreen.decodePcm;
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => pcm;
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    // A saved grid the song is not on: what an older analysis left behind.
    await pump(tester, _entry(grid: const AudioGrid(bpm: 97, offsetMs: 40)));
    await tester.longPress(find.byKey(const ValueKey('play')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Click & drums'));
    await settleAudio(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(engine.loads.single.renderBpm, 97);

    await openMore(tester, 'Analyze song');
    await runAnalysis(tester);
    expect(find.textContaining(RegExp(r'\d+ found$')), findsOneWidget);
    // The screen shows the new map's lines now. The click has to be on them
    // too, and not on the saved grid it was started with. The re-attach
    // renders the drum loop on real time, which a loaded machine stretches.
    for (var i = 0; i < 20 && engine.loads.length < 2; i++) {
      await settleAudio(tester);
    }
    expect(engine.loads, hasLength(2));
    expect(engine.loads.last.renderBpm, isNot(97));
  });

  testWidgets(
    'tapping a pad loops only Chorus and tapping again keeps playing',
    (tester) async {
      await pump(tester, _entry());
      await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
      await settleAudio(tester);
      await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
      await settleAudio(tester);
      expect(find.text('Looping Chorus'), findsOneWidget);
      final player = audio.players.values.single;
      expect(player.clip?.start, const Duration(seconds: 10));
      expect(player.clip?.end, const Duration(seconds: 20));
      expect(player.loopMode, LoopModeMessage.one);
      await tester.tap(find.text('Play'));
      await settleAudio(tester);
      await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
      await settleAudio(tester);
      expect(find.textContaining('Looping'), findsNothing);
      expect(player.clip, isNull);
      expect(player.loopMode, LoopModeMessage.off);
      expect(find.text('Pause'), findsOneWidget);
      expect(repo.saved, isEmpty);
    },
  );

  testWidgets(
    'holding Verse 2 and tapping Chorus loops the run for demo users',
    (tester) async {
      await pump(tester, _entry(), demo: true);
      final hold = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('region-pad-verse'))),
        pointer: 1,
      );
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(
        find.byKey(const ValueKey('region-pad-chorus')),
        pointer: 2,
      );
      await settleAudio(tester);
      expect(find.text('Looping Verse 2 → Chorus'), findsOneWidget);
      final player = audio.players.values.single;
      expect(player.clip?.start, Duration.zero);
      expect(player.clip?.end, const Duration(seconds: 20));
      expect(player.loopMode, LoopModeMessage.one);
      await hold.up();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
      await settleAudio(tester);
      expect(find.text('Looping Chorus'), findsOneWidget);
      expect(repo.saved, isEmpty);
    },
  );

  testWidgets('cached audio loads a local file and PCM can bypass disk', (
    tester,
  ) async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    audioFileCache = (url, fetch) async {
      expect(url, 'https://example.com/take.wav?token=test');
      return File('/tmp/practice_e1.wav');
    };
    final previousDecode = PracticeRegionsScreen.decodePcm;
    PracticeRegionsScreen.decodePcm =
        (data, {required sampleRate, required durationMs}) async {
          expect(data, same(bytes));
          return null;
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    const url = 'https://example.com/take.wav?token=test';
    await pump(tester, _entry().copyWith(attachmentIds: [url]), bytes: bytes);
    expect(
      audio.players.values.single.loadedUri,
      'file:///tmp/practice_e1.wav',
    );
    audioFileCache = (_, _) async => null;
    await tapEdit(tester);
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    expect(fetched, [url]);
  });

  testWidgets('a null cache path falls back to the URL', (tester) async {
    await pump(tester, _entry());
    expect(
      audio.players.values.single.loadedUri,
      'https://example.com/take.wav',
    );
  });

  testWidgets('Suggest tempo grid applies a 120 BPM click track grid', (
    tester,
  ) async {
    final previousDecode = PracticeRegionsScreen.decodePcm;
    var decodes = 0;
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decodes++;
          expect(sampleRate, 22050);
          expect(durationMs, 20000);
          return _clickTrack();
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    final skipped = [
      for (final region in _regions) region.copyWith(skip: true),
    ];
    await pump(tester, _entry(regions: skipped));
    expect(find.byKey(const ValueKey('song-map-zoom-waveform')), findsNothing);
    expect(decodes, 0);
    await openMore(tester, 'Auto slice');
    await settleAudio(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Suggest tempo grid'));
    await settleAudio(tester);
    expect(find.textContaining('BPM · downbeat'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await settleAudio(tester);
    expect(repo.saved.single.grid!.bpm, closeTo(120, 0.5));
    expect(repo.saved.single.grid!.offsetMs, closeTo(300, 20));
    expect(repo.saved.single.grid!.beatsPerBar, 4);
    expect(repo.saved.single.regions, hasLength(2));
    expect(repo.saved.single.regions, skipped);
    await openMore(tester, 'Auto slice');
    await settleAudio(tester);
    expect(decodes, 1);
    expect(fetched, ['https://example.com/take.wav']);
    Navigator.of(tester.element(find.text('Apply'))).pop();
    await settleAudio(tester);
  });

  testWidgets('Slice every 4 bars previews and confirms replacing regions', (
    tester,
  ) async {
    final previousDecode = PracticeRegionsScreen.decodePcm;
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => null;
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    const grid = AudioGrid(bpm: 120, offsetMs: 1000);
    await pump(tester, _entry(grid: grid));
    await openMore(tester, 'Auto slice');
    await settleAudio(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Slice every N bars'));
    await tester.pump();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '4')).selected,
      isTrue,
    );
    expect(find.text('4 slices'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await settleAudio(tester);
    expect(find.text('Replace 2 regions?'), findsOneWidget);
    expect(repo.saved, isEmpty);
    await tester.tap(find.widgetWithText(CustomButton, 'Replace'));
    await settleAudio(tester);
    final regions = repo.saved.single.regions;
    expect(
      [for (final r in regions) (r.startMs, r.endMs)],
      [(0, 1000), (1000, 9000), (9000, 17000), (17000, 20000)],
    );
    for (final region in regions.skip(1)) {
      expect((region.startMs - grid.offsetMs) % 8000, 0);
    }
    expect(regions.first.name, 'Verse 2');
  });

  testWidgets(
    'transient slicing previews snapped cuts and can cancel replacement',
    (tester) async {
      final previousDecode = PracticeRegionsScreen.decodePcm;
      PracticeRegionsScreen.decodePcm = (
        bytes, {
        required sampleRate,
        required durationMs,
      }) async => _clickTrack();
      addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
      await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
      Future<void> preview() async {
        await openMore(tester, 'Auto slice');
        await settleAudio(tester);
        await tester.tap(find.widgetWithText(ChoiceChip, 'Chop by transients'));
        await tester.pump();
        final slider = tester.widget<Slider>(find.byType(Slider).last);
        expect(slider.value, 1.5);
        expect(slider.min, 0.5);
        expect(slider.max, 3);
        slider.onChanged!(2);
        await tester.pump();
        expect(find.text('10 slices'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
        await settleAudio(tester);
      }

      await preview();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await settleAudio(tester);
      expect(repo.saved, isEmpty);
      await preview();
      await tester.tap(find.widgetWithText(CustomButton, 'Replace'));
      await settleAudio(tester);
      final regions = repo.saved.single.regions;
      expect(regions, hasLength(10));
      expect(regions.first.startMs, 0);
      expect(regions.last.endMs, 20000);
      for (var i = 0; i < regions.length; i++) {
        expect(
          (regions[i].startMs, regions[i].endMs),
          (i * 2000, (i + 1) * 2000),
        );
      }
    },
  );

  testWidgets(
    'auto slice shows decoding progress and disables unavailable analysis',
    (tester) async {
      final previousDecode = PracticeRegionsScreen.decodePcm;
      final decoded = Completer<Int16List?>();
      PracticeRegionsScreen.decodePcm = (
        bytes, {
        required sampleRate,
        required durationMs,
      }) => decoded.future;
      addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
      await pump(tester, _entry(regions: const []));
      await openMore(tester, 'Auto slice');
      await settleAudio(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      decoded.complete(null);
      await settleAudio(tester);
      expect(
        find.text('Audio could not be decoded for analysis.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Slice every N bars'));
      await tester.pump();
      expect(find.text('Set a tempo grid first.'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply'))
            .onPressed,
        isNull,
      );
      Navigator.of(tester.element(find.text('Apply'))).pop();
      await settleAudio(tester);
      expect(repo.saved, isEmpty);
    },
  );

  testWidgets('cache failures fall back to the URL', (tester) async {
    audioFileCache = (_, _) async => throw StateError('cache unavailable');
    await pump(tester, _entry());
    expect(
      audio.players.values.single.loadedUri,
      'https://example.com/take.wav',
    );
  });

  testWidgets('selecting a region while playing pauses before reloading', (
    tester,
  ) async {
    await pump(tester, _entry());
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    final player = audio.players.values.single;
    player.calls.clear();
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(player.calls, ['pause', 'setClip', 'seek', 'play']);
    expect(player.position, Duration.zero);
    expect(find.text('Pause'), findsOneWidget);
  });

  testWidgets('section pads select and loop the whole section', (tester) async {
    await pump(
      tester,
      _entry(
        regions: const [
          AudioRegion(
            id: 'a',
            name: 'Verse a',
            section: 'Verse',
            startMs: 0,
            endMs: 4000,
          ),
          AudioRegion(
            id: 'b',
            name: 'Verse b',
            section: 'Verse',
            startMs: 4000,
            endMs: 8000,
          ),
          AudioRegion(
            id: 'c',
            name: 'Chorus a',
            section: 'Chorus',
            startMs: 8000,
            endMs: 20000,
          ),
        ],
      ),
    );
    expect(find.widgetWithText(SongMapPads, 'Verse'), findsOneWidget);
    expect(find.widgetWithText(SongMapPads, 'Chorus'), findsOneWidget);
    expect(find.byKey(const ValueKey('song-map-pad-b')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('song-map-pad-a')));
    await settleAudio(tester);

    expect(
      tester.widget<SongMapPads>(find.byType(SongMapPads)).selectedIndices,
      {0},
    );
    final clip = audio.players.values.single.clip;
    expect(clip?.start, Duration.zero);
    expect(clip?.end, const Duration(seconds: 8));
  });

  testWidgets('Delete note is a full touch target', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(430, 1400);
    addTearDown(tester.view.reset);
    await pump(tester, _entry().copyWith(body: '00:02 good entry'));

    final button = find.ancestor(
      of: find.byTooltip('Delete note'),
      matching: find.byType(IconButton),
    );
    final size = tester.getSize(button);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
  });

  testWidgets('renders two named regions without autoplay', (tester) async {
    await pump(tester, _entry());
    expect(find.text('Practice regions'), findsOneWidget);
    expect(find.widgetWithText(SongMapPads, 'Verse 2'), findsOneWidget);
    expect(find.widgetWithText(SongMapPads, 'Chorus'), findsOneWidget);
    expect(audio.players.values.single.playCalls, 0);
  });

  testWidgets(
    'Add marker saves an unnamed boundary without interrupting play',
    (tester) async {
      // Snap to an exact boundary even as playback advances during settling.
      const grid = AudioGrid(bpm: 120, offsetMs: 240);
      await pump(tester, _entry(regions: const [], grid: grid));
      final player = audio.players.values.single;
      await tester.tap(find.text('Play'));
      await settleAudio(tester);
      player
        ..position = const Duration(seconds: 10)
        ..emit();
      await settleAudio(tester);

      await tapEdit(tester);
      final loads = player.loadCalls;
      final pauses = player.pauseCalls;
      await showMore(tester);
      final addMarker = find.byKey(const ValueKey('add-marker'));
      expect(addMarker.hitTestable(), findsOneWidget);
      await tester.tap(addMarker);
      await settleAudio(tester);
      expect(repo.saved, hasLength(1));
      expect(repo.saved.single.regions, hasLength(2));
      final boundaryMs = grid.snap(
        10000,
        durationMs: _FakeAudioPlayer.duration.inMilliseconds,
      );
      expect(repo.saved.single.regions[0].endMs, boundaryMs);
      expect(repo.saved.single.regions[1].startMs, boundaryMs);
      expect(repo.saved.single.regions[1].name, isEmpty);
      expect(find.byKey(const ValueKey('marker-handle-0')), findsOneWidget);
      expect(find.text('Region name'), findsNothing);
      expect(find.text('Pause'), findsOneWidget);
      expect(player.loadCalls, loads);
      expect(player.pauseCalls, pauses);

      await tester.tap(
        find.byKey(ValueKey('region-pad-${repo.saved.single.regions[1].id}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await settleAudio(tester);
      expect(find.text('Region name'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Chorus'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await settleAudio(tester);
      expect(repo.saved.last.regions[1].name, 'Chorus');
    },
  );

  testWidgets('Fine-tune nudges M1 locally and saves on Done, decoding once', (
    tester,
  ) async {
    var decodes = 0;
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decodes++;
          expect(sampleRate, 22050);
          expect(durationMs, 20000);
          return Int16List.fromList(
            List.generate(
              sampleRate * durationMs ~/ 1000,
              (i) => i.isEven ? 1000 : -1000,
            ),
          );
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry());
    await tapEdit(tester);
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    expect(find.text('Fine-tune M1'), findsOneWidget);
    await tester.ensureVisible(find.text('+10 ms'));
    await tester.tap(find.text('+10 ms'));
    await tester.pump();
    await tester.ensureVisible(find.text('+10 ms'));
    await tester.tap(find.text('+10 ms'));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('00:10.020'),
      ),
      findsOneWidget,
    );
    expect(repo.saved, isEmpty);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Done'));
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await settleAudio(tester);
    expect(repo.saved.single.regions[0].endMs, 10020);
    expect(repo.saved.single.regions[1].startMs, 10020);

    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    expect(decodes, 1);
    expect(fetched, ['https://example.com/take.wav']);
    await tester.ensureVisible(find.text('+10 ms'));
    await tester.tap(find.text('+10 ms'));
    await tester.pump();
    // Dismissing the sheet discards its local preview.
    Navigator.of(tester.element(find.widgetWithText(FilledButton, 'Done')))
        .pop();
    await settleAudio(tester);
    expect(repo.saved, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('00:10.020'),
      ),
      findsOneWidget,
    );
    Navigator.of(tester.element(find.widgetWithText(FilledButton, 'Done')))
        .pop();
    await settleAudio(tester);
  });

  testWidgets('Fine-tune jog wheel moves clockwise and saves on Done', (
    tester,
  ) async {
    final previousDecode = PracticeRegionsScreen.decodePcm;
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => null;
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    await pump(tester, _entry());
    await tapEdit(tester);
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    final wheel = find.byKey(const ValueKey('marker-jog-wheel'));
    await tester.ensureVisible(wheel);
    final center = tester.getCenter(wheel);
    final gesture = await tester.startGesture(center + const Offset(0, -65));
    for (var i = 1; i <= 12; i++) {
      final angle = i * math.pi / 24;
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.moveTo(
        center + Offset(math.sin(angle) * 65, -math.cos(angle) * 65),
        timeStamp: Duration(milliseconds: i * 100),
      );
    }
    await gesture.up();
    await settleAudio(tester);
    expect(repo.saved, isEmpty);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Done'));
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await settleAudio(tester);
    final delta = repo.saved.single.regions[0].endMs - 10000;
    expect(delta, greaterThan(0));
    expect(delta, lessThan(100));
    expect(repo.saved.single.regions[1].startMs, 10000 + delta);
  });

  testWidgets('Fine-tune stays available when PCM decoding fails', (
    tester,
  ) async {
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => null;
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry());
    await tapEdit(tester);
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    final snap = tester.widget<SegmentedButton<BoundarySnap>>(
      find.byType(SegmentedButton<BoundarySnap>),
    );
    expect(
      snap.segments
          .where((s) => s.value != BoundarySnap.off)
          .every((s) => !s.enabled),
      isTrue,
    );
    await tester.ensureVisible(find.text('+1 ms'));
    await tester.tap(find.text('+1 ms'));
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Done'));
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await settleAudio(tester);
    expect(repo.saved.single.regions[0].endMs, 10001);
  });

  testWidgets(
    'Audition clears the selected loop and pauses after two seconds',
    (tester) async {
      PracticeRegionsScreen.decodePcm = (
        bytes, {
        required sampleRate,
        required durationMs,
      }) async => null;
      addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
      await pump(tester, _entry());
      await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
      await settleAudio(tester);
      await tapEdit(tester);
      await settleAudio(tester);
      await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
      await settleAudio(tester);
      final player = audio.players.values.single;
      final plays = player.playCalls;
      await tester.ensureVisible(find.text('Audition'));
      await tester.tap(find.text('Audition'));
      await settleAudio(tester);
      expect(player.clip, isNull);
      expect(player.loopMode, LoopModeMessage.off);
      expect(player.position, const Duration(seconds: 9));
      expect(player.playCalls, plays + 1);
      final pauses = player.pauseCalls;
      await tester.pump(const Duration(seconds: 2));
      await settleAudio(tester);
      expect(player.pauseCalls, pauses + 1);
      expect(repo.saved, isEmpty);
      Navigator.of(tester.element(find.widgetWithText(FilledButton, 'Done')))
          .pop();
      await settleAudio(tester);
    },
  );

  testWidgets('practice timeline seeks outside the loop and clears the clip', (
    tester,
  ) async {
    await pump(
      tester,
      _entry(
        regions: const [
          AudioRegion(id: 'intro', name: 'Intro', startMs: 0, endMs: 5000),
          AudioRegion(id: 'verse', name: 'Verse', startMs: 5000, endMs: 10000),
          AudioRegion(
            id: 'chorus',
            name: 'Chorus',
            startMs: 10000,
            endMs: 20000,
          ),
        ],
      ),
    );
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    final rect = tester.getRect(timeline());
    await tester.tapAt(Offset(rect.left + rect.width / 4, rect.center.dy));
    await settleAudio(tester);
    final player = audio.players.values.single;
    expect(player.clip, isNull);
    expect(player.loopMode, LoopModeMessage.off);
    expect(player.position, const Duration(seconds: 5));
    expect(find.textContaining('Looping'), findsNothing);
    expect(repo.saved, isEmpty);
  });

  testWidgets('practice timeline seeks within a section without selecting it', (
    tester,
  ) async {
    await pump(tester, _entry());
    final rect = tester.getRect(timeline());
    await tester.tapAt(Offset(rect.left + rect.width / 4, rect.center.dy));
    await settleAudio(tester);
    final player = audio.players.values.single;
    expect(player.position, const Duration(seconds: 5));
    expect(player.clip, isNull);
    expect(find.textContaining('Looping'), findsNothing);
    expect(repo.saved, isEmpty);
  });

  testWidgets('selecting adjacent regions loops both names', (tester) async {
    await pump(tester, _entry());
    await selectRun(tester);
    expect(find.text('Looping Verse 2 → Chorus').hitTestable(), findsOneWidget);
    final player = audio.players.values.single;
    expect(player.clip?.start, Duration.zero);
    expect(player.clip?.end, const Duration(seconds: 20));
    expect(player.loopMode, LoopModeMessage.one);
    expect(player.playCalls, 0);
    expect(player.pauseCalls, 0);
    expect(repo.saved, isEmpty);
  });

  testWidgets('clip positions use file time and deselection clears the clip', (
    tester,
  ) async {
    await pump(tester, _entry());
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    final player = audio.players.values.single;
    player
      ..position = const Duration(seconds: 2)
      ..emit();
    await settleAudio(tester);
    expect(find.text('0:12 / 0:20'), findsOneWidget);
    expect(player.clip?.start, const Duration(seconds: 10));

    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(find.textContaining('Looping'), findsNothing);
    expect(player.clip, isNull);
    expect(player.loopMode, LoopModeMessage.off);
  });

  testWidgets('demo viewers see no pencil or overflow and can loop', (
    tester,
  ) async {
    await pump(tester, _entry(), demo: true);
    expect(find.byKey(const ValueKey('shift')), findsNothing);
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('Tempo grid'), findsNothing);
    expect(find.byKey(const ValueKey('shift')), findsNothing);
    expect(find.byKey(const ValueKey('add-marker')), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('add-marker')), findsNothing);
    expect(find.byKey(const ValueKey('marker-handle-0')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await settleAudio(tester);
    expect(find.text('Looping Verse 2').hitTestable(), findsOneWidget);
    expect(repo.saved, isEmpty);
  });

  testWidgets('Edit handles still drag and save boundaries', (tester) async {
    await pump(tester, _entry());
    await tapEdit(tester);
    await tester.drag(
      find.byKey(const ValueKey('marker-handle-0')),
      const Offset(60, 0),
    );
    await settleAudio(tester);
    expect(repo.saved, hasLength(1));
    final regions = repo.saved.single.regions;
    expect(regions.first.endMs, greaterThan(10000));
    expect(regions.first.endMs, regions.last.startMs);
  });

  testWidgets('Stretch follows the song and combines with playback speed', (
    tester,
  ) async {
    const grid = AudioGrid(bpm: 80.49);
    const factor = 80 / 80.49;
    PracticeRegionsScreen.decodePcm = (
      _, {
      required sampleRate,
      required durationMs,
    }) async => null;
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry(songId: 'song-a', grid: grid));

    await tester.tap(find.text('Stretch to 80'));
    await settleAudio(tester);
    final player = audio.players.values.single;
    expect(find.text('80 BPM'), findsOneWidget);
    expect(find.byType(SongMapTempoBanner), findsNothing);
    expect(
      tester.widget<SongMapTransport>(find.byType(SongMapTransport)).stretched,
      isTrue,
    );
    expect(
      tester
          .widget<FilterChip>(find.byKey(const ValueKey('click-and-drums')))
          .onSelected,
      isNull,
    );
    expect(player.speed, closeTo(factor, 1e-12));

    await tester.tap(find.byKey(const ValueKey('speed')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '75%'));
    await settleAudio(tester);
    expect(player.speed, closeTo(factor * 0.75, 1e-12));
    Navigator.of(tester.element(find.byType(BottomSheet))).pop();
    await settleAudio(tester);

    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(player.clip?.start, const Duration(seconds: 10));
    expect(player.clip?.end, const Duration(seconds: 20));
    expect(player.speed, closeTo(factor * 0.75, 1e-12));

    await tapEdit(tester);
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    await tester.ensureVisible(find.text('Audition'));
    await tester.tap(find.text('Audition'));
    await settleAudio(tester);
    expect(player.speed, closeTo(factor, 1e-12));
    expect(player.position, const Duration(seconds: 9));
    await tester.pumpWidget(const SizedBox.shrink());
    await settleAudio(tester);

    await pump(tester, _entry(id: 'e2', songId: 'song-a', grid: grid));
    expect(find.text('80 BPM'), findsOneWidget);
    expect(find.byType(SongMapTempoBanner), findsNothing);
    expect(audio.players.values.single.speed, closeTo(factor, 1e-12));

    await tester.pumpWidget(const SizedBox.shrink());
    await settleAudio(tester);
    await pump(tester, _entry(songId: 'song-b', grid: grid));
    expect(find.byType(SongMapTempoBanner), findsOneWidget);
    expect(audio.players.values.single.speed, 1);
    await tester.tap(find.text('Keep'));
    await settleAudio(tester);
    expect(find.text('80 BPM'), findsOneWidget);
    expect(find.byType(SongMapTempoBanner), findsNothing);
    expect(audio.players.values.single.speed, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await settleAudio(tester);
    await pump(tester, _entry(id: 'e2', songId: 'song-b', grid: grid));
    expect(find.text('80 BPM'), findsOneWidget);
    expect(find.byType(SongMapTempoBanner), findsNothing);
  });

  testWidgets('Tempo grid menu keeps downbeat editing in the dialog', (
    tester,
  ) async {
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    expect(find.text('Tempo grid'), findsNothing);
    await openMore(tester, 'Tempo grid');
    await tester.tap(find.text('+10 ms'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settleAudio(tester);
    expect(repo.saved.single.grid!.offsetMs, 10);
    expect(repo.saved.single.regions, hasLength(2));
  });

  testWidgets('Tempo grid shows a whole BPM and keeps the stored fraction', (
    tester,
  ) async {
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120.25)));
    await openMore(tester, 'Tempo grid');
    expect(find.widgetWithText(TextField, '120'), findsOneWidget);
    await tester.tap(find.text('+10 ms'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await settleAudio(tester);
    expect(repo.saved.single.grid!.bpm, 120.25);
  });

  testWidgets('Click & drums is enabled with a fractional-BPM grid', (
    tester,
  ) async {
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120.5)));
    await tester.longPress(find.byKey(const ValueKey('play')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Click & drums'),
          )
          .onChanged,
      isNotNull,
    );
    expect(find.text('Needs a whole-number BPM grid'), findsNothing);
  });

  testWidgets('removing the grid saves null without losing regions', (
    tester,
  ) async {
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    await openMore(tester, 'Tempo grid');
    await tester.tap(find.widgetWithText(TextButton, 'Remove grid'));
    await settleAudio(tester);
    expect(repo.saved.single.grid, isNull);
    expect(repo.saved.single.regions, hasLength(2));
    await tapEdit(tester);
    expect(find.text('Snap to bar'), findsNothing);
  });

  testWidgets('an imported file without peaks gets a waveform, once', (
    tester,
  ) async {
    final pcm = ByteData(16000 * 2);
    for (var i = 0; i < 16000; i++) {
      pcm.setInt16(i * 2, i.isEven ? 16000 : -16000, Endian.little);
    }
    await pump(
      tester,
      _entry(),
      bytes: wavFromPcm16(pcm.buffer.asUint8List(), sampleRate: 16000),
    );
    expect(fetched, ['https://example.com/take.wav']);
    expect(repo.saved.single.peaks, isNotEmpty);
    expect(repo.saved.single.regions, hasLength(2));
  });

  testWidgets('a practised loop is logged with its name and passes', (
    tester,
  ) async {
    PracticeRegionsScreen.minLoggedMs = 0;
    addTearDown(() => PracticeRegionsScreen.minLoggedMs = 10000);
    await pump(tester, _entry());
    await selectRun(tester);
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    final player = audio.players.values.single;
    for (final ms in [15000, 1000, 15000, 500]) {
      player
        ..position = Duration(milliseconds: ms)
        ..emit();
      await settleAudio(tester);
    }
    // Shrinking the run ends this loop's session.
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    final logged = sessions.saved.single;
    expect(logged.regionName, 'Verse 2 → Chorus');
    expect(logged.loopReps, 2);
    expect(logged.songId, isNull); // inbox takes have no song
  });

  testWidgets('failed click decode leaves normal playback running', (
    tester,
  ) async {
    final previousDecode = PracticeRegionsScreen.decodePcm;
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => null;
    addTearDown(() => PracticeRegionsScreen.decodePcm = previousDecode);
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    final player = audio.players.values.single
      ..position = const Duration(seconds: 5)
      ..emit();
    await settleAudio(tester);
    await tester.longPress(find.byKey(const ValueKey('play')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Click & drums'));
    await settleAudio(tester);
    expect(player.playing, isTrue);
    expect(player.position, const Duration(seconds: 5));
    expect(engine.loads, isEmpty);
    expect(
      find.textContaining("This file can't play with the click"),
      findsOneWidget,
    );
  });

  testWidgets('turning click on while playing keeps playing', (tester) async {
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => Int16List(sampleRate * durationMs ~/ 1000);
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    final player = audio.players.values.single;
    expect(player.playing, isTrue);
    await tester.longPress(find.byKey(const ValueKey('play')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Click & drums'));
    await settleAudio(tester);
    expect(player.playing, isFalse); // the synced transport took over
    expect(engine.loads, hasLength(1));
    expect(engine.commands.last.kind, BackingKind.launch);
  });

  testWidgets('drums that cannot be prepared leave a song that plays alone', (
    tester,
  ) async {
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => Int16List(sampleRate * durationMs ~/ 1000);
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    await tester.tap(find.text('Click'));
    await settleAudio(tester);
    expect(engine.loads, hasLength(1));
    engine.loadError = StateError('full');
    await tester.tap(find.text('Drums'));
    await settleAudio(tester);
    expect(
      find.textContaining("Couldn't start click & drums."),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Play'));
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    expect(audio.players.values.single.playing, isTrue);
  });

  testWidgets('turning click on while stopped stays stopped', (tester) async {
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => Int16List(sampleRate * durationMs ~/ 1000);
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    await tester.longPress(find.byKey(const ValueKey('play')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(SwitchListTile, 'Click & drums'));
    await settleAudio(tester);
    expect(engine.loads, hasLength(1));
    expect(engine.commands, isEmpty);
  });

  testWidgets('click & drums mode loops a region on the bar grid', (
    tester,
  ) async {
    final decoded = <int>[];
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decoded.add(sampleRate);
          return Int16List(sampleRate * durationMs ~/ 1000);
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    expect(decoded, [22050]);
    decoded.clear();
    await tester.longPress(find.byKey(const ValueKey('play')));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, 'Click & drums');
    await tester.tap(toggle);
    await settleAudio(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(decoded, hasLength(1));
    expect(decoded.single, await engine.engineSampleRate());
    expect(fetched, ['https://example.com/take.wav']);
    expect(engine.loads.single.names, ['Song', 'Drums']);

    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(engine.commands, isEmpty); // selecting doesn't start playback
    await tester.ensureVisible(find.text('Play'));
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    final launch = engine.commands.single;
    expect(launch.kind, BackingKind.launch);
    expect((launch.fromBar, launch.bars, launch.loop), (5, 5, true));
  });

  testWidgets('Play works after the Loop switch failed', (tester) async {
    await pump(tester, _entry());
    final player = audio.players.values.single..refused.add('loopMode');
    await tester.tap(find.byKey(const ValueKey('loop')));
    await settleAudio(tester);
    expect(find.textContaining("Couldn't set the loop"), findsOneWidget);
    player.refused.clear();
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    expect(player.playing, isTrue);
  });

  Future<_FakeAudioPlayer> playWavLoop(WidgetTester tester) async {
    PracticeRegionsScreen.cutLoop = (_, start, end) async =>
        '/loops/${start}_$end.wav';
    addTearDown(() => PracticeRegionsScreen.cutLoop = loopWav);
    audioFileCache = (_, _) async => File('/loops/take.wav');
    await pump(tester, _entry());
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await settleAudio(tester);
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    final player = audio.players.values.single;
    expect(player.loadedUri, 'file:///loops/0_10000.wav');
    expect(player.playing, isTrue);
    return player;
  }

  testWidgets('a pad works when its loop cannot wait its turn', (tester) async {
    final player = await playWavLoop(tester);
    player.refused.add('queue');
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(player.loadedUri, 'file:///loops/10000_20000.wav');
    expect(player.playing, isTrue);
    await tester.tap(find.text('Pause'));
    await settleAudio(tester);
    expect(player.playing, isFalse);
  });

  testWidgets('Play loads the loop again after a switch that failed', (
    tester,
  ) async {
    final player = await playWavLoop(tester);
    player.refused.addAll(['queue', 'load']);
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(find.textContaining("Couldn't set the loop"), findsOneWidget);
    player.refused.clear();
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    expect(player.loadedUri, 'file:///loops/10000_20000.wav');
    expect(player.loopMode, LoopModeMessage.one);
    expect(player.playing, isTrue);
  });

  testWidgets('a pad tapped back works when the waiting loop stays', (
    tester,
  ) async {
    final player = await playWavLoop(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(find.text('Next: Chorus'), findsOneWidget);
    player.refused.add('unqueue');
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await settleAudio(tester);
    expect(find.text('Looping Verse 2'), findsOneWidget);
    expect(player.loadedUri, 'file:///loops/0_10000.wav');
    await tester.tap(find.text('Pause'));
    await settleAudio(tester);
    expect(player.playing, isFalse);
  });

  testWidgets('the next loop repeats when the last one stays in the list', (
    tester,
  ) async {
    final player = await playWavLoop(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    player
      ..refused.add('unqueue')
      ..currentIndex = 1
      ..emit();
    await settleAudio(tester);
    expect(player.loadedUri, 'file:///loops/10000_20000.wav');
    expect(player.loopMode, LoopModeMessage.one);
    expect(player.playing, isTrue);
    await tester.tap(find.byKey(const ValueKey('region-pad-verse')));
    await settleAudio(tester);
    expect(find.text('Next: Verse 2'), findsOneWidget);
  });

  testWidgets('the whole song comes back after a loop that did not load', (
    tester,
  ) async {
    final player = await playWavLoop(tester);
    player.refused.addAll(['queue', 'load']);
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    player.refused.clear();
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(player.loadedUri, 'file:///loops/take.wav');
    expect(player.loopMode, LoopModeMessage.off);
  });

  testWidgets('practice with click & drums is counted after a pad change', (
    tester,
  ) async {
    PracticeRegionsScreen.minLoggedMs = 0;
    addTearDown(() => PracticeRegionsScreen.minLoggedMs = 10000);
    PracticeRegionsScreen.decodePcm = (
      bytes, {
      required sampleRate,
      required durationMs,
    }) async => Int16List(sampleRate * durationMs ~/ 1000);
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    await tester.tap(find.byKey(const ValueKey('click-and-drums')));
    await settleAudio(tester);
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    for (final id in ['verse', 'chorus', 'verse']) {
      await tester.tap(find.byKey(ValueKey('region-pad-$id')));
      await settleAudio(tester);
    }
    // Off: what follows is not practice.
    await tester.tap(find.byKey(const ValueKey('click-and-drums')));
    await settleAudio(tester);
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(
      [for (final session in sessions.saved) session.regionName],
      ['Whole song', 'Verse 2', 'Chorus', 'Verse 2'],
    );
  });

  Future<_FakeAudioPlayer> audition(WidgetTester tester) async {
    await pump(tester, _entry());
    await tapEdit(tester);
    await tester.tap(find.byKey(const ValueKey('marker-handle-0')));
    await settleAudio(tester);
    await tester.ensureVisible(find.text('Audition'));
    await tester.tap(find.text('Audition'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Done'));
    await tester.tap(find.widgetWithText(FilledButton, 'Done'));
    await settleAudio(tester);
    final player = audio.players.values.single;
    expect(player.playing, isTrue);
    return player;
  }

  testWidgets('Play goes on after the end of an audition', (tester) async {
    final player = await audition(tester);
    await tester.tap(find.text('Pause'));
    await settleAudio(tester);
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    await tester.pump(const Duration(seconds: 2));
    await settleAudio(tester);
    expect(player.playing, isTrue);
  });

  testWidgets('a pad goes on after the end of an audition', (tester) async {
    final player = await audition(tester);
    await tapEdit(tester); // leaves Edit
    await tester.tap(find.byKey(const ValueKey('region-pad-chorus')));
    await settleAudio(tester);
    expect(player.playing, isTrue);
    await tester.pump(const Duration(seconds: 2));
    await settleAudio(tester);
    expect(player.playing, isTrue);
  });

  testWidgets('Analyze works after a failed try, asked only when needed', (
    tester,
  ) async {
    var decodes = 0;
    Int16List? decoded;
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decodes++;
          return decoded;
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    await pump(tester, _entry());
    for (var i = 1; i < 4; i++) {
      fixture.emitPosition(i * 1000);
      await settleAudio(tester);
    }
    expect(decodes, 1); // the zoom asks once, not on every frame
    await openMore(tester, 'Analyze song');
    await runAnalysis(tester);
    expect(find.text('Could not analyze this song.'), findsOneWidget);
    decoded = _clickTrack();
    await openMore(tester, 'Analyze song');
    await runAnalysis(tester);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('the recording is fetched again after a failed download', (
    tester,
  ) async {
    var decodes = 0;
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decodes++;
          return Int16List(sampleRate * durationMs ~/ 1000);
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    fixture._offline = true;
    await pump(tester, _entry(grid: const AudioGrid(bpm: 120)));
    await tester.tap(find.byKey(const ValueKey('click-and-drums')));
    await settleAudio(tester);
    expect(find.textContaining("Couldn't start click"), findsOneWidget);
    fixture._offline = false;
    await tester.tap(find.byKey(const ValueKey('click-and-drums')));
    await settleAudio(tester);
    expect(engine.loads, hasLength(1));
    expect(decodes, 1);
  });

  testWidgets('a recording that did not load can be loaded with Retry', (
    tester,
  ) async {
    var broken = true;
    audioFileCache = (_, _) async => null;
    JustAudioPlatform.instance = audio = _FakeJustAudio(
      refused: () => broken ? {'load'} : {},
    );
    await pump(tester, _entry());
    FilledButton play() =>
        tester.widget<FilledButton>(find.byKey(const ValueKey('play')));
    expect(play().onPressed, isNull);
    expect(find.textContaining("Couldn't load the audio."), findsOneWidget);

    broken = false;
    for (final player in audio.players.values) {
      player.refused.clear();
    }
    await tester.tap(find.text('Retry'));
    await settleAudio(tester);
    expect(find.text('Retry'), findsNothing);
    expect(play().onPressed, isNotNull);
  });

  testWidgets('Play asks again for a zoom wave that did not download', (
    tester,
  ) async {
    var decodes = 0;
    PracticeRegionsScreen.decodePcm =
        (bytes, {required sampleRate, required durationMs}) async {
          decodes++;
          return _clickTrack();
        };
    addTearDown(() => PracticeRegionsScreen.decodePcm = decodeSongPcm);
    fixture._offline = true;
    await pump(tester, _entry());
    fixture._offline = false;
    expect(decodes, 0);
    await tester.tap(find.text('Play'));
    await settleAudio(tester);
    expect(decodes, 1);
  });
}
