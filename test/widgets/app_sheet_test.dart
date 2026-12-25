import 'package:flowgroove/screens/songs/song_duplicates_screen.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flowgroove/widgets/app_menu_sheet.dart';
import 'package:flowgroove/widgets/app_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../design_render/fixtures.dart';
import '../helpers/routed_test_harness.dart';

Future<GoRouter> _pumpSongs(WidgetTester tester) async {
  final router = await pumpRoutedTestApp(
    tester,
    initialLocation: '/main/songs',
    overrides: renderOverrides(key: 'songs'),
    productionRoutes: true,
  );
  await tester.pumpAndSettle();
  return router;
}

/// The app menu on a page pushed over the songs tab.
Future<GoRouter> _openMenuOnPushedPage(WidgetTester tester) async {
  final router = await _pumpSongs(tester);
  router.pushNamed('song-duplicates').ignore();
  await tester.pumpAndSettle();
  showAppMenuSheet(
    tester.element(find.byType(SongDuplicatesScreen)),
    title: 'Sheet title',
    items: const [],
  ).ignore();
  await tester.pumpAndSettle();
  expect(find.text('Sheet title'), findsOneWidget);
  return router;
}

void main() {
  testWidgets('system back closes only the sheet', (tester) async {
    await _openMenuOnPushedPage(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Sheet title'), findsNothing);
    expect(find.byType(SongDuplicatesScreen), findsOneWidget);
  });

  testWidgets('a sheet leaves with the page that opened it', (tester) async {
    final router = await _openMenuOnPushedPage(tester);

    // What the browser's back does: the location changes under the sheet.
    router.go('/main/songs');
    await tester.pumpAndSettle();

    expect(find.text('Sheet title'), findsNothing);
  });

  testWidgets('a sheet covers the bottom bar', (tester) async {
    await _pumpSongs(tester);
    final menu = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.hint == 'Opens menu',
    );
    expect(menu.hitTestable(), findsOneWidget);

    await tester.tap(menu);
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(menu.hitTestable(), findsNothing);
  });

  testWidgets('a message raised inside a sheet is drawn over it', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppSheet<void>(
                context: context,
                builder: (sheetContext) => TextButton(
                  onPressed: () => showAppSnackBar(sheetContext, 'Too short'),
                  child: const Text('save'),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('save'));
    await tester.pumpAndSettle();

    // Not handed to the page's Scaffold, which is under the sheet.
    expect(
      find.ancestor(
        of: find.text('Too short'),
        matching: find.byType(Scaffold),
      ),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Too short'), findsNothing);
  });
}
