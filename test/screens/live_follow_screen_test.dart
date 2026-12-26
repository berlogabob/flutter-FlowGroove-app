import 'dart:async';

import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/screens/live/live_follow_screen.dart';
import 'package:flowgroove/services/connectivity_service.dart';
import 'package:flowgroove/services/metronome_preferences.dart';
import 'package:flowgroove/services/server_clock.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/app_filter_chip.dart';
import 'package:flowgroove/widgets/chord_chart_view.dart';
import 'package:flowgroove/widgets/error_banner.dart';
import 'package:flowgroove/widgets/pulse_dot.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/metronome_test_runtime.dart';

const _now = 100000;

LiveSession _session({
  required String status,
  required bool playing,
  LiveSetlist? setlist,
  bool backing = true,
  int? heartbeatMs,
  LiveTransport? transport,
}) => LiveSession(
  heartbeatMs: heartbeatMs,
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
  transport:
      transport ??
      LiveTransport(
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

  group('while following', () {
    late MetronomeTestRuntime runtime;
    late StreamController<LiveSession?> sessions;
    late ProviderContainer container;
    late bool serverAnswers;
    var now = _now;

    Future<void> open(WidgetTester tester, LiveSession session) async {
      SharedPreferences.setMockInitialValues({});
      await MetronomePreferences.open();
      // Notifications are allowed.
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (_) async => 1,
      );
      now = _now;
      serverAnswers = true;
      runtime = MetronomeTestRuntime();
      sessions = StreamController<LiveSession?>();
      container = ProviderContainer(
        overrides: [
          ...runtime.overrides,
          liveSessionProvider('s1').overrideWith((ref) => sessions.stream),
          connectivityProvider.overrideWith(_Network.new),
          serverClockProvider.overrideWithValue(
            ServerClock(
              fetchServerMs: () async =>
                  serverAnswers ? now : throw StateError('offline'),
              now: () => now,
            ),
          ),
        ],
      );
      sessions.add(session);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: MonoPulseTheme.theme,
            home: const LiveFollowScreen(sessionId: 's1'),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    Future<void> leave(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      // The end of a tap's own animation.
      await tester.pump(const Duration(seconds: 1));
    }

    Future<void> close(WidgetTester tester) async {
      await leave(tester);
      container.dispose();
      await runtime.dispose();
      unawaited(sessions.close());
    }

    Future<void> tapClick(WidgetTester tester) async {
      await tester.tap(find.text('Click'));
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('the click is plain, and your own settings stay yours', (
      tester,
    ) async {
      await open(tester, _session(status: 'live', playing: true));
      final metronome = container.read(metronomeProvider.notifier)
        ..setBpm(77)
        ..setAccentBeats(3)
        ..setRegularBeats(2)
        ..setCountInBars(2);
      for (var beat = 0; beat < 3; beat++) {
        metronome
          ..setBeatMode(beat, 0, BeatMode.silent)
          ..setBeatMode(beat, 1, BeatMode.silent);
      }
      final own = container.read(metronomeProvider);
      await tapClick(tester);

      final played = runtime.playback.lastConfig!;
      expect((played.exactBpm, played.accentBeats), (120, 4));
      expect((played.regularBeats, played.countInBars), (1, 0));
      expect([
        for (var i = 0; i < 4; i++) played.tickForIndex(i).shouldPlay,
      ], everyElement(isTrue));
      expect(played.grid!.startMs, _now);

      await leave(tester);
      expect(runtime.playback.isRunning, isFalse);
      final after = container.read(metronomeProvider);
      expect(after.isPlaying, isFalse);
      expect(
        (after.bpm, after.accentBeats, after.regularBeats, after.countInBars),
        (77, 3, 2, 2),
      );
      expect(after.beatModes, own.beatModes);
      // Nor do the host's come back after a restart.
      final saved = MetronomePreferences().loadManualSettings();
      expect((saved['bpm'], saved['accentBeats']), (77, 3));

      // Your own click plays your own again.
      metronome.start();
      await tester.pump();
      expect(runtime.playback.lastConfig!.bpm, 77);
      expect(runtime.playback.lastConfig!.grid, isNull);
      metronome.stop();
      await close(tester);
    });

    testWidgets('a new tempo moves the running click on its bar line', (
      tester,
    ) async {
      await open(tester, _session(status: 'live', playing: true));
      await tapClick(tester);
      expect(runtime.playback.startCalls, 1);
      now += 1000;
      sessions.add(
        _session(
          status: 'live',
          playing: true,
          transport: LiveTransport(
            playing: true,
            bpm: 60,
            beatsPerBar: 4,
            anchorBar: 1,
            anchorServerMs: _now + 2000,
            before: _session(status: 'live', playing: true).transport,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(runtime.playback.lastConfig!.exactBpm, 120);
      expect(find.text('120 BPM'), findsOneWidget);
      now = _now + 2000;
      await tester.pump(const Duration(seconds: 1));
      expect(runtime.playback.lastConfig!.exactBpm, 60);
      expect(find.text('60 BPM'), findsOneWidget);
      expect(runtime.playback.startCalls, 1);
      expect(runtime.playback.stopCalls, 0);
      await close(tester);
    });

    testWidgets('a lost host is said and the beat goes on', (tester) async {
      await open(
        tester,
        _session(status: 'live', playing: true, heartbeatMs: _now),
      );
      await tapClick(tester);
      expect(find.text('LIVE'), findsOneWidget);
      now += LiveSession.staleAfter.inMilliseconds + 1;
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(find.text('Host is offline · the beat goes on'), findsOneWidget);
      expect(find.text('LIVE'), findsNothing);
      expect(find.text('91 : 1'), findsOneWidget);
      expect(runtime.playback.isRunning, isTrue);

      // It is back.
      sessions.add(_session(status: 'live', playing: true, heartbeatMs: now));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Live · following host'), findsOneWidget);
      expect(runtime.playback.startCalls, 1);

      sessions.add(_session(status: 'ended', playing: false));
      await tester.pump(const Duration(milliseconds: 50));
      expect(runtime.playback.isRunning, isFalse);
      await close(tester);
    });

    testWidgets('a session its host left long ago does not start playing', (
      tester,
    ) async {
      await open(
        tester,
        _session(
          status: 'live',
          playing: true,
          heartbeatMs: _now - LiveSession.staleAfter.inMilliseconds - 1,
        ),
      );
      await tapClick(tester);
      expect(find.text('Host is offline').hitTestable(), findsNWidgets(2));
      expect(runtime.playback.startCalls, 0);
      await close(tester);
    });

    testWidgets('a lost network is said, the beat goes on, the dot tells', (
      tester,
    ) async {
      await open(tester, _session(status: 'live', playing: true));
      expect(find.text('In time'), findsNothing);
      await tapClick(tester);
      expect(find.text('In time'), findsOneWidget);

      final network = container.read(connectivityProvider.notifier) as _Network;
      network.online(value: false);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('Reconnecting'), findsOneWidget);
      expect(find.text('Nearly in time'), findsOneWidget);
      expect(runtime.playback.isRunning, isTrue);
      network.online(value: true);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Live · following host'), findsOneWidget);

      // Connected, but nothing gets through.
      serverAnswers = false;
      await tester.pump(ServerClock.resyncEvery);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('Reconnecting'), findsOneWidget);

      sessions.addError(StateError('lost'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(ErrorBanner), findsNothing);
      expect(runtime.playback.isRunning, isTrue);
      await close(tester);
    });

    testWidgets('an engine without a shared grid starts on the bar line', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await open(tester, _session(status: 'live', playing: true));
      now += 500;
      await tapClick(tester);
      await tester.pump(const Duration(milliseconds: 1400));
      expect(runtime.playback.startCalls, 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(runtime.playback.startCalls, 1);
      debugDefaultTargetPlatformOverride = null;
      await close(tester);
    });

    testWidgets('a click that the phone stops turns the chip off', (
      tester,
    ) async {
      await open(tester, _session(status: 'live', playing: true));
      await tapClick(tester);
      runtime.playback.emitStopped();
      await tester.pump(const Duration(milliseconds: 50));
      final chip = tester.widget<AppFilterChip>(find.byType(AppFilterChip));
      expect(chip.selected, isFalse);
      await tapClick(tester);
      expect(runtime.playback.startCalls, 2);
      await close(tester);
    });

    testWidgets('only the beat row is drawn on every frame', (tester) async {
      await open(tester, _session(status: 'live', playing: true));
      final built = <Type, int>{};
      debugOnRebuildDirtyWidget = (element, _) => built.update(
        element.widget.runtimeType,
        (count) => count + 1,
        ifAbsent: () => 1,
      );
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      // Less than a bar of two seconds.
      for (var frame = 0; frame < 60; frame++) {
        now += 16;
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(built[PulseDot], 60);
      expect(built[ChordChartView], isNull);
      expect(built[LiveFollowScreen], isNull);

      // The next bar is told once.
      now = _now + 2000;
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(built[LiveFollowScreen], 1);
      expect(find.textContaining('in 7 bars'), findsOneWidget);
      debugOnRebuildDirtyWidget = null;
      await close(tester);
    });

    testWidgets('a page that waits or has ended draws nothing', (tester) async {
      await open(tester, _session(status: 'live', playing: false));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
      sessions.add(_session(status: 'ended', playing: true));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
      await close(tester);
    });
  });
}

class _Network extends ConnectivityService {
  @override
  bool build() => true;
  void online({required bool value}) => state = value;
}
