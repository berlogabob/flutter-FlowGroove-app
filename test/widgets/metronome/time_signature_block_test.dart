import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/widgets/metronome/time_signature_block.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/metronome_test_runtime.dart';

void main() {
  Future<void> pumpBlock(WidgetTester tester, {required double width}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 800)),
          child: ProviderScope(
            overrides: buildMetronomeTestOverrides(
              overrideMetronomeProvider: true,
            ),
            child: const Scaffold(body: Center(child: TimeSignatureBlock())),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> tapNTimes(WidgetTester tester, Key key, int count) async {
    for (var index = 0; index < count; index += 1) {
      await tester.tap(find.byKey(key));
      await tester.pump();
    }
  }

  void expectMainDots(int count) {
    for (var index = 0; index < count; index += 1) {
      expect(find.byKey(Key('main_beat_dot_$index')), findsOneWidget);
      expect(find.bySemanticsLabel('Main beat ${index + 1}'), findsOneWidget);
    }
  }

  void expectSubdivisionDots(int count) {
    for (var index = 0; index < count; index += 1) {
      expect(find.byKey(Key('subdivision_dot_$index')), findsOneWidget);
      expect(find.bySemanticsLabel('Subdivision ${index + 1}'), findsOneWidget);
    }
  }

  testWidgets('a line marks the picked beat and its place is always kept', (
    tester,
  ) async {
    await pumpBlock(tester, width: 375);
    Finder line(int beat) => find.descendant(
      of: find.byKey(Key('main_beat_dot_$beat')),
      matching: find.byKey(const Key('picked_beat_line')),
    );
    List<int> marked() => [
      for (var i = 0; i < 4; i++)
        if ((tester.widget<Container>(line(i)).decoration! as BoxDecoration)
                .color !=
            Colors.transparent)
          i,
    ];
    List<Rect> places() => [
      for (var i = 0; i < 4; i++) tester.getRect(line(i)),
    ];

    expect(marked(), [0]);
    final before = places();
    await tester.longPress(find.byKey(const Key('main_beat_dot_2')));
    await tester.pump();
    expect(marked(), [2]);
    expect(places(), before);
    expect(
      find.descendant(
        of: find.byKey(const Key('subdivision_dot_0')),
        matching: find.byKey(const Key('picked_beat_line')),
      ),
      findsNothing,
    );
  });

  group('TimeSignatureBlock dot rows', () {
    for (final width in <double>[320, 375, 400]) {
      testWidgets('default 4/4 shows 4 main dots at ${width.toInt()} px', (
        tester,
      ) async {
        await pumpBlock(tester, width: width);

        expect(find.text('Beats'), findsNothing);
        expect(find.text('Subdivision'), findsNothing);
        expectMainDots(4);
        expect(
          tester.getCenter(find.byKey(const Key('main_beat_dot_3'))).dy,
          tester.getCenter(find.byKey(const Key('main_beat_dot_0'))).dy,
        );
        expect(find.byKey(const Key('main_beat_dot_4')), findsNothing);
        expect(find.byKey(const Key('main-beat-strip-scroll')), findsNothing);
      });

      testWidgets('6 beats fit before scrolling at ${width.toInt()} px', (
        tester,
      ) async {
        await pumpBlock(tester, width: width);
        await tapNTimes(tester, const Key('main-beats-increment'), 2);

        expectMainDots(6);
        expect(find.byKey(const Key('main_beat_dot_6')), findsNothing);
        expect(find.byKey(const Key('main-beat-strip-scroll')), findsNothing);
      });
    }

    testWidgets('main beat row keeps all 12 dots visible at 400 px', (
      tester,
    ) async {
      await pumpBlock(tester, width: 400);
      await tapNTimes(tester, const Key('main-beats-increment'), 8); // 4 -> 12

      expectMainDots(12);
      expect(find.byKey(const Key('main-beat-strip-scroll')), findsNothing);
    });

    testWidgets('no main dot is ever dropped, even at 320 px', (tester) async {
      await pumpBlock(tester, width: 320);
      await tapNTimes(tester, const Key('main-beats-increment'), 8); // 4 -> 12

      // The design never hides a beat: all 12 stay in the tree (fitting, or
      // scrollable as the narrow-screen safety net).
      expectMainDots(12);
    });

    testWidgets('subdivision row fits 6 dots without scrolling', (
      tester,
    ) async {
      await pumpBlock(tester, width: 320);
      await tapNTimes(tester, const Key('subdivisions-increment'), 5); // 1 -> 6

      expectSubdivisionDots(6);
      expect(find.byKey(const Key('subdivision_dot_6')), findsNothing);
      expect(find.byKey(const Key('subdivision-strip-scroll')), findsNothing);
    });

    testWidgets('subdivision row keeps all 12 dots visible at 400 px', (
      tester,
    ) async {
      await pumpBlock(tester, width: 400);
      await tapNTimes(tester, const Key('subdivisions-increment'), 11); // 1->12

      expectSubdivisionDots(12);
      expect(find.byKey(const Key('subdivision-strip-scroll')), findsNothing);
    });
  });

  testWidgets('a screen reader hears each mode and names the count buttons', (
    tester,
  ) async {
    await pumpBlock(tester, width: 400);
    Finder dot(String key) => find.byKey(Key(key));

    expect(
      tester.getSemantics(dot('main_beat_dot_1')),
      isSemantics(label: 'Main beat 2', value: 'Normal', isButton: true),
    );
    await tester.tap(dot('main_beat_dot_1'));
    await tester.pump();
    expect(
      tester.getSemantics(dot('main_beat_dot_1')),
      isSemantics(label: 'Main beat 2', value: 'Accent', isSelected: true),
    );
    expect(
      tester.getSemantics(dot('subdivision_dot_0')),
      isSemantics(label: 'Subdivision 1', value: 'Accent', isEnabled: true),
    );

    for (final (key, label, value) in [
      ('main-beats-decrement', 'Remove beat', ''),
      ('main-beats-increment', 'Add beat', '4'),
      ('subdivisions-increment', 'Add subdivision', '1'),
    ]) {
      expect(
        tester.getSemantics(dot(key)),
        isSemantics(
          label: label,
          value: value,
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
    }
    expect(
      tester.getSemantics(dot('subdivisions-decrement')),
      isSemantics(label: 'Remove subdivision', isEnabled: false),
    );
  });

  testWidgets('the picked beat keeps the subdivision row, playing or not', (
    tester,
  ) async {
    await pumpBlock(tester, width: 400);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(TimeSignatureBlock)),
    );
    final metronome = container.read(metronomeProvider.notifier);
    metronome.setRegularBeats(2);
    await tester.pump();
    List<BeatMode> beat(int index) =>
        container.read(metronomeProvider).beatModes[index];

    // Stopped: hold picks beat 3 without changing it.
    await tester.longPress(find.byKey(const Key('main_beat_dot_2')));
    await tester.pump();
    expect(container.read(metronomeProvider).beatModes, isEmpty);
    await tester.tap(find.byKey(const Key('subdivision_dot_1')));
    await tester.pump();
    expect(beat(2), [BeatMode.normal, BeatMode.accent]);
    expect(
      tester.getSemantics(find.byKey(const Key('subdivision_dot_1'))),
      isSemantics(value: 'Accent'),
    );

    // Playing: the sounding beat does not take over the row.
    metronome.start();
    await tester.pump();
    await tester.tap(find.byKey(const Key('subdivision_dot_1')));
    await tester.pump();
    expect(beat(2), [BeatMode.normal, BeatMode.silent]);
    metronome.stop();
    await tester.pump();

    // Fewer beats: the pick stays inside the bar.
    metronome.setAccentBeats(2);
    await tester.pump();
    await tester.tap(find.byKey(const Key('subdivision_dot_0')));
    await tester.pump();
    expect(beat(1)[0], BeatMode.accent);
  });
}
