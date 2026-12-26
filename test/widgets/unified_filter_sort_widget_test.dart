import 'package:flowgroove/widgets/unified_item/unified_filter_sort_widget.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('the search box empties when the filter is cleared', (
    tester,
  ) async {
    Widget app(String? filter) => MaterialApp(
      home: Scaffold(
        body: UnifiedFilterSortWidget(
          currentSort: SortOption.alphabetical,
          onSortChanged: (_) {},
          onFilterChanged: (_) {},
          filterText: filter,
        ),
      ),
    );
    await tester.pumpWidget(app('abc'));
    expect(find.text('abc'), findsOneWidget);
    await tester.pumpWidget(app(''));
    expect(find.text('abc'), findsNothing);
  });

  testWidgets('a screen reader hears the search box once', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnifiedFilterSortWidget(
            currentSort: SortOption.alphabetical,
            onSortChanged: (_) {},
            onFilterChanged: (_) {},
            filterText: 'abc',
            hintText: 'Search bands...',
          ),
        ),
      ),
    );
    final node = tester.getSemantics(find.byType(TextField));
    expect(node.label, 'Search bands...');
    semantics.dispose();
  });
}
