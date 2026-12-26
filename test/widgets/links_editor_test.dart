import 'package:flowgroove/models/link.dart';
import 'package:flowgroove/screens/songs/components/links_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<List<Link>> openDialog(WidgetTester tester) async {
    final added = <Link>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinksEditor(
            links: const [],
            onAddLink: added.add,
            onRemoveLink: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    return added;
  }

  Finder inDialog(Finder finder) =>
      find.descendant(of: find.byType(AlertDialog), matching: finder);

  Future<void> add(WidgetTester tester, String url) async {
    await tester.enterText(inDialog(find.byType(TextFormField)), url);
    await tester.tap(inDialog(find.text('Add')));
    await tester.pumpAndSettle();
  }

  for (final (typed, saved) in [
    ('  https://example.com/a?b=c ', 'https://example.com/a?b=c'),
    ('example.com/tabs', 'https://example.com/tabs'),
    ('example.com:8080/tabs', 'https://example.com:8080/tabs'),
    ('HTTP://example.com', 'HTTP://example.com'),
    ('https://пример.рф/песня', 'https://пример.рф/песня'),
  ]) {
    testWidgets('"$typed" is saved as a web address', (tester) async {
      final added = await openDialog(tester);
      await add(tester, typed);
      expect(added.single.url, saved);
      expect(find.byType(AlertDialog), findsNothing);
    });
  }

  testWidgets('text that is no web address is not added', (tester) async {
    final added = await openDialog(tester);
    for (final typed in [
      ' ',
      'see my notes',
      'youtube',
      'https://',
      'https://a b.com',
      'mailto:a@example.com',
      'javascript://example.com/x',
      'example..com',
    ]) {
      await add(tester, typed);
      expect(added, isEmpty, reason: typed);
      expect(find.text('Enter a web address'), findsOneWidget, reason: typed);
    }
    await add(tester, 'example.com');
    expect(added.single.url, 'https://example.com');
  });

  testWidgets('the typed address and type survive a rebuild of the dialog', (
    tester,
  ) async {
    final added = await openDialog(tester);
    await tester.tap(inDialog(find.text('YouTube Original')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Drums').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      inDialog(find.byType(TextFormField)),
      'https://example.com',
    );
    // What a turned phone or a theme change does to an open dialog.
    final route = ModalRoute.of(tester.element(find.byType(AlertDialog)))!;
    // ignore: invalid_use_of_protected_member
    route.changedInternalState();
    await tester.pumpAndSettle();

    expect(find.text('https://example.com'), findsOneWidget);
    await tester.tap(inDialog(find.text('Add')));
    await tester.pumpAndSettle();
    expect(added.single.type, Link.typeDrums);
  });
}
