import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/output_delay_provider.dart';
import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/metronome_test_runtime.dart';

const _route = EventChannel('com.flowgroove/audio_route');

void main() {
  late MockStreamHandlerEventSink phone;
  late MetronomeTestRuntime runtime;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    runtime = MetronomeTestRuntime();
  });

  void connect(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger
      ..setMockStreamHandler(
        _route,
        MockStreamHandler.inline(
          onListen: (_, events) {
            phone = events;
          },
        ),
      );
    addTearDown(() => messenger.setMockStreamHandler(_route, null));
  }

  Future<ProviderContainer> open(
    WidgetTester tester, {
    bool isWeb = false,
  }) async {
    final container = ProviderContainer(
      overrides: [
        ...runtime.overrides,
        outputDelayProvider.overrideWith(
          () => OutputDelayNotifier(isWeb: isWeb),
        ),
      ],
      retry: (_, _) => null,
    );
    addTearDown(container.dispose);
    await container.read(outputDelayProvider.notifier).start();
    await tester.pump();
    return container;
  }

  testWidgets('each output keeps its own delay', (tester) async {
    connect(tester);
    final container = await open(tester);
    final delay = container.read(outputDelayProvider.notifier);
    int ms() => container.read(outputDelayProvider).delayMs;
    Future<void> plug(String route, String name) async {
      phone.success({'route': route, 'name': name});
      await tester.pump();
    }

    await plug('bluetooth', 'Buds');
    await delay.set(230);
    await plug('bluetooth', 'Big ones');
    expect(ms(), 0);
    await delay.set(120);
    await plug('speaker', '');
    expect(ms(), 0);
    await plug('bluetooth', 'Buds');
    expect(ms(), 230);
    await plug('bluetooth', 'Big ones');
    expect(ms(), 120);

    // It is there after a restart.
    final next = await open(tester);
    phone.success({'route': 'bluetooth', 'name': 'Buds'});
    await tester.pump();
    expect(next.read(outputDelayProvider).delayMs, 230);
  });

  testWidgets('a delay stays between 0 and 500 ms', (tester) async {
    connect(tester);
    final container = await open(tester);
    final delay = container.read(outputDelayProvider.notifier);
    await delay.set(-20);
    expect(container.read(outputDelayProvider).delayMs, 0);
    await delay.set(900);
    expect(container.read(outputDelayProvider).delayMs, 500);
  });

  testWidgets('a delay reaches the click while it plays', (tester) async {
    connect(tester);
    final container = await open(tester);
    final metronome = container.read(metronomeProvider.notifier)..start();
    await tester.pump();

    await container.read(outputDelayProvider.notifier).set(180);
    await tester.pump();

    expect(container.read(metronomeProvider).outputDelayMs, 180);
    expect(runtime.playback.lastConfig?.outputDelayMs, 180);
    metronome.stop();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('in a browser the person says what the output is', (
    tester,
  ) async {
    final container = await open(tester, isWeb: true);
    final delay = container.read(outputDelayProvider.notifier);
    await delay.pick(AudioRoute.bluetooth);
    await delay.set(200);
    await delay.pick(AudioRoute.speaker);
    expect(container.read(outputDelayProvider).delayMs, 0);
    await delay.pick(AudioRoute.bluetooth);

    final next = await open(tester, isWeb: true);
    expect(next.read(outputDelayProvider), (
      output: (route: AudioRoute.bluetooth, name: ''),
      delayMs: 200,
    ));
  });

  testWidgets('the one offset of before is dropped where it did nothing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'metronome_latency_offset_ms': 90});
    connect(tester);
    final container = await open(tester);
    expect(container.read(outputDelayProvider).delayMs, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('metronome_latency_offset_ms'), isFalse);
  });

  const apple = TargetPlatformVariant({
    TargetPlatform.iOS,
    TargetPlatform.macOS,
  });

  testWidgets('the one offset of iPad and Mac moves to the current output', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'metronome_latency_offset_ms': 90});
    connect(tester);
    final container = await open(tester);
    int ms() => container.read(outputDelayProvider).delayMs;
    Future<void> plug(String route, String name) async {
      phone.success({'route': route, 'name': name});
      await tester.pump();
    }

    await plug('bluetooth', 'Buds');
    expect(ms(), 90);
    // Once: no other output gets it.
    await plug('speaker', '');
    expect(ms(), 0);
    await plug('bluetooth', 'Buds');
    expect(ms(), 90);

    await open(tester);
    await plug('wired', 'Cable');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('metronome_latency_offset_ms'), isFalse);
    expect(
      LatencyCalibration(prefs: prefs)
          .delayMs((route: AudioRoute.wired, name: 'Cable')),
      0,
    );
  }, variant: apple);

  testWidgets('an old offset below zero becomes no delay', (tester) async {
    SharedPreferences.setMockInitialValues({
      'metronome_latency_offset_ms': -40,
    });
    connect(tester);
    final container = await open(tester);
    phone.success({'route': 'speaker', 'name': ''});
    await tester.pump();
    expect(container.read(outputDelayProvider).delayMs, 0);
  }, variant: apple);

  testWidgets('a delay moves the click of a followed session', (tester) async {
    connect(tester);
    final container = await open(tester);
    phone.success({'route': 'bluetooth', 'name': 'Buds'});
    await tester.pump();
    await container.read(outputDelayProvider.notifier).set(200);
    final from = tester.binding.clock.now();
    int now() => tester.binding.clock.now().difference(from).inMilliseconds;
    // 120 BPM in four: a bar line every 2000 ms, the next one after 1500.
    container.read(metronomeProvider.notifier).follow((
      bpm: 120,
      beatsPerBar: 4,
      grid: (startMs: -500, nowMs: now),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1299));
    expect(runtime.playback.startCalls, 0);
    await tester.pump(const Duration(milliseconds: 2));
    expect(runtime.playback.startCalls, 1, reason: '200 ms before the bar');

    // Another delay: the old click plays on until the new one takes over.
    await container.read(outputDelayProvider.notifier).set(300);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1890));
    expect(runtime.playback.startCalls, 1);
    expect(runtime.playback.stopCalls, 0);
    await tester.pump(const Duration(milliseconds: 20));
    expect(runtime.playback.startCalls, 2, reason: '300 ms before the bar');
    expect(runtime.playback.lastConfig!.outputDelayMs, 300);
    container.read(metronomeProvider.notifier).stop();
    await tester.pump(const Duration(seconds: 1));
  }, variant: apple);
}
