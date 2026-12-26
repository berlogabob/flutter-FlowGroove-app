import 'dart:math' as math;

import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/widgets/metronome/central_tempo_circle.dart';
import 'package:flowgroove/widgets/metronome/tempo_dial_scale.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/metronome_test_runtime.dart';

void main() {
  late ProviderContainer container;
  late MetronomeTestRuntime runtime;

  setUp(() {
    runtime = MetronomeTestRuntime();
    container = ProviderContainer(overrides: runtime.overrides);
  });

  tearDown(() async {
    container.dispose();
    await runtime.dispose();
  });

  Future<void> pumpDial(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox.square(
                dimension: 300,
                child: CentralTempoCircle(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Offset globalPointFor(WidgetTester tester, int bpm) {
    final rect = tester.getRect(find.byKey(const Key('tempo-dial')));
    final angle = TempoDialScale.bpmToAngle(bpm);
    return rect.center +
        Offset(math.cos(angle), math.sin(angle)) * (rect.width / 2 - 20);
  }

  testWidgets('ring tap does not jump the BPM (F17)', (tester) async {
    await pumpDial(tester);
    final before = container.read(metronomeProvider).bpm;

    await tester.tapAt(globalPointFor(tester, 320));
    await tester.pump();

    expect(container.read(metronomeProvider).bpm, before);
  });

  testWidgets('a drag that starts away from the knob is ignored (F17)', (
    tester,
  ) async {
    await pumpDial(tester);
    final before = container.read(metronomeProvider).bpm;

    final gesture = await tester.startGesture(globalPointFor(tester, 320));
    await gesture.moveTo(globalPointFor(tester, 200));
    await gesture.up();
    await tester.pump();

    expect(container.read(metronomeProvider).bpm, before);
  });

  testWidgets(
    'clockwise drag increases and counterclockwise drag decreases BPM',
    (tester) async {
      await pumpDial(tester);

      container.read(metronomeProvider.notifier).setBpm(80);
      await tester.pump();
      final gesture = await tester.startGesture(globalPointFor(tester, 80));
      for (var bpm = 90; bpm <= 320; bpm += 10) {
        await gesture.moveTo(globalPointFor(tester, bpm));
      }
      await gesture.up();
      await tester.pump();
      expect(container.read(metronomeProvider).bpm, closeTo(320, 1));

      final reverseGesture = await tester.startGesture(
        globalPointFor(tester, 320),
      );
      for (var bpm = 310; bpm >= 80; bpm -= 10) {
        await reverseGesture.moveTo(globalPointFor(tester, bpm));
      }
      await reverseGesture.up();
      await tester.pump();
      expect(container.read(metronomeProvider).bpm, closeTo(80, 1));
    },
  );

  testWidgets(
    'knob drag beats an ancestor scroll view; elsewhere scrolls (F17)',
    (tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ListView(
                controller: controller,
                children: const [
                  SizedBox.square(dimension: 300, child: CentralTempoCircle()),
                  SizedBox(height: 2000),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      container.read(metronomeProvider.notifier).setBpm(123);
      await tester.pump();

      final knob = globalPointFor(tester, 123);
      final gesture = await tester.startGesture(knob);
      for (var bpm = 125; bpm <= 160; bpm += 5) {
        await gesture.moveTo(globalPointFor(tester, bpm));
      }
      await gesture.up();
      await tester.pump();
      expect(container.read(metronomeProvider).bpm, closeTo(160, 2));
      expect(controller.offset, 0);

      final away = globalPointFor(tester, 320);
      await tester.dragFrom(away, const Offset(0, -200));
      await tester.pump();
      expect(controller.offset, greaterThan(0));
      expect(container.read(metronomeProvider).bpm, closeTo(160, 2));
    },
  );

  testWidgets('center and bottom gap do not update BPM', (tester) async {
    await pumpDial(tester);
    container.read(metronomeProvider.notifier).setBpm(222);
    await tester.pump();
    final rect = tester.getRect(find.byKey(const Key('tempo-dial')));

    final centerDrag = await tester.startGesture(rect.center);
    await centerDrag.moveBy(const Offset(5, 5));
    await centerDrag.up();
    final gapDrag = await tester.startGesture(
      Offset(rect.center.dx, rect.bottom - 10),
    );
    await gapDrag.moveBy(const Offset(5, 0));
    await gapDrag.up();
    await tester.pump();

    expect(container.read(metronomeProvider).bpm, 222);
  });

  testWidgets('center tap opens numeric input', (tester) async {
    await pumpDial(tester);
    final rect = tester.getRect(find.byKey(const Key('tempo-dial')));

    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();

    expect(find.text('Set BPM'), findsOneWidget);
    expect(find.text('1-400 BPM'), findsOneWidget);
  });

  testWidgets('external BPM changes reposition the indicator immediately', (
    tester,
  ) async {
    await pumpDial(tester);

    container.read(metronomeProvider.notifier).setBpm(320);
    await tester.pump();

    final paints = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
    final painter = paints
        .map((paint) => paint.painter)
        .whereType<TempoDialPainter>()
        .single;
    expect(painter.bpm, 320);
    expect(find.text('320'), findsOneWidget);
  });

  testWidgets('BPM sub-label shows double-time hint at/above 240', (
    tester,
  ) async {
    await pumpDial(tester);

    expect(find.text('BPM'), findsOneWidget);
    expect(find.text('BPM · double-time?'), findsNothing);

    container.read(metronomeProvider.notifier).setBpm(240);
    await tester.pump();

    expect(find.text('BPM'), findsNothing);
    expect(find.text('BPM · double-time?'), findsOneWidget);
  });

  testWidgets('does not scale or pop the dial while playing', (tester) async {
    await pumpDial(tester);

    container.read(metronomeProvider.notifier).start();
    runtime.playback.emitTick(0);
    await tester.pump();

    final dial = find.byKey(const Key('tempo-dial'));
    expect(
      find.descendant(of: dial, matching: find.byType(AnimatedBuilder)),
      findsNothing,
    );
    expect(
      find.descendant(of: dial, matching: find.byType(Transform)),
      findsNothing,
    );
  });

  testWidgets('a drag on through the gap stays at the end of the range', (
    tester,
  ) async {
    await pumpDial(tester);
    int bpm() => container.read(metronomeProvider).bpm;
    final rect = tester.getRect(find.byKey(const Key('tempo-dial')));
    Offset at(double angle) =>
        rect.center +
        Offset(math.cos(angle), math.sin(angle)) * (rect.width / 2 - 20);
    const step = math.pi / 12;
    const top =
        TempoDialScale.startAngle + TempoDialScale.sweepAngle; // 400 BPM

    container.read(metronomeProvider.notifier).setBpm(390);
    await tester.pump();
    final up = await tester.startGesture(globalPointFor(tester, 390));
    // Through the gap and most of the way round the scale again.
    for (var i = 0; i <= 18; i++) {
      await up.moveTo(at(top + i * step));
      expect(bpm(), 400, reason: 'step $i');
    }
    // Back the same way: the knob follows the finger again.
    for (var i = 18; i >= -4; i--) {
      await up.moveTo(at(top + i * step));
    }
    expect(bpm(), closeTo(320, 1));
    await up.up();

    container.read(metronomeProvider.notifier).setBpm(10);
    await tester.pump();
    final down = await tester.startGesture(globalPointFor(tester, 10));
    for (var i = 0; i <= 12; i++) {
      await down.moveTo(at(TempoDialScale.startAngle - i * step));
    }
    expect(bpm(), 1);
    await down.up();
  });
}
