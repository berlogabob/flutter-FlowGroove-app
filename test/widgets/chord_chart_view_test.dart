import 'package:flowgroove/widgets/chord_chart_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> show(WidgetTester tester, String chart) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: ChordChartView(chart: chart)),
    ),
  );

  testWidgets('neighbouring chords stay apart', (tester) async {
    for (final chart in ['[G][C]', '[G]I[C]am']) {
      await show(tester, chart);
      final gap =
          tester.getTopLeft(find.text('C')).dx -
          tester.getTopRight(find.text('G')).dx;
      expect(gap, greaterThan(0), reason: chart);
    }
  });

  testWidgets('a word longer than its chord is not split', (tester) async {
    await show(tester, '[G]Twinkle[C]star');
    expect(
      tester.getTopLeft(find.text('star')).dx,
      tester.getTopRight(find.text('Twinkle')).dx,
    );
  });
}
