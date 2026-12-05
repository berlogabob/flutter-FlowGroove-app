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
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/metronome_test_runtime.dart';

const _now = 100000;

LiveSession _session({required String status, required bool playing}) =>
    LiveSession(
      id: 's1',
      hostUid: 'host',
      status: status,
      song: LiveSong(
        title: 'Hold On',
        artist: 'Band',
        bpm: 120,
        beatsPerBar: 4,
        sections: [
          Section(
            id: 'v',
            name: 'Verse',
            chordChart: '[Am]Hold on to the sound',
          ),
          Section(id: 'c', name: 'Chorus', chordChart: '[F]We were born'),
        ],
        spans: const [
          SectionSpan(sectionId: 'v', startBar: 0, bars: 8),
          SectionSpan(sectionId: 'c', startBar: 8, bars: 8),
        ],
      ),
      transport: LiveTransport(
        playing: playing,
        bpm: 120,
        beatsPerBar: 4,
        anchorBar: 0,
        anchorServerMs: _now,
        playingId: playing ? 'v' : null,
      ),
    );

void main() {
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
}
