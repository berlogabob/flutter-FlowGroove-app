import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/setlist_song_row.dart';
import 'package:flowgroove/widgets/tool_button.dart';
import 'package:flowgroove/widgets/unified_item/unified_filter_sort_widget.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// Faults seen on a real phone, where the system font is wider than ours.
void main() {
  Future<void> pump(WidgetTester tester, Widget child, {ThemeData? theme}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: theme ?? MonoPulseTheme.theme,
          home: Scaffold(body: Center(child: child)),
        ),
      );

  testWidgets('typed search text is dark on the white field in both themes', (
    tester,
  ) async {
    for (final theme in [MonoPulseTheme.theme, MonoPulseTheme.lightTheme]) {
      await pump(
        tester,
        UnifiedFilterSortWidget(
          filterText: 'love',
          onFilterChanged: (_) {},
          currentSort: SortOption.alphabetical,
          onSortChanged: (_) {},
        ),
        theme: theme,
      );
      await tester.pumpAndSettle();
      final text = tester.widget<EditableText>(find.byType(EditableText));
      expect(text.style.color, MonoPulseColors.charcoal);
    }
  });

  testWidgets('a key wider than its slot shrinks and is not cut', (
    tester,
  ) async {
    await pump(
      tester,
      const SetlistKeySlot(
        'G#m7b5',
        color: MonoPulseColors.selectionInk,
        background: MonoPulseColors.selection,
      ),
    );
    final key = find.text('G#m7b5');
    expect(tester.widget<Text>(key).overflow, isNot(TextOverflow.ellipsis));
    final slot = tester.getRect(find.byType(SetlistKeySlot));
    final box = tester.getRect(key);
    expect(slot.width, 44);
    expect(box.left, greaterThanOrEqualTo(slot.left));
    expect(box.right, lessThanOrEqualTo(slot.right));
  });

  testWidgets('a tool tile gives its label the full width', (tester) async {
    await pump(
      tester,
      SizedBox(
        width: 158,
        height: 56,
        child: ToolButton(
          icon: Icons.av_timer,
          label: 'Metronome',
          onTap: () {},
        ),
      ),
    );
    final tile = tester.getRect(find.byType(ToolButton));
    final label = tester.getRect(
      find.ancestor(of: find.text('Metronome'), matching: find.byType(Row)),
    );
    expect(find.text('Soon'), findsNothing);
    expect(
      tile.right - label.right,
      lessThanOrEqualTo(MonoPulseSpacing.md + 1),
    );
  });
}
