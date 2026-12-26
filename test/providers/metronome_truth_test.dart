import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/metronome_runtime_state.dart';
import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/tempo_ramp.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/metronome_test_runtime.dart';

Song _song(
  String id, {
  int bpm = 90,
  int accentBeats = 4,
  int regularBeats = 1,
  List<List<BeatMode>> beatModes = const [],
}) => Song(
  id: id,
  title: id,
  artist: '',
  ourBPM: bpm,
  accentBeats: accentBeats,
  regularBeats: regularBeats,
  beatModes: beatModes,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

TempoRamp _ramp(TempoRampCadence cadence) => TempoRamp(
  id: 'r',
  name: 'r',
  startBpm: 100,
  targetBpm: 160,
  stepBpm: 2,
  cadence: cadence,
  every: 1,
);

void main() {
  late MetronomeTestRuntime runtime;
  late ProviderContainer container;

  ProviderContainer newContainer() => ProviderContainer(
    overrides: runtime.overrides,
    retry: (_, _) => null, // no timers left behind
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    runtime = MetronomeTestRuntime();
    container = newContainer();
  });
  tearDown(() => container.dispose());

  MetronomeNotifier metronome() => container.read(metronomeProvider.notifier);
  MetronomeState state() => container.read(metronomeProvider);

  group('tempo ramp', () {
    testWidgets('ends with Stop', (tester) async {
      metronome()
        ..start()
        ..startTempoRamp(_ramp(TempoRampCadence.seconds));
      await tester.pump(const Duration(seconds: 2));
      expect(state().bpm, 104);

      metronome().stop();
      await tester.pump(const Duration(seconds: 5));
      expect(state().bpm, 104);
      expect(state().activeTempoRamp, isNull);
    });

    testWidgets('set up before Play waits for Play', (tester) async {
      metronome().startTempoRamp(_ramp(TempoRampCadence.seconds));
      await tester.pump(const Duration(seconds: 3));
      expect(state().bpm, 100);

      metronome().start();
      await tester.pump(const Duration(seconds: 1));
      expect(state().bpm, 102);
      metronome().stop();
      await tester.pump();
    });

    final setlist = Setlist(
      id: 'set',
      bandId: '',
      name: 'set',
      songIds: const ['a', 'b'],
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    final songs = [_song('a'), _song('b', bpm: 70)];
    final changes = <String, void Function(MetronomeNotifier)>{
      'a loaded song': (m) => m.loadSongTempo(_song('c')),
      'a loaded setlist': (m) =>
          m.loadSetlistQueue(setlist, availableSongs: songs),
      'cleared content': (m) => m.clearLoadedContent(),
    };
    for (final MapEntry(key: name, value: change) in changes.entries) {
      testWidgets('ends with $name', (tester) async {
        metronome()
          ..start()
          ..startTempoRamp(_ramp(TempoRampCadence.seconds));
        change(metronome());
        final bpm = state().bpm;
        await tester.pump(const Duration(seconds: 3));
        expect(state().bpm, bpm);
        expect(state().activeTempoRamp, isNull);
        metronome().stop();
        await tester.pump();
      });
    }

    testWidgets('ends with the next song of a setlist', (tester) async {
      metronome()
        ..loadSetlistQueue(setlist, availableSongs: songs)
        ..start()
        ..startTempoRamp(_ramp(TempoRampCadence.seconds))
        ..nextSetlistSong();
      await tester.pump(const Duration(seconds: 3));
      expect(state().bpm, 70);
      metronome().stop();
      await tester.pump();
    });

    test('by bars moves in a bar of one beat', () async {
      metronome()
        ..setAccentBeats(1)
        ..start()
        ..startTempoRamp(_ramp(TempoRampCadence.bars));
      await pumpEventQueue();

      runtime.playback.emitTick(0);
      expect(state().completedBars, 0);
      runtime.playback.emitTick(0);
      expect(state().completedBars, 1);
      expect(state().bpm, 102);
      runtime.playback.emitTick(0);
      expect(state().completedBars, 2);
      expect(state().bpm, 104);
      metronome().stop();
      await pumpEventQueue();
    });
  });

  group('a loaded song', () {
    test('without a pattern does not keep the previous one', () {
      metronome()
        ..loadSongTempo(
          _song(
            'a',
            beatModes: const [
              [BeatMode.silent],
            ],
          ),
        )
        ..loadSongTempo(_song('b'));
      expect(state().beatModes, isEmpty);
      expect(metronome().saveMetronomeToSong()!.beatModes, isEmpty);
    });

    test('never sets more or fewer beats than the screen can', () {
      metronome().loadSongTempo(_song('a', accentBeats: 0, regularBeats: 99));
      expect(state().accentBeats, 1);
      expect(state().regularBeats, 12);
      expect(state().timeSignature.numerator, 1);

      metronome().loadSongTempo(_song('b', accentBeats: 99, regularBeats: -1));
      expect(state().accentBeats, 12);
      expect(state().regularBeats, 1);
    });
  });

  group('when the sound fails', () {
    Future<void> pumpApp(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: rootScaffoldMessengerKey,
        home: const Scaffold(),
      ),
    );

    final noPermissionAsked = TargetPlatformVariant.only(TargetPlatform.iOS);

    void expectStopped() {
      expect(state().isPlaying, isFalse);
      expect(state().playbackPhase, MetronomePlaybackPhase.stopped);
      expect(state().activeTempoRamp, isNull);
      expect(runtime.wakelock.isEnabled, isFalse);
    }

    testWidgets('at the start: Stopped, and it says so', (tester) async {
      await pumpApp(tester);
      runtime.playback.startError = StateError('no output');
      metronome().start();
      await tester.pumpAndSettle();
      expectStopped();
      expect(find.text("The click couldn't start. Try again."), findsOneWidget);

      // The next try plays.
      runtime.playback.startError = null;
      metronome().start();
      await tester.pump();
      expect(state().isPlaying, isTrue);
      expect(runtime.playback.isRunning, isTrue);
      metronome().stop();
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }, variant: noPermissionAsked);

    testWidgets('while playing: Stopped, and it says why', (tester) async {
      await pumpApp(tester);
      metronome()
        ..start()
        ..startTempoRamp(_ramp(TempoRampCadence.seconds));
      await tester.pump();
      runtime.playback.emitTick(0);
      runtime.playback.emitStopped(ClickStopReason.outputLost);
      await tester.pumpAndSettle();
      expectStopped();
      expect(
        find.text('The sound output was lost. Press play to go on.'),
        findsOneWidget,
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }, variant: noPermissionAsked);

    testWidgets('Stop in the notification needs no message', (tester) async {
      await pumpApp(tester);
      metronome().start();
      await tester.pump();
      runtime.playback.emitStopped();
      await tester.pumpAndSettle();
      expectStopped();
      expect(find.byType(SnackBar), findsNothing);
    }, variant: noPermissionAsked);

    test('Stop before the engine has started keeps it silent', () async {
      metronome()
        ..start()
        ..stop();
      await pumpEventQueue();
      expect(runtime.playback.isRunning, isFalse);
    });
  });
}
