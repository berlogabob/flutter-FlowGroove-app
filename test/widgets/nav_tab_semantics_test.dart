import 'package:flowgroove/widgets/bottom_nav_or_action_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  // UX audit P3-4: the Menu badge dot was invisible to screen readers.
  testWidgets('Menu tab announces its badge and that it opens a menu', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NavTab(
            item: const (
              icon: Icons.more_horiz,
              selectedIcon: Icons.more_horiz,
              label: 'Menu',
            ),
            selected: false,
            showBadge: true,
            opensMenu: true,
            onTap: () {},
          ),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byType(NavTab)),
      containsSemantics(
        label: 'Menu',
        value: 'This screen has actions',
        hint: 'Opens menu',
        isButton: true,
      ),
    );
    handle.dispose();
  });
}
