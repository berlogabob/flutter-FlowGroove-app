import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/output_delay_provider.dart';
import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flowgroove/widgets/metronome/delay_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/metronome_test_runtime.dart';

void main() {
  late MetronomeTestRuntime runtime;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    runtime = MetronomeTestRuntime();
  });

  Future<void> open(WidgetTester tester, {bool isWeb = false}) async {
    container = ProviderContainer(
      overrides: [
        ...runtime.overrides,
        outputDelayProvider.overrideWith(
          () => OutputDelayNotifier(isWeb: isWeb),
        ),
      ],
      retry: (_, _) => null,
    );
    addTearDown(container.dispose);
    final from = tester.binding.clock.now();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: DelaySheet(
              now: () =>
                  tester.binding.clock.now().difference(from).inMilliseconds,
            ),
          ),
        ),
      ),
    );
  }

  int delay() => container.read(outputDelayProvider).delayMs;

  /// Thirty clicks a second apart, each tapped [late] ms after it.
  Future<void> tapAlong(WidgetTester tester, int late) async {
    for (var i = 0; i < 30; i++) {
      runtime.playback.emitTick(i);
      await tester.pump(Duration(milliseconds: late));
      if (runtime.playback.isRunning) await tester.tap(find.text('Tap here'));
      await tester.pump(Duration(milliseconds: 1000 - late));
    }
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('30 seconds of taps set the delay of this output', (
    tester,
  ) async {
    await open(tester);
    await container.read(outputDelayProvider.notifier).set(90);
    await tester.pump();
    await tester.tap(find.text('Start the test'));
    await tester.pump();
    // What is measured is the output, not what was set before.
    expect(runtime.playback.lastConfig!.outputDelayMs, 0);
    expect(runtime.playback.lastConfig!.hapticsEnabled, isFalse);

    await tapAlong(tester, 240);

    expect(delay(), 240);
    expect(runtime.playback.isRunning, isFalse);
    expect(find.textContaining('Set to 240 ms'), findsOneWidget);
  });

  testWidgets('without taps nothing changes and the sheet says why', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Start the test'));
    await tester.pump(const Duration(seconds: 31));
    expect(delay(), 0);
    expect(find.textContaining('too few'), findsOneWidget);
  });

  testWidgets('another output ends the test', (tester) async {
    await open(tester, isWeb: true);
    await tester.tap(find.text('Start the test'));
    await tester.pump();
    await container
        .read(outputDelayProvider.notifier)
        .pick(AudioRoute.bluetooth);
    await tester.pump();
    expect(runtime.playback.isRunning, isFalse);
    expect(find.textContaining('output changed'), findsOneWidget);
  });

  testWidgets('it fits a small phone with large text', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await open(tester, isWeb: true); // an overflow fails the test
    expect(find.text('Bluetooth'), findsOneWidget);
  });

  testWidgets('the slider reaches the click that is compared', (tester) async {
    await open(tester);
    await tester.ensureVisible(find.text('Play the click'));
    await tester.tap(find.text('Play the click'));
    await tester.pump();
    await tester.tap(find.byType(Slider)); // its middle
    await tester.pump();
    expect(delay(), closeTo(250, 5));
    expect(runtime.playback.lastConfig!.outputDelayMs, delay());

    await tester.pumpWidget(const SizedBox());
    expect(runtime.playback.isRunning, isFalse, reason: 'closing stops it');
  });

  testWidgets('it leaves a playing metronome alone', (tester) async {
    await open(tester);
    container.read(metronomeProvider.notifier).start();
    await tester.pump();
    await tester.tap(find.text('Start the test'), warnIfMissed: false);
    await tester.pump();
    expect(runtime.playback.startCalls, 1);
    expect(find.textContaining('Stop the metronome'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    expect(runtime.playback.isRunning, isTrue);
    container.read(metronomeProvider.notifier).stop();
    await tester.pump(const Duration(seconds: 1));
    // Android asks for a permission before it plays.
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
