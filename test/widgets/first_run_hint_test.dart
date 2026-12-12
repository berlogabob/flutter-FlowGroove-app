import 'package:flowgroove/widgets/first_run_hint.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: FirstRunHint(tips: FirstRunTips.songs)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows tips one at a time and remembers dismissals', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await pump(tester);
    expect(find.text(FirstRunTips.songGestures.text), findsOneWidget);
    expect(find.text(FirstRunTips.quickAction.text), findsNothing);

    await tester.tap(find.byTooltip('Got it'));
    await tester.pumpAndSettle();
    expect(find.text(FirstRunTips.songGestures.text), findsNothing);
    expect(find.text(FirstRunTips.quickAction.text), findsOneWidget);

    await tester.tap(find.byTooltip('Got it'));
    await tester.pumpAndSettle();
    expect(find.byType(Card), findsNothing);
    expect(find.text(FirstRunTips.quickAction.text), findsNothing);

    // A fresh mount reads the stored state: nothing comes back.
    await tester.pumpWidget(const SizedBox());
    await pump(tester);
    expect(find.text(FirstRunTips.songGestures.text), findsNothing);
    expect(find.text(FirstRunTips.quickAction.text), findsNothing);
  });
}
