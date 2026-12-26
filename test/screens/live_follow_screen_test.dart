import 'dart:async';

import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/screens/live/live_follow_screen.dart';
import 'package:flowgroove/services/server_clock.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/error_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/metronome_test_runtime.dart';

const _now = 100000;

LiveSession _session({
  required String status,
  required bool playing,
  LiveSetlist? setlist,
  bool backing = true,
}) => LiveSession(
  id: 's1',
  hostUid: 'host',
  setlist: setlist,
  status: status,
  song: LiveSong(
    title: 'Hold On',
    artist: 'Band',
    bpm: 120,
    beatsPerBar: 4,
    sections: [
      Section(id: 'v', name: 'Verse', chordChart: '[Am]Hold on to the sound'),
      Section(id: 'c', name: 'Chorus', chordChart: '[F]We were born'),
    ],
    spans: backing
        ? const [
            SectionSpan(sectionId: 'v', startBar: 0, bars: 8),
            SectionSpan(sectionId: 'c', startBar: 8, bars: 8),
          ]
        : const [],
  ),
  transport: LiveTransport(
    playing: playing,
    bpm: 120,
    beatsPerBar: 4,
    anchorBar: 0,
    anchorServerMs: _now,
    playingId: playing && backing ? 'v' : null,
  ),
);

void main() {
  testWidgets('a session that will not load offers Retry and a way out', (
    tester,
  ) async {
    var loads = 0;
    final runtime = MetronomeTestRuntime();
    addTearDown(runtime.dispose);
    await tester.pumpWidget(
      ProviderScope(
        // No automatic retry: only the button may load again.
        retry: (_, _) => null,
        overrides: [
          ...runtime.overrides,
          serverClockProvider.overrideWithValue(
            ServerClock(fetchServerMs: () async => _now, now: () => _now),
          ),
          liveSessionProvider('s1').overrideWith((ref) {
            loads++;
            return Stream<LiveSession?>.error(StateError('secret internals'));
          }),
        ],
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const LiveFollowScreen(sessionId: 's1'),
        ),
      ),
    );
    // The screen's ticker never stops, so there is nothing to settle.
    await tester.pump(const Duration(milliseconds: 50));

    final banner = find.byType(ErrorBanner);
    expect(tester.getSize(banner).height, lessThan(300));
    expect(find.textContaining('secret internals'), findsNothing);
    expect(find.text('Open FlowGroove'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(loads, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a session that is gone says so and offers a way out', (
    tester,
  ) async {
    final runtime = MetronomeTestRuntime();
    addTearDown(runtime.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...runtime.overrides,
          serverClockProvider.overrideWithValue(
            ServerClock(fetchServerMs: () async => _now, now: () => _now),
          ),
          liveSessionProvider('s1').overrideWith((ref) => Stream.value(null)),
        ],
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const LiveFollowScreen(sessionId: 's1'),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Session not found'), findsOneWidget);
    expect(find.textContaining('Ask the host for a new link'), findsOneWidget);
    expect(find.text('Open FlowGroove'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('setlist position and next song are shown', (tester) async {
    final sessions = StreamController<LiveSession?>();
    final runtime = MetronomeTestRuntime();
    final container = ProviderContainer(
      overrides: [
        ...runtime.overrides,
        liveSessionProvider('s1').overrideWith((ref) => sessions.stream),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => _now, now: () => _now),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await runtime.dispose();
      await sessions.close();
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
    sessions.add(_session(status: 'live', playing: true));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Song 3 of 8'), findsNothing);
    expect(find.textContaining('Next song:'), findsNothing);
    const items = [
      LiveSetlistItem(title: 'One', artist: ''),
      LiveSetlistItem(title: 'Two', artist: ''),
      LiveSetlistItem(title: 'Hold On', artist: ''),
      LiveSetlistItem(title: 'Wonderwall', artist: ''),
      LiveSetlistItem(title: 'Five', artist: ''),
      LiveSetlistItem(title: 'Six', artist: ''),
      LiveSetlistItem(title: 'Seven', artist: ''),
      LiveSetlistItem(title: 'Eight', artist: ''),
    ];
    sessions.add(
      _session(
        status: 'live',
        playing: true,
        setlist: const LiveSetlist(title: 'Set', items: items, index: 2),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('Song 3 of 8'), findsOneWidget);
    expect(find.text('Next song: Wonderwall'), findsOneWidget);
    sessions.add(
      _session(
        status: 'live',
        playing: false,
        setlist: const LiveSetlist(title: 'Set', items: items, index: 7),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Last song', skipOffstage: false), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('follower moves from waiting to playing to ended', (
    tester,
  ) async {
    final sessions = StreamController<LiveSession?>();
    final runtime = MetronomeTestRuntime();
    final container = ProviderContainer(
      overrides: [
        ...runtime.overrides,
        liveSessionProvider('s1').overrideWith((ref) => sessions.stream),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => _now, now: () => _now),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await runtime.dispose();
      await sessions.close();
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
    // The overlay stays in the tree when hidden (S4), so only hit-testable text counts as shown.
    final waiting = find.text('Waiting for the host to start').hitTestable();
    final ended = find.text('Session ended').hitTestable();

    sessions.add(_session(status: 'live', playing: false));
    await tester.pump(const Duration(milliseconds: 50));
    expect(waiting, findsOneWidget);

    sessions.add(_session(status: 'live', playing: true));
    await tester.pump(const Duration(milliseconds: 50));
    expect(waiting, findsNothing);
    expect(find.text('Verse').hitTestable(), findsWidgets);

    sessions.add(_session(status: 'ended', playing: false));
    await tester.pump(const Duration(milliseconds: 50));
    expect(ended, findsOneWidget);
    expect(find.text('LIVE'), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('without a backing track the follower sees the whole song', (
    tester,
  ) async {
    final sessions = StreamController<LiveSession?>();
    final runtime = MetronomeTestRuntime();
    final container = ProviderContainer(
      overrides: [
        ...runtime.overrides,
        liveSessionProvider('s1').overrideWith((ref) => sessions.stream),
        serverClockProvider.overrideWithValue(
          ServerClock(fetchServerMs: () async => _now, now: () => _now),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await runtime.dispose();
      await sessions.close();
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
    sessions.add(_session(status: 'live', playing: true, backing: false));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Whole song').hitTestable(), findsOneWidget);
    expect(find.text('Verse').hitTestable(), findsOneWidget);
    expect(find.text('Chorus').hitTestable(), findsOneWidget);
    expect(find.text('Current section'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a clock that cannot be read is said, and it recovers', (
    tester,
  ) async {
    final sessions = StreamController<LiveSession?>();
    final runtime = MetronomeTestRuntime();
    addTearDown(() async {
      await runtime.dispose();
      await sessions.close();
    });
    int? serverMs;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...runtime.overrides,
          liveSessionProvider('s1').overrideWith((ref) => sessions.stream),
          serverClockProvider.overrideWithValue(
            ServerClock(
              fetchServerMs: () async =>
                  serverMs ?? (throw StateError('offline')),
              now: () => _now,
            ),
          ),
        ],
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const LiveFollowScreen(sessionId: 's1'),
        ),
      ),
    );
    sessions.add(_session(status: 'live', playing: true));
    await tester.pump(const Duration(milliseconds: 50));
    final warning = find.textContaining('May be out of time');
    expect(warning, findsOneWidget);
    expect(find.textContaining('in 8 bars'), findsOneWidget);

    // Two bars of 2 seconds have passed by the shared clock.
    serverMs = _now + 4000;
    await tester.pump(ServerClock.retryAfter);
    await tester.pump(const Duration(milliseconds: 50));
    expect(warning, findsNothing);
    expect(find.text('Live · following host'), findsOneWidget);
    expect(find.textContaining('in 6 bars'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });
}
