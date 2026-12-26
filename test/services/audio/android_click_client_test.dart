import 'dart:async';

import 'package:flowgroove/services/audio/click/android_client.dart';
import 'package:flowgroove/services/audio/click/contract.dart';
import 'package:flowgroove/services/audio/click/fallback_client.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/metronome_test_runtime.dart';

extension on MetronomePlaybackConfig {
  MetronomePlaybackConfig onGrid(ClickGrid grid) => MetronomePlaybackConfig(
    bpm: bpm,
    accentBeats: accentBeats,
    regularBeats: regularBeats,
    beatModes: beatModes,
    waveType: waveType,
    volume: volume,
    accentEnabled: accentEnabled,
    accentFrequency: accentFrequency,
    beatFrequency: beatFrequency,
    accentBeatFrequency: accentBeatFrequency,
    hapticsEnabled: hapticsEnabled,
    grid: grid,
  );
}

/// What the app does when the Android engine cannot play, or stops by itself.
void main() {
  const channel = MethodChannel('test/android_click');
  const config = MetronomePlaybackConfig(
    bpm: 120,
    accentBeats: 4,
    regularBeats: 1,
    beatModes: [],
    waveType: 'sine',
    volume: 0.5,
    accentEnabled: true,
    accentFrequency: 1000,
    beatFrequency: 800,
    accentBeatFrequency: 1200,
    hapticsEnabled: false,
  );
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final calls = <String>[];
  late FakeMetronomeAudioClient fallbackAudio;
  late PlatformMetronomePlaybackClient client;
  FutureOr<Object?> Function(MethodCall call) native = (_) => null;

  setUp(() {
    calls.clear();
    native = (_) => null;
    fallbackAudio = FakeMetronomeAudioClient();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return native(call);
    });
    client = PlatformMetronomePlaybackClient(
      channel: channel,
      fallback: FlutterMetronomePlaybackClient(
        audioClient: fallbackAudio,
        hapticsClient: FakeMetronomeHapticsClient(),
      ),
    );
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Never fail(_) => throw PlatformException(code: 'no');

  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      home: const Scaffold(),
    ),
  );

  Future<void> sendStopped(Object? arguments) =>
      messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('stopped', arguments)),
        (_) {},
      );

  Future<void> end(WidgetTester tester) async {
    unawaited(client.stop());
    client.dispose();
    await tester.pumpAndSettle(const Duration(seconds: 5));
  }

  testWidgets('one failure does not keep the simpler click for good', (
    tester,
  ) async {
    native = fail;
    await client.start(config, onTick: (_) {});
    await client.stop();
    native = (_) => null;
    calls.clear();
    final played = fallbackAudio.playClickCalls;
    await client.start(config, onTick: (_) {});
    await tester.pump(const Duration(seconds: 1));
    expect(calls, ['start']);
    expect(fallbackAudio.playClickCalls, played);
    await end(tester);
  });

  testWidgets('a failed new bar leaves one click running, not two', (
    tester,
  ) async {
    await client.start(config, onTick: (_) {});
    native = fail;
    await client.resetPhase(config);
    expect(calls, ['start', 'update', 'stop']);
    await tester.pump(const Duration(seconds: 1));
    expect(fallbackAudio.playClickCalls, greaterThan(0));
    await end(tester);
  });

  testWidgets('says that it runs in a simpler mode', (tester) async {
    await show(tester);
    native = fail;
    await client.start(config, onTick: (_) {});
    await tester.pump();
    expect(
      find.text('The click runs in a simpler mode. Keep the screen on.'),
      findsOneWidget,
    );
    await end(tester);
  });

  testWidgets('says that the phone may stop it in the background', (
    tester,
  ) async {
    await show(tester);
    native = (_) => false;
    await client.start(config, onTick: (_) {});
    await tester.pump();
    expect(
      find.text('The click may stop when the screen is off.'),
      findsOneWidget,
    );
    expect(fallbackAudio.playClickCalls, 0);
    await end(tester);
  });

  testWidgets('a protected click says nothing', (tester) async {
    await show(tester);
    native = (_) => true;
    await client.start(config, onTick: (_) {});
    await tester.pump();
    expect(find.byType(SnackBar), findsNothing);
    await end(tester);
  });

  testWidgets('passes on why the phone stopped the click', (tester) async {
    final stops = <ClickStopReason?>[];
    void onStopped([ClickStopReason? reason]) => stops.add(reason);
    for (final arguments in [
      {'reason': 'outputLost'},
      {'reason': 'interrupted'},
      {'reason': null},
      null,
    ]) {
      await client.start(config, onTick: (_) {}, onStopped: onStopped);
      await sendStopped(arguments);
    }
    expect(stops, [
      ClickStopReason.outputLost,
      ClickStopReason.interrupted,
      null,
      null,
    ]);
    await end(tester);
  });

  testWidgets('a shared clock that was set again reaches the phone', (
    tester,
  ) async {
    final sent = <Map<Object?, Object?>>[];
    native = (call) {
      if (call.arguments case {'grid': final Map<Object?, Object?> grid}) {
        sent.add(grid);
      }
      return null;
    };
    var ahead = 0;
    await client.start(
      config.onGrid((
        startMs: 1000,
        nowMs: () => DateTime.now().millisecondsSinceEpoch + ahead,
      )),
      onTick: (_) {},
    );
    expect(sent.single['startMs'], 1000);
    expect(sent.single['intervalMicros'], 500000.0);
    // Nothing new to say.
    await tester.pump(const Duration(seconds: 10));
    expect(sent, hasLength(1));
    ahead = 40;
    await tester.pump(const Duration(seconds: 3));
    expect(sent, hasLength(2));
    final [first, last] = [
      for (final grid in sent)
        (grid['sharedMs']! as int) - (grid['wallMs']! as int),
    ];
    expect(last - first, closeTo(40, 2));
    await client.stop();
    ahead = 90;
    await tester.pump(const Duration(seconds: 10));
    expect(sent, hasLength(2));
    await end(tester);
  });

  testWidgets('a start that fails after Stop stays silent', (tester) async {
    final answer = Completer<Object?>();
    native = (call) => call.method == 'start' ? answer.future : null;
    final start = client.start(config, onTick: (_) {});
    await tester.pump();
    await client.stop();
    answer.completeError(PlatformException(code: 'no'));
    await start;
    await tester.pump(const Duration(seconds: 1));
    expect(fallbackAudio.playClickCalls, 0);
    await end(tester);
  });
}
