import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/widgets/performance_sheet_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const frame = Duration(milliseconds: 16);

  Future<ScrollPosition> pumpSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PerformanceSheetView(
            sections: [
              Section(
                id: 's1',
                name: 'Verse',
                chordChart: List.filled(80, '[Am]line [G]of words').join('\n'),
              ),
            ],
          ),
        ),
      ),
    );
    return tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
  }

  testWidgets('a drag during auto-scroll moves the sheet and scrolling goes on '
      'from there', (tester) async {
    final position = await pumpSheet(tester);
    await tester.tap(find.byTooltip('Auto-scroll'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final before = position.pixels;
    expect(before, greaterThan(0));

    final finger = await tester.startGesture(
      tester.getCenter(find.byType(ListView)),
    );
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(0, -30));
      await tester.pump(frame);
    }
    final dragged = position.pixels;
    expect(dragged, greaterThan(before + 200));

    // A finger that rests on the sheet holds it still.
    await tester.pump(const Duration(seconds: 1));
    expect(position.pixels, dragged);

    await finger.up();
    await tester.pump(frame);
    final released = position.pixels;
    expect(released, closeTo(dragged, 5));
    for (var i = 0; i < 60; i++) {
      await tester.pump(frame);
    }
    expect(position.pixels, greaterThan(released + 20));
    expect(position.pixels, lessThan(released + 60));
    expect(find.byTooltip('Pause scroll'), findsOneWidget);
  });

  testWidgets('a flick during auto-scroll runs out, then scrolling goes on', (
    tester,
  ) async {
    final position = await pumpSheet(tester);
    await tester.tap(find.byTooltip('Auto-scroll'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.fling(find.byType(ListView), const Offset(0, -200), 1500);
    final released = position.pixels;
    for (var i = 0; i < 20; i++) {
      await tester.pump(frame);
    }
    expect(position.pixels, greaterThan(released + 100));

    for (var i = 0; i < 200; i++) {
      await tester.pump(frame);
    }
    final settled = position.pixels;
    await tester.pump(const Duration(seconds: 1));
    expect(position.pixels, closeTo(settled + 35, 5));
  });
}
