import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' show UserInfo;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/event_kit.dart';
import 'package:flowgroove/models/instrument.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/canonical_song_repository.dart';
import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/metronome_session.dart';
import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/models/midi_song.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/analytics_consent_provider.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/drum_practice_provider.dart';
import 'package:flowgroove/repositories/live_session_repository.dart';
import 'package:flowgroove/repositories/metronome_session_repository.dart';
import 'package:flowgroove/repositories/setlist_repository.dart';
import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flowgroove/services/audio/midi/drum_map.dart';
import 'package:flowgroove/services/audio/midi/drum_player.dart';
import 'package:flowgroove/providers/data/midi_song_provider.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/data/midi_song_practice_provider.dart';
import 'package:flowgroove/providers/haptics_provider.dart';
import 'package:flowgroove/providers/homework_provider.dart';
import 'package:flowgroove/providers/keep_screen_on_provider.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/providers/output_delay_provider.dart';
import 'package:flowgroove/providers/practice_stats_provider.dart';
import 'package:flowgroove/providers/theme_mode_provider.dart';
import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/services/band_function_service.dart';
import 'package:flowgroove/services/connectivity_service.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flowgroove/services/idea_recorder.dart';
import 'package:flowgroove/services/last_practice_context.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flowgroove/services/server_clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/metronome_test_runtime.dart';
import '../helpers/mocks.dart';
import '../helpers/mocks.mocks.dart';
import '../helpers/routed_test_harness.dart';

const kFixtureIds = {
  'band': 'band1',
  'song': 'song1',
  'setlist': 'setlist1',
  'rehearsal': 'reh1',
  'invite': 'INVITE1',
};

Future<void> setupRenderApiKeys() async {
  setupFirebaseCoreMocks();
  const channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
    StandardMessageCodec(),
  );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockDecodedMessageHandler<Object?>(channel, (message) async {
        final arguments =
            (message! as List<Object?>).first as Map<Object?, Object?>;
        if (arguments['functionName'] == 'createApiKey') {
          return [
            {'token': 'sk_7f3a91c2e4b8d6105a3c'},
          ];
        }
        if (arguments['functionName'] != 'listApiKeys') {
          throw StateError('Unexpected API key operation');
        }
        return [
          {
            'keys': [
              {
                'id': 'key1',
                'scope': 'read',
                'label': 'Test key',
                'prefix': 'sk_7f3a',
              },
            ],
          },
        ];
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(channel, null),
  );
  await Firebase.initializeApp();
}

Future<void> setupRenderTelegram() async {
  setupFirebaseCoreMocks();
  const channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
    StandardMessageCodec(),
  );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockDecodedMessageHandler<Object?>(channel, (message) async {
        final arguments =
            (message! as List<Object?>).first! as Map<Object?, Object?>;
        if (arguments['functionName'] != 'createTelegramLinkToken') {
          throw StateError('Unexpected Telegram operation');
        }
        return [
          {'token': 'token1'},
        ];
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(channel, null),
  );
  await Firebase.initializeApp();
}

/// The public invite callable answers with the band the spec shows.
Future<void> setupRenderBandInvite() async {
  setupFirebaseCoreMocks();
  const channel = BasicMessageChannel<Object?>(
    'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
    StandardMessageCodec(),
  );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockDecodedMessageHandler<Object?>(channel, (message) async {
        final arguments =
            (message! as List<Object?>).first! as Map<Object?, Object?>;
        if (arguments['functionName'] != 'getBandInviteInfo') {
          throw StateError('Unexpected invite operation');
        }
        return [
          {'bandId': 'band1', 'name': 'The Midnight Owls', 'memberCount': 4},
        ];
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(channel, null),
  );
  await Firebase.initializeApp();
}

class RenderLabRepository extends Mock implements FirestoreLabRepository {}

class RenderSongRepository extends Mock implements SongRepository {
  @override
  Future<List<Song>> getSongs(String uid) async => [
    MockDataHelper.createMockSong(id: 'song1', title: 'First Song'),
  ];
}

String fillRoute(String route) =>
    route.replaceAllMapped(RegExp(r'\{([^{}]+)\}'), (match) {
      return kFixtureIds[match[1]] ??
          (throw ArgumentError('no fixture for ${match[0]}'));
    });

/// Extra provider overrides for one key, applied after the shared ones (the
/// later override of a provider wins): the real screen, populated data.
SongLabEntry _drumEntry(String id, String title, {bool full = false}) =>
    SongLabEntry(
      id: id,
      songId: 'song1',
      type: LabEntryType.midi,
      title: title,
      authorId: 'user',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      midi: MidiPattern(
        name: title,
        bars: 1,
        beatsPerBar: 4,
        stepsPerBeat: 4,
        hits: [
          for (final (note, steps) in [
            (36, [0, 4]),
            (38, [2, 6]),
            (42, [0, 2, 4, 6]),
            if (full) (50, [4]),
            if (full) (49, [0]),
          ])
            for (final step in steps) MidiHit(step: step, note: note, vel: 90),
        ],
      ).toJson(),
    );

final _launchpadSong =
    MockDataHelper.createMockSong(
      id: 'song1',
      title: 'Wonderwall',
      artist: 'Oasis',
      bandId: 'band1',
    ).copyWith(
      sections: [
        Section(id: 'intro', name: 'Intro', duration: 4),
        Section(id: 'verse', name: 'Verse', duration: 16),
        Section(id: 'chorus', name: 'Chorus', duration: 16),
        Section(id: 'bridge', name: 'Bridge', duration: 8),
      ],
    );

final _launchpadEntry = SongLabEntry(
  id: 'midi',
  songId: 'song1',
  bandId: 'band1',
  type: LabEntryType.midi,
  title: 'Backing',
  authorId: 'user',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  midiSong: const MidiSongMeta(
    fileUrl: 'backing.mid',
    ppq: 480,
    initialBpm: 120,
    tracks: [],
  ),
);

class _LaunchpadMetronome extends MetronomeNotifier {
  @override
  MetronomeState build() => MetronomeState.initial().copyWith(
    bpm: 120,
    loadedSong: _launchpadSong,
    sourceBandId: 'band1',
  );
}

/// Section pads without the audio engine: the transport only reports state.
class _LaunchpadTransport extends BackingTransportNotifier {
  @override
  BackingTransportState build() => const BackingTransportState(
    spans: [
      SectionSpan(sectionId: 'intro', startBar: 0, bars: 4),
      SectionSpan(sectionId: 'verse', startBar: 4, bars: 16),
      SectionSpan(sectionId: 'chorus', startBar: 20, bars: 16),
      SectionSpan(sectionId: 'bridge', startBar: 36, bars: 8),
    ],
    playingId: 'chorus',
  );

  @override
  Future<void> attach(SongLabEntry entry, List<Section> sections) async {}
}

SongLabEntry _recording(
  String id,
  String? title,
  DateTime at, {
  String? body,
  List<AudioMarker> notes = const [],
}) => SongLabEntry(
  id: id,
  songId: ideaInboxSongId,
  type: LabEntryType.recording,
  title: title,
  body: body,
  notes: notes,
  attachmentIds: const ['https://example.com/take.aac'],
  authorId: 'test-user-id',
  createdAt: at,
  updatedAt: at,
);

final _weekend = Rehearsal(
  id: 'reh1',
  bandId: 'band1',
  createdBy: 'test-user-id',
  title: 'Weekend rehearsal',
  location: 'The Practice Room',
  notes: 'Bring your ideas for the new setlist.',
  responseDeadline: DateTime(2026, 7, 3, 18),
  requiredMemberUids: const ['test-user-id', 'alex', 'sam'],
  candidateSlots: [
    CandidateSlot(
      id: 's1',
      startTime: DateTime(2026, 7, 4, 19),
      endTime: DateTime(2026, 7, 4, 21),
    ),
    CandidateSlot(
      id: 's2',
      startTime: DateTime(2026, 7, 5, 18),
      endTime: DateTime(2026, 7, 5, 20),
    ),
  ],
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

List<Object> _rehearsalOverrides(
  Rehearsal rehearsal,
  List<BandMember> members, {
  Map<String, RehearsalVote> votes = const {},
  List<Setlist> setlists = const [],
}) {
  final user = MockUser();
  when(user.uid).thenReturn('test-user-id');
  final key = ('band1', rehearsal.id);
  return [
    currentUserProvider.overrideWith((ref) => AsyncValue.data(user)),
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockBand(
          id: 'band1',
          name: 'Test Band',
        ).copyWith(members: members),
      ]),
    ),
    bandSetlistsProvider('band1').overrideWith((ref) => Stream.value(setlists)),
    rehearsalProvider(key).overrideWith((ref) => Stream.value(rehearsal)),
    rehearsalVotesProvider(key).overrideWith((ref) => Stream.value(votes)),
  ];
}

final _thursdayRehearsal = Rehearsal(
  id: 'reh1',
  bandId: 'band1',
  createdBy: 'test-user-id',
  title: 'Thursday rehearsal',
  notes: 'Work on transitions between songs.',
  requiredMemberUids: const ['alex'],
  optionalMemberUids: const ['sam'],
  setlistId: 'autumn',
  candidateSlots: [
    CandidateSlot(
      id: 's1',
      startTime: DateTime(2026, 11, 19, 19),
      endTime: DateTime(2026, 11, 19, 21),
    ),
    CandidateSlot(
      id: 's2',
      startTime: DateTime(2026, 11, 21, 14),
      endTime: DateTime(2026, 11, 21, 16),
    ),
  ],
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

final _rehearsalMembers = [
  BandMember(
    uid: 'test-user-id',
    role: BandMember.roleAdmin,
    displayName: 'Riley',
  ),
  BandMember(uid: 'alex', role: BandMember.roleEditor, displayName: 'Alex'),
  BandMember(uid: 'sam', role: BandMember.roleEditor, displayName: 'Sam'),
];

/// A drum player that makes no sound and never reaches the audio plugin.
class _SilentDrumPlayer implements DrumPlayer {
  @override
  bool get playing => false;

  @override
  Stream<int> get stepStream => const Stream.empty();

  @override
  Future<void> load(MidiPattern p, double bpm) async {}

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  @override
  void setLaneGain(DrumLane lane, double gain) {}

  @override
  Future<void> dispose() async {}
}

List<Object> _profileOverrides() {
  final user = MockUser();
  when(user.uid).thenReturn('test-user-id');
  when(user.email).thenReturn('riley@example.com');
  return [
    currentUserProvider.overrideWith((ref) => AsyncValue.data(user)),
    appUserProvider.overrideWith(
      () => TestAppUserNotifier(
        MockDataHelper.createMockAppUser(
          displayName: 'Riley Lane',
          email: 'riley@example.com',
          bandIds: ['band1'],
        ).copyWith(musicRoles: const ['guitarist', 'vocalist']),
      ),
    ),
  ];
}

List<Object> _pasteListLibrary() => [
  songsProvider.overrideWith(
    (ref) => Stream.value([
      MockDataHelper.createMockSong(
        id: 'song1',
        title: 'White Christmas',
        artist: 'Kelly Clarkson',
      ),
    ]),
  ),
];

const _liveNow = BandLiveSession(
  sessionId: 'jam-live',
  bandId: 'band1',
  bandName: 'FlowGroove',
  setlistId: 'setlist1',
  setlistName: 'Jam night',
  hostName: 'Keys',
  isHost: false,
);

/// A tuning of the user's own.
const kRenderOwnTuning = Tuning(
  id: 'mine',
  name: 'My Open G',
  notes: ['D2', 'G2', 'D3', 'G3', 'B3', 'D4'],
);

/// The gig of the event kit pages.
final kRenderFriday = Setlist(
  id: 'setlist1',
  bandId: 'band1',
  name: 'Friday Night',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  eventKit: const EventKit(
    stage: {
      'back-center': [StagePlacement(kind: 'equipment', label: 'Drums')],
      'mid-left': [StagePlacement(kind: 'member', label: 'Alex', icon: '🎸')],
      'mid-right': [StagePlacement(kind: 'member', label: 'Sam', icon: '🎸')],
      'front-center': [
        StagePlacement(kind: 'member', label: 'Maya', icon: '🎤'),
      ],
    },
    people: [
      EventPerson(
        id: 'jordan',
        name: 'Jordan Lee',
        role: 'sound_engineer',
        access: {
          'eventInfo': 'view',
          'runningOrder': 'view',
          'stage': 'edit',
          'rider': 'view',
        },
      ),
      EventPerson(id: 'taylor', name: 'Taylor Reed', role: 'photographer'),
    ],
    rider: [
      RiderItem(label: 'Vocal microphones', qty: 3),
      RiderItem(label: 'XLR cables', qty: 4),
    ],
  ),
);

/// A band editor on the event kit page, and what the server answers.
List<Object> _eventKitEditor() {
  final user = MockUser();
  when(user.uid).thenReturn('test-user-id');
  return [
    currentUserProvider.overrideWithValue(AsyncData(user)),
    canEditBandProvider('band1').overrideWith((ref) => true),
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        _frameBand('band1', 'Test Band', people: ['Maya Lee']),
      ]),
    ),
    bandSongsProvider('band1').overrideWith(
      (ref) => Stream.value([
        for (final (id, title, artist) in [
          ('w', 'Wonderwall', 'Oasis'),
          ('v', 'Valerie', 'Amy Winehouse'),
          ('s', 'Seven Nation Army', 'The White Stripes'),
        ])
          MockDataHelper.createMockSong(id: id, title: title, artist: artist),
      ]),
    ),
    eventShareServiceProvider.overrideWithValue(
      EventShareService(
        invoker: (name, _) async => name == 'createEventShare'
            ? {'token': 'Xk29fQ7bLm4RwZ8nTc5VhY3s'}
            : {
                'suggestionCandidates': [
                  {'id': 'w'},
                  {'id': 'v'},
                ],
              },
      ),
    ),
  ];
}

/// The clock of the live follower pages, moved only by their openers.
int renderLiveNow = 0;

/// Longer than a host may be silent.
const kRenderHostLost = Duration(minutes: 3, seconds: 1);

const _liveSections = [
  ('i', 'Intro', 4, '[Am] [F]'),
  ('v', 'Verse', 8, '[C]Streetlights on the [G]avenue'),
  (
    'c',
    'Chorus',
    8,
    '[Am]Hold on [F]to the sound [C]we [G]made\n'
        '[Am]Every night [F]a new [C]parade\n'
        '[Am]Turn it up [F]and let [C]it play[G]\n'
        '[F]We were [G]born [C]for yesterday',
  ),
  (
    'v2',
    'Verse 2',
    8,
    '[C]Streetlights [G]on the avenue\n[Am]Waiting for [F]the night to start',
  ),
  ('c2', 'Chorus', 8, '[Am]Hold on [F]to the sound [C]we [G]made'),
  ('o', 'Outro', 4, '[Am] [F]'),
];

/// About the band, seen by its admin, with one more member.
List<Object> _aboutBand(String member, String role) => [
  bandsProvider.overrideWith(
    (ref) => Stream.value([
      _frameBand(
        'band1',
        'The Groove Machine',
        people: ['Test User', member],
        roles: ['admin', role],
      ),
    ]),
  ),
];

/// The follower page in bar 17 of a song, or of a jam. The clock answers in
/// [roundTrip] ms, or not at all when that is null; the opener moves it on by
/// [later].
List<Object> _live({
  bool jam = false,
  int? roundTrip = 0,
  bool offline = false,
  bool hostGone = false,
  bool host = false,
  Duration later = Duration.zero,
}) {
  final runtime = MetronomeTestRuntime();
  addTearDown(runtime.dispose);
  if (jam) {
    SharedPreferences.setMockInitialValues({
      'live_jam_role': host ? 'Keys' : 'Drums',
    });
  }
  const start = 1000000;
  final bpm = jam ? 96.0 : 120.0;
  // Eight samples of the clock and the opener's jump still come.
  renderLiveNow =
      start +
      (66 * 60000 / bpm).ceil() +
      100 -
      8 * (roundTrip ?? 0) -
      later.inMilliseconds;
  final spans = <SectionSpan>[];
  for (final (id, _, bars, _) in _liveSections) {
    spans.add(
      SectionSpan(
        sectionId: id,
        startBar: spans.isEmpty ? 0 : spans.last.startBar + spans.last.bars,
        bars: bars,
      ),
    );
  }
  final user = MockUser();
  when(user.uid).thenReturn('test-user-id');
  final auth = MockFirebaseAuth();
  when(auth.currentUser).thenReturn(user);
  return [
    ...runtime.overrides,
    metronomeProvider.overrideWith(MetronomeNotifier.new),
    firebaseAuthProvider.overrideWith((ref) => auth),
    offlineProvider.overrideWith((ref) => offline),
    liveSessionRepositoryProvider.overrideWithValue(_RenderLiveRepository()),
    livePlayersProvider('s1').overrideWith(
      (ref) => Stream.value([
        const LivePlayer(uid: 'p1', name: 'Newcomer', role: 'Vocals'),
        LivePlayer(
          uid: host ? 'p2' : 'test-user-id',
          name: 'Drummer',
          role: 'Drums',
        ),
      ]),
    ),
    serverClockProvider.overrideWithValue(
      ServerClock(
        fetchServerMs: () async {
          if (roundTrip == null) throw StateError('no answer');
          renderLiveNow += roundTrip ~/ 2;
          final server = renderLiveNow;
          renderLiveNow += roundTrip - roundTrip ~/ 2;
          return server;
        },
        now: () => renderLiveNow,
      ),
    ),
    liveSessionProvider('s1').overrideWith(
      (ref) => Stream.value(
        LiveSession(
          id: 's1',
          hostUid: host ? 'test-user-id' : 'host',
          hostName: 'Organizer',
          hostRole: jam ? 'Keys' : '',
          status: 'live',
          heartbeatMs: hostGone
              ? renderLiveNow - LiveSession.staleAfter.inMilliseconds - 1
              : renderLiveNow,
          song: LiveSong(
            title: jam ? '' : 'Hold On',
            artist: '',
            bpm: bpm,
            beatsPerBar: 4,
            sections: [
              if (!jam)
                for (final (id, name, _, chart) in _liveSections)
                  Section(id: id, name: name, chordChart: chart),
            ],
            spans: jam ? const [] : spans,
          ),
          transport: LiveTransport(
            playing: true,
            bpm: bpm,
            beatsPerBar: 4,
            anchorBar: 0,
            anchorServerMs: start,
            playingId: jam ? null : 'c',
          ),
        ),
      ),
    ),
  ];
}

class _RenderLiveRepository extends Fake implements LiveSessionRepository {
  @override
  Future<void> setPlayer(
    String id, {
    required String uid,
    required String name,
    required String role,
  }) async {}

  @override
  Future<void> removePlayer(String id, String uid) async {}
}

/// The save banner in one of its two states.
class _RenderSaves extends Saves {
  _RenderSaves(this._state);

  final SavesState _state;

  @override
  SavesState build() => _state;

  @override
  bool canRetry(UnsavedText item) => true;
}

class _RefusingSetlistRepository extends Fake implements SetlistRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('refused: ${invocation.memberName}');
}

/// The tuner in one drawn state.
class _TunerIn extends TunerNotifier {
  _TunerIn(this._state);

  final TunerState _state;

  @override
  TunerState build() => _state;

  @override
  Future<void> stopAll() async {}
}

/// What the click of the Sound delay sheet plays on; an opener makes it tick.
late FakeMetronomePlaybackClient renderDelayClick;

/// The Sound delay sheet with wireless headphones on.
List<Object> _soundDelay({int ms = 0, bool isWeb = false}) {
  renderDelayClick = FakeMetronomePlaybackClient();
  return [
    metronomePlaybackClientProvider.overrideWithValue(renderDelayClick),
    outputDelayProvider.overrideWith(
      () => _RenderOutputDelay(ms, isWeb: isWeb),
    ),
  ];
}

class _RenderOutputDelay extends OutputDelayNotifier {
  _RenderOutputDelay(this._ms, {required super.isWeb});

  final int _ms;

  @override
  OutputDelay build() => (
    output: (
      route: AudioRoute.bluetooth,
      name: isWeb ? '' : 'Travel Headphones',
    ),
    delayMs: _ms,
  );
}

class _PlayingMetronome extends MetronomeNotifier {
  @override
  MetronomeState build() => MetronomeState.initial().copyWith(isPlaying: true);
}

final Map<String, List<Object> Function()> kKeyOverrides = {
  'delay_sheet': _soundDelay,
  'delay_sheet_testing': _soundDelay,
  'delay_sheet_done': _soundDelay,
  'delay_sheet_click': () => _soundDelay(ms: 240),
  'delay_sheet_busy': () => [
    ..._soundDelay(ms: 240),
    metronomeProvider.overrideWith(_PlayingMetronome.new),
  ],
  'delay_sheet_web': () => _soundDelay(isWeb: true),
  'live_follow': _live,
  'live_follow_jam': () => _live(jam: true),
  'live_follow_jam_light': () => _live(jam: true),
  'live_follow_nearly': () => _live(roundTrip: 120),
  'live_follow_out': () => _live(roundTrip: null),
  'live_follow_reconnecting': () => _live(offline: true),
  'live_follow_host_offline': () => _live(later: kRenderHostLost),
  'live_follow_host_offline_stopped': () => _live(hostGone: true),
  'live_follow_jam_reconnecting': () => _live(jam: true, offline: true),
  'live_follow_jam_host_offline': () =>
      _live(jam: true, later: kRenderHostLost),
  'songs_list_waiting': () => [
    ...kKeyOverrides['songs_list']!(),
    savesProvider.overrideWith(
      () => _RenderSaves(const SavesState(waiting: {'save1'})),
    ),
  ],
  'songs_list_not_saved': () => [
    ...kKeyOverrides['songs_list']!(),
    savesProvider.overrideWith(
      () => _RenderSaves(
        const SavesState(
          refused: [
            UnsavedText(
              id: 'save1',
              what: 'Event kit "Friday Night"',
              text: 'Drums',
            ),
          ],
        ),
      ),
    ),
  ],
  'event_kit_editor_new_link': _eventKitEditor,
  'event_kit_editor_not_saved': () => [
    ..._eventKitEditor(),
    setlistRepositoryProvider.overrideWithValue(_RefusingSetlistRepository()),
  ],
  'tuner_microphone_stopped': () => [
    tunerProvider.overrideWith(
      () => _TunerIn(
        const TunerState(
          errorMessage: 'The microphone stopped. Tap Listen to try again.',
        ),
      ),
    ),
  ],
  'tuner_manual': () => [
    tunerProvider.overrideWith(
      () => _TunerIn(
        const TunerState(
          detectionMode: DetectionMode.manual,
          manualTargetStringIndex: 0,
          selectedTuning: Tuning(
            id: 'standard',
            name: 'Standard',
            notes: ['E2', 'A2', 'D3', 'G3', 'B3', 'E4'],
          ),
        ),
      ),
    ),
  ],
  'create_setlist_start_time': () => kKeyOverrides['create_setlist']!(),
  'create_setlist_no_date': () => kKeyOverrides['create_setlist']!(),
  'rehearsal_detail_cancelled': () => _rehearsalOverrides(
    Rehearsal(
      id: _weekend.id,
      bandId: _weekend.bandId,
      createdBy: _weekend.createdBy,
      title: _weekend.title,
      location: _weekend.location,
      notes: _weekend.notes,
      status: Rehearsal.statusCancelled,
      requiredMemberUids: _weekend.requiredMemberUids,
      candidateSlots: _weekend.candidateSlots,
      createdAt: _weekend.createdAt,
      updatedAt: _weekend.updatedAt,
    ),
    _rehearsalMembers,
  ),
  // The frame shows a practised week: 1h 24m over 5 sessions, a 3-day streak.
  'home': () => [
    practiceStatsProvider.overrideWith(
      (ref) async => const PracticeStats(
        totalSecondsThisWeek: 5100,
        sessionCountThisWeek: 5,
        streakDays: 3,
        dailySeconds: [600, 1000, 0, 1500, 800, 0, 1200],
        perSongSeconds: {},
      ),
    ),
  ],
  // Someone in the band hosts "Jam night" live: Live now leads Home.
  'home_live_now': () => [
    ...kKeyOverrides['home']!(),
    myLiveSessionsProvider.overrideWith((ref) async => [_liveNow]),
  ],
  // The Songs tab behind the paste sheets; one pasted line is already in the
  // library, so its review row carries no NEW tag.
  'paste_list_input': _pasteListLibrary,
  'paste_list_review': _pasteListLibrary,
  // The frame's list has a song without a tempo ('-- BPM').
  'songs_list': () => [
    songsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockSong(
          id: 'song1',
          title: 'First Song',
          originalKey: 'F#m',
          ourKey: 'F#m',
          originalBPM: 87,
          ourBPM: 87,
        ),
        MockDataHelper.createMockSong(
          id: 'song2',
          title: 'Second Song',
          originalKey: 'Eb',
          ourKey: 'Eb',
        ),
      ]),
    ),
  ],
  // The frames' bands: names, descriptions and member counts as drawn.
  'my_bands': () => [
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        _frameBand(
          'band1',
          'Midnight Echoes',
          description: 'Indie rock and late-night grooves',
          people: ['Alex Morgan', 'Sam Rivera', 'Jamie Chen', 'Taylor Brooks'],
        ),
        _frameBand(
          'band2',
          'The River Rats',
          description: 'Blues, soul and good company',
          people: [
            'Alex Morgan',
            'Sam Rivera',
            'Jamie Chen',
            'Taylor Brooks',
            'Riley Lane',
          ],
        ),
        _frameBand(
          'band3',
          'Sunday Sessions',
          description: 'Acoustic covers and originals',
          people: ['Alex Morgan', 'Sam Rivera', 'Jamie Chen'],
        ),
      ]),
    ),
  ],
  'band_members': () => [
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        _frameBand(
          'band1',
          'The Vinyls',
          people: ['Alex Morgan', 'Sam Rivera', 'Jamie Chen', 'Taylor Brooks'],
          roles: ['admin', 'editor', 'editor', 'viewer'],
        ),
      ]),
    ),
  ],
  'live_share_sheet': _live,
  'live_share_sheet_jam': () => _live(jam: true, host: true),
  'live_share_sheet_jam_light': () => _live(jam: true, host: true),
  'band_about_sheet_l519': () => _aboutBand('Marcus Reed', 'admin'),
  'band_about_remove_member': () => _aboutBand('Sarah Jenkins', 'editor'),
  'band_about': () => [
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        _frameBand(
          'band1',
          'The Midnight Groove',
          description: 'A group of friends playing soulful covers and original songs together.',
          people: ['Alex Morgan', 'Sam Taylor', 'Jamie Lee'],
          roles: ['admin', 'editor', 'viewer'],
          invite: 'GROOVE',
          created: DateTime(2024, 3, 12),
        ),
      ]),
    ),
  ],
  'song_page': () => [
    songsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockSong(
          id: 'song1',
          title: 'Wonderwall',
          artist: 'Oasis',
          originalKey: 'F#m',
          ourKey: 'F#m',
          originalBPM: 87,
          ourBPM: 87,
        ).copyWith(
          sections: [
            Section(
              id: 'verse',
              name: 'Verse 1',
              chordChart:
                  '[F#m]Morning on the quiet [A]river\n'
                  '[E]And the paper boats are [B]turning slow',
            ),
            Section(
              id: 'chorus',
              name: 'Chorus',
              chordChart:
                  '[D]Over the [F#m]hills the lanterns [A]glow\n'
                  '[E]row me home',
            ),
          ],
        ),
      ]),
    ),
  ],
  'song_lab': () => [
    songsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockSong(
          id: 'song1',
          title: 'City Lights – Live at the Harbour',
          artist: 'The Glass Birds',
        ),
      ]),
    ),
    labEntriesProvider(('song1', null)).overrideWith(
      (ref) => Stream.value([
        SongLabEntry(
          id: 'note1',
          songId: 'song1',
          type: LabEntryType.note,
          title: 'Imported notes',
          body:
              'The live version is the reference recording. Build into the '
              'final chorus.',
          authorId: 'test-user-id',
          createdAt: DateTime(2026, 11, 18),
          updatedAt: DateTime(2026, 11, 18),
        ),
      ]),
    ),
  ],
  'song_duplicates': () => [
    songsProvider.overrideWith(
      (ref) => Stream.value([
        for (final (id, title, artist, linked) in [
          ('w1', 'Wonderwall', 'Oasis', false),
          ('w2', 'Wonderwall', 'Oasis', true),
          ('w3', 'Wonder Wall', 'Oasis', false),
          ('v1', 'Valerie', 'Amy Winehouse', false),
          ('v2', 'Valerie', 'Amy Winehouse', true),
          ('s1', 'Seven Nation Army', 'The White Stripes', false),
          ('s2', 'Seven Nation Army', 'White Stripes', false),
        ])
          MockDataHelper.createMockSong(
            id: id,
            title: title,
            artist: artist,
          ).copyWith(canonicalSongId: linked ? 'canon-$id' : null),
      ]),
    ),
  ],
  'rehearsal_detail': () => _rehearsalOverrides(
    _weekend,
    _rehearsalMembers,
    votes: {
      'test-user-id': RehearsalVote(
        uid: 'test-user-id',
        updatedAt: DateTime(2026),
        answers: const {'s1': 'can', 's2': 'maybe'},
      ),
      'alex': RehearsalVote(
        uid: 'alex',
        updatedAt: DateTime(2026),
        answers: const {'s1': 'can', 's2': 'cant'},
        comment: 'Could we start an hour later?',
      ),
    },
  ),
  // A new rehearsal: the edit frame's band and its last rehearsal, which
  // "Same as last time" offers to repeat (UX audit P1-7).
  'rehearsal_new': () => [
    ...kKeyOverrides['rehearsal_edit']!(),
    bandRehearsalsProvider('band1')
        .overrideWith((ref) => Stream.value([_thursdayRehearsal])),
  ],
  'rehearsal_edit': () => _rehearsalOverrides(
    _thursdayRehearsal,
    [
      ..._rehearsalMembers.take(1),
      BandMember(uid: 'alex', role: BandMember.roleEditor, displayName: 'Alex'),
      BandMember(uid: 'sam', role: BandMember.roleEditor, displayName: 'Sam'),
      BandMember(
        uid: 'jordan',
        role: BandMember.roleEditor,
        displayName: 'Jordan',
      ),
    ],
    setlists: [
      MockDataHelper.createMockSetlist(
        id: 'autumn',
        bandId: 'band1',
        name: 'Autumn set',
        songIds: const [],
      ),
    ],
  ),
  // The second song plays in another key and tempo at this gig (UX audit
  // P1-4): its row shows the gig values and the override dot.
  'setlist_view': () => [
    setlistsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockSetlist(
          id: 'setlist1',
          bandId: 'band1',
          name: 'Gig Setlist',
          songIds: const ['song1', 'song2', 'song3'],
        ).copyWith(
          items: const [
            SetlistItem(id: 'i1', songId: 'song1'),
            SetlistItem(
              id: 'i2',
              songId: 'song2',
              keyOverride: 'E',
              bpmOverride: 120,
            ),
            SetlistItem(id: 'i3', songId: 'song3'),
          ],
        ),
      ]),
    ),
  ],
  // The band setlist page shows the requests inbox: a band with none shows nothing.
  'band_setlist_view': () => [
    setlistSuggestionsProvider(('band1', 'setlist1'))
        .overrideWith((ref) => Stream.value(const [])),
  ],
  'band_setlist_view_live': () => [
    ...kKeyOverrides['band_setlist_view']!(),
    myLiveSessionsProvider.overrideWith((ref) async => [_liveNow]),
  ],
  'profile': _profileOverrides,
  // The band picker offers the bands the user can write to.
  'song_card_actions_sheet_l209': () => [
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        for (final (id, name, others, role) in [
          ('band1', 'FlowGroove', 3, 'admin'),
          ('band2', 'The Weekend Set', 3, 'editor'),
          ('band3', 'Sunday Jam', 1, 'admin'),
          ('band4', 'Cover Crew', 0, 'admin'),
        ])
          MockDataHelper.createMockBand(
            id: id,
            name: name,
            members: [
              BandMember(uid: 'test-user-id', role: role),
              for (var i = 0; i < others; i++)
                BandMember(uid: '$id-m$i', role: 'viewer'),
            ],
          ),
      ]),
    ),
  ],
  // The photo sheet of a Telegram- and Google-linked user whose photo is an upload.
  'profile_currently_using': () {
    final user = MockUser();
    when(user.uid).thenReturn('test-user-id');
    when(user.email).thenReturn('riley@example.com');
    when(user.providerData).thenReturn([_GoogleInfo()]);
    final auth = MockFirebaseAuth();
    when(auth.currentUser).thenReturn(user);
    return [
      ..._profileOverrides(),
      firebaseAuthProvider.overrideWith((ref) => auth),
      userDocProvider.overrideWith(
        (ref) => Stream.value({
          'photoURL': 'https://example.com/riley.jpg',
          'photoSource': 'upload',
          'telegramId': 'tg1',
        }),
      ),
    ];
  },
  // Nothing to continue: the drawn page has no "Continue" card.
  'practice_unreadable': () => [
    for (final override in kKeyOverrides['practice']!())
      if ((override as dynamic).origin != lastPracticeContextProvider) override,
    lastPracticeContextProvider.overrideWith((ref) async => null),
    metronomeSessionRepositoryProvider.overrideWithValue(
      MetronomeSessionRepository()..unreadableCount = 2,
    ),
  ],
  'practice': () => [
    lastPracticeContextProvider.overrideWith(
      (ref) async => LastPracticeContext(
        songId: 'w',
        title: 'Wonderwall',
        bpm: 87,
        updatedAt: DateTime(2026, 1, 15),
      ),
    ),
    songsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockSong(id: 'w', title: 'Wonderwall'),
        MockDataHelper.createMockSong(id: 'v', title: 'Valerie'),
      ]),
    ),
    practiceStatsProvider.overrideWith(
      (ref) async => const PracticeStats(
        totalSecondsThisWeek: 5100,
        sessionCountThisWeek: 5,
        streakDays: 3,
        dailySeconds: [0, 600, 0, 1200, 600, 1500, 1200],
        perSongSeconds: {'w': 2400, 'v': 1680, '': 1020},
      ),
    ),
    practiceSessionsProvider.overrideWith(
      (ref) async => [
        MetronomeSession(
          id: 's1',
          // The screen groups by the real clock, not the pinned render clock.
          startedAt: DateTime.now(),
          startBpm: 87,
          songId: 'w',
          songTitle: 'Wonderwall',
          regionName: 'Chorus',
          elapsedSeconds: 1200,
          loopReps: 4,
        ),
      ],
    ),
    // The spec shows the list while it loads.
    myHomeworkProvider.overrideWith(
      (ref) => Completer<List<HomeworkItem>>().future,
    ),
  ],
  'recorder': () => [
    // Record is offered to someone who is signed in.
    ..._profileOverrides(),
    firebaseAuthProvider.overrideWith((ref) {
      final user = MockUser();
      when(user.uid).thenReturn('test-user-id');
      final auth = MockFirebaseAuth();
      when(auth.currentUser).thenReturn(user);
      return auth;
    }),
    labEntriesProvider((ideaInboxSongId, null)).overrideWith(
      (ref) => Stream.value([
        _recording(
          'r1',
          'Chorus idea',
          DateTime(2026, 11, 16),
          notes: [
            (ms: 42000, text: 'Good chorus entry'),
            (ms: 75000, text: 'Tempo drops'),
          ],
        ),
        _recording('r2', null, DateTime(2026, 11, 12), body: 'Guitar riff'),
        _recording(
          'r3',
          'Verse melody',
          DateTime(2026, 11, 8),
          notes: [(ms: 1000, text: 'Hum')],
        ),
      ]),
    ),
  ],
  'metronome_launchpad': () {
    final user = MockUser();
    when(user.uid).thenReturn('test-user-id');
    return [
      metronomeProvider.overrideWith(_LaunchpadMetronome.new),
      backingTransportProvider.overrideWith(_LaunchpadTransport.new),
      authStateProvider.overrideWith((ref) => Stream.value(user)),
      labEntriesProvider(('song1', 'band1'))
          .overrideWith((ref) => Stream.value([_launchpadEntry])),
      midiSongProvider(_launchpadEntry).overrideWith(
        (ref) async => const MidiSongData(
          ppq: 480,
          tempos: [],
          timeSigs: [],
          tracks: [
            MidiTrackData(
              index: 0,
              name: 'Drum kit',
              channel: 9,
              program: 0,
              notes: [MidiNote(tick: 0, dur: 480, pitch: 36, vel: 100)],
            ),
            MidiTrackData(
              index: 1,
              name: 'Bass',
              channel: 0,
              program: 33,
              notes: [MidiNote(tick: 0, dur: 30720, pitch: 40, vel: 100)],
            ),
          ],
        ),
      ),
    ];
  },
  'join_band': () {
    final user = MockUser();
    when(user.uid).thenReturn('test-user-id');
    return [currentUserProvider.overrideWith((ref) => AsyncValue.data(user))];
  },
  'home_rehearsals': () => [
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        for (final (i, name) in [
          'FlowGroove',
          'The Neon Skyline',
          'Midnight Canvas',
          'Solar Flare',
          'Paper Planes Quartet',
        ].indexed)
          MockDataHelper.createMockBand(id: 'band$i', name: name),
      ]),
    ),
  ],
  'event_kit_editor_sheet_l181': () => [
    bandsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockBand(id: 'band1', name: 'Test Band').copyWith(
          members: [
            BandMember(
              uid: 'dana',
              role: BandMember.roleAdmin,
              displayName: 'Dana Rivera',
              musicRoles: const ['guitarist', 'vocalist'],
            ),
            BandMember(
              uid: 'marcus',
              role: BandMember.roleEditor,
              displayName: 'Marcus Lee',
              musicRoles: const ['bassist', 'backing_vocalist'],
            ),
            BandMember(
              uid: 'priya',
              role: BandMember.roleEditor,
              displayName: 'Priya Nair',
              musicRoles: const ['keyboardist', 'backing_vocalist'],
            ),
          ],
        ),
      ]),
    ),
  ],
  'drum_grid_editor': () => [
    drumPlayerProvider.overrideWith((ref) => _SilentDrumPlayer()),
    labEntriesProvider(('song1', null)).overrideWith(
      (ref) => Stream.value([_drumEntry('groove', 'Groove A', full: true)]),
    ),
  ],
  'drum_practice_panel': () => [
    drumPlayerProvider.overrideWith((ref) => _SilentDrumPlayer()),
    labEntriesProvider(('song1', 'band1')).overrideWith(
      (ref) => Stream.value([
        _drumEntry('d1', 'Warmup Riff'),
        _drumEntry('d2', 'Power Ballad'),
      ]),
    ),
  ],
  'create_setlist': () => [
    songsProvider.overrideWith(
      (ref) => Stream.value([
        MockDataHelper.createMockSong(
          id: 'w',
          title: 'Wonderwall',
          artist: 'Oasis',
          originalKey: 'F#m',
          ourKey: 'F#m',
          originalBPM: 87,
          ourBPM: 87,
        ),
        MockDataHelper.createMockSong(
          id: 's',
          title: 'Seven Nation Army',
          artist: 'The White Stripes',
          originalKey: 'Em',
          ourKey: 'Em',
          originalBPM: 124,
          ourBPM: 124,
        ),
        MockDataHelper.createMockSong(
          id: 'v',
          title: 'Valerie',
          artist: 'Amy Winehouse',
          originalKey: 'Eb',
          ourKey: 'Eb',
          originalBPM: 106,
          ourBPM: 106,
        ),
      ]),
    ),
  ],
  'canonical_browse': () => [
    canonicalSongRepositoryProvider.overrideWith(
      (ref) => _RenderCanonicalRepository(),
    ),
  ],
};

List<Object> renderOverrides({String? key}) {
  SharedPreferences.setMockInitialValues({});
  // The version row reads package_info_plus; its own test seam answers at once.
  PackageInfo.setMockInitialValues(
    appName: 'FlowGroove',
    packageName: 'com.flowgroove',
    version: '0.16.0',
    buildNumber: '1',
    buildSignature: '',
  );
  final auth = MockFirebaseAuth();
  when(auth.currentUser).thenReturn(null);
  final user = MockDataHelper.createMockAppUser(bandIds: ['band1']);
  final songs = [
    MockDataHelper.createMockSong(
      id: 'song1',
      title: 'First Song',
      originalKey: 'F#m',
      ourKey: 'F#m',
      originalBPM: 87,
      ourBPM: 87,
      bandId: 'band1',
    ),
    MockDataHelper.createMockSong(
      id: 'song2',
      title: 'Second Song',
      originalKey: 'Em',
      ourKey: 'Em',
      originalBPM: 124,
      ourBPM: 124,
      bandId: 'band1',
    ),
    MockDataHelper.createMockSong(
      id: 'song3',
      title: 'Third Song',
      originalKey: 'Eb',
      ourKey: 'Eb',
      originalBPM: 106,
      ourBPM: 106,
      bandId: 'band1',
    ),
  ];
  final band = MockDataHelper.createMockBand(
    id: 'band1',
    name: 'Test Band',
    description: 'A group of friends playing songs together.',
    inviteCode: 'INVITE1',
    members: [
      BandMember(
        uid: user.uid,
        role: BandMember.roleAdmin,
        displayName: 'Test User',
      ),
      BandMember(
        uid: 'member2',
        role: BandMember.roleEditor,
        displayName: 'Test Member Two',
      ),
      BandMember(
        uid: 'member3',
        role: BandMember.roleViewer,
        displayName: 'Test Member Three',
      ),
    ],
  ).copyWith(tags: const ['rock', 'funk', 'original']);
  final setlist = MockDataHelper.createMockSetlist(
    id: 'setlist1',
    bandId: band.id,
    name: 'Gig Setlist',
    songIds: songs.map((song) => song.id).toList(),
  );
  final rehearsal = Rehearsal(
    id: 'reh1',
    bandId: band.id,
    createdBy: user.uid,
    title: 'Test Rehearsal',
    setlistId: setlist.id,
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );
  final shared = [
    offlineProvider.overrideWith((ref) => false),
    firebaseAuthProvider.overrideWith((ref) => auth),
    firebaseFirestoreProvider.overrideWith(
      (ref) => throw StateError('Firestore unavailable in renders'),
    ),
    firestoreProvider.overrideWith((ref) => MockFirestoreService()),
    bandFunctionServiceProvider.overrideWith((ref) => _RenderBandFunctions()),
    appUserProvider.overrideWith(() => TestAppUserNotifier(user)),
    songsProvider.overrideWith((ref) => Stream.value(songs)),
    bandsProvider.overrideWith((ref) => Stream.value([band])),
    setlistsProvider.overrideWith((ref) => Stream.value([setlist])),
    guestEventsProvider.overrideWith((ref) => Stream.value([])),
    bandSongsProvider(band.id).overrideWith((ref) => Stream.value(songs)),
    bandSetlistsProvider(band.id)
        .overrideWith((ref) => Stream.value([setlist])),
    bandRehearsalsProvider(band.id)
        .overrideWith((ref) => Stream.value([rehearsal])),
    rehearsalProvider((band.id, rehearsal.id))
        .overrideWith((ref) => Stream.value(rehearsal)),
    rehearsalVotesProvider((band.id, rehearsal.id))
        .overrideWith((ref) => Stream.value({})),
    metronomeProvider.overrideWith(_RenderMetronome.new),
    tunerProvider.overrideWith(_RenderTuner.new),
    midiSongPracticeProvider(kRenderMidiEntry)
        .overrideWith(() => _RenderMidiPractice(kRenderMidiEntry)),
    labEntriesProvider((ideaInboxSongId, null))
        .overrideWith((ref) => Stream.value([])),
    labEntriesProvider(('song1', null)).overrideWith((ref) => Stream.value([])),
    labTasksProvider(('song1', null)).overrideWith((ref) => Stream.value([])),
    practiceStatsProvider.overrideWith((ref) async => PracticeStats.empty),
    practiceSessionsProvider.overrideWith((ref) async => []),
    myHomeworkProvider.overrideWith((ref) async => []),
    keepScreenOnProvider.overrideWith(_RenderKeepScreenOn.new),
    hapticsEnabledProvider.overrideWith(_RenderHapticsEnabled.new),
    analyticsConsentProvider.overrideWith(_RenderAnalyticsConsent.new),
    themeModeProvider.overrideWith(_RenderThemeMode.new),
  ];
  final extra = kKeyOverrides[key]?.call() ?? const <Object>[];
  // A container rejects two overrides of one provider: the key's wins.
  final replaced = {for (final o in extra) (o as dynamic).origin};
  return [
    for (final o in shared)
      if (!replaced.contains((o as dynamic).origin)) o,
    ...extra,
  ];
}

class _RenderCanonicalRepository extends Mock
    implements CanonicalSongRepository {
  @override
  Future<List<CanonicalSong>> search({
    required String query,
    int limit = 20,
  }) async => [
    _canonical('1', 'All You Need Is Love', 'The Beatles', 'G', 103, 5),
    _canonical('2', 'Crazy in Love', 'Beyoncé', 'Dm', 99, 5),
    _canonical('3', 'Love Me Do', 'The Beatles', 'G', 147, 4),
    _canonical('4', 'Whole Lotta Love', 'Led Zeppelin', 'E', 89, 5),
  ];
}

CanonicalSong _canonical(
  String id,
  String title,
  String artist,
  String key,
  int bpm,
  int sections,
) => CanonicalSong(
  id: id,
  title: title,
  artist: artist,
  baseKey: key,
  baseBpm: bpm,
  baseSections: [
    for (var i = 0; i < sections; i++) Section(id: '$id-$i', name: 'Verse'),
  ],
);

Band _frameBand(
  String id,
  String name, {
  required List<String> people,
  List<String>? roles,
  String? description,
  String? invite,
  DateTime? created,
}) => Band(
  id: id,
  name: name,
  createdBy: 'test-user-id',
  createdAt: created ?? DateTime(2024),
  description: description,
  inviteCode: invite,
  tags: const ['rock', 'funk', 'original'],
  members: [
    for (var i = 0; i < people.length; i++)
      BandMember(
        uid: i == 0 ? 'test-user-id' : '$id-m$i',
        role: roles?[i] ?? (i == 0 ? 'admin' : 'editor'),
        displayName: people[i],
      ),
  ],
);

class _GoogleInfo extends Mock implements UserInfo {
  @override
  String get providerId => 'google.com';
}

class _RenderBandFunctions extends Mock implements BandFunctionService {
  @override
  Future<BandInviteInfo> getBandInviteInfo(String code) async =>
      const BandInviteInfo(
        bandId: 'band1',
        name: 'Test Band',
        memberCount: 3,
        adminName: 'Test User',
      );
}

class _RenderMetronome extends MetronomeNotifier {
  @override
  MetronomeState build() => MetronomeState.initial();
}

class _RenderTuner extends TunerNotifier {
  @override
  TunerState build() => const TunerState();

  @override
  Future<void> stopAll() async {}
}

class _RenderKeepScreenOn extends KeepScreenOn {
  @override
  bool build() => true;
}

class _RenderHapticsEnabled extends HapticsEnabled {
  @override
  bool build() => true;
}

class _RenderAnalyticsConsent extends AnalyticsConsent {
  @override
  bool build() => true;
}

class _RenderThemeMode extends AppThemeMode {
  @override
  ThemeMode build() => ThemeMode.light;
}

const _kMidiTracks = [
  MidiTrackMeta(
    index: 2,
    name: 'Electric bass',
    channel: 0,
    program: 33,
    detectedRole: MidiRole.bass,
    noteCount: 20,
    minPitch: 28,
    maxPitch: 48,
  ),
  MidiTrackMeta(
    index: 4,
    name: 'Piano',
    channel: 1,
    program: 0,
    detectedRole: MidiRole.keys,
    noteCount: 30,
    minPitch: 48,
    maxPitch: 84,
  ),
];

final kRenderRecording = SongLabEntry(
  id: 'recording1',
  songId: ideaInboxSongId,
  type: LabEntryType.recording,
  title: 'Test Recording',
  authorId: 'test-user-id',
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

/// MIDI lab entry for the midi_song_panel render.
final kRenderMidiEntry = SongLabEntry(
  id: 'midi',
  songId: 'song1',
  type: LabEntryType.midi,
  title: 'Practice song',
  authorId: 'user',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  midiSong: const MidiSongMeta(ppq: 480, initialBpm: 120, tracks: _kMidiTracks),
);

/// Loaded state with two tracks: no player, no backing engine, no download.
class _RenderMidiPractice extends MidiSongPracticeNotifier {
  _RenderMidiPractice(super.entry);

  @override
  MidiSongPracticeState build() =>
      const MidiSongPracticeState(tracks: _kMidiTracks);

  @override
  Future<void> loadEntry({
    FutureOr<void> Function(SongLabEntry)? onPersist,
  }) async {}
}
