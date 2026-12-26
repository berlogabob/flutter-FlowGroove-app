import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/song_constructor.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/widgets/edit_section_dialog.dart';
import 'package:flowgroove/widgets/app_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final sheet = find.byType(EditSectionDialog);

  Future<void> open(WidgetTester tester, {int duration = 2}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SongConstructor(
            initialSections: [
              Section(id: '1', name: 'Verse', duration: duration),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Verse'));
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);
  }

  Finder chords() => find.widgetWithText(TextFormField, 'Am C G');

  final waysOut = <String, Future<void> Function(WidgetTester)>{
    'a tap outside': (tester) => tester.tapAt(const Offset(10, 5)),
    'Back': (tester) => tester.binding.handlePopRoute(),
    'Close': (tester) => tester.tap(find.byTooltip('Close')),
  };

  for (final MapEntry(key: way, value: leave) in waysOut.entries) {
    testWidgets('$way asks before typed text is dropped', (tester) async {
      await open(tester);
      await tester.enterText(chords(), 'capo 2');
      await tester.pump();
      await leave(tester);
      await tester.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(find.text('Discard changes?'), findsOneWidget);

      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.text('capo 2'), findsOneWidget);

      await leave(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
    });

    testWidgets('$way closes at once when nothing changed', (tester) async {
      await open(tester);
      await leave(tester);
      await tester.pumpAndSettle();
      expect(sheet, findsNothing);
      expect(find.text('Discard changes?'), findsNothing);
    });
  }

  testWidgets('a swipe down closes the sheet only when nothing changed', (
    tester,
  ) async {
    Future<void> swipe() async {
      await tester.fling(find.byType(SheetHandle), const Offset(0, 500), 2000);
      await tester.pumpAndSettle();
    }

    await open(tester);
    await tester.enterText(chords(), 'capo 2');
    await tester.pump();
    await swipe();
    expect(find.text('capo 2'), findsOneWidget);

    await tester.enterText(chords(), '');
    await tester.pump();
    await swipe();
    expect(sheet, findsNothing);
  });

  testWidgets('Save closes without a question', (tester) async {
    await open(tester);
    await tester.enterText(chords(), 'capo 2');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(find.text('Discard changes?'), findsNothing);
  });

  testWidgets('a length above 4 is shown, until another one is picked', (
    tester,
  ) async {
    await open(tester, duration: 8);
    expect(find.widgetWithText(TextFormField, '8'), findsOneWidget);
    await tester.tap(find.widgetWithText(ElevatedButton, '3'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, '8'), findsNothing);
  });
}
