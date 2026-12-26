import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/screens/songs/components/import_lyrics_dialog.dart';
import 'package:flowgroove/screens/songs/components/song_constructor/widgets/section_card.dart';
import 'package:flowgroove/screens/songs/song_editor_screen.dart';
import 'package:flowgroove/widgets/custom_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  ImportedSong? result;

  Future<void> openEditor(WidgetTester tester) async {
    result = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<ImportedSong>(
                  MaterialPageRoute(
                    builder: (_) => SongEditorScreen(
                      title: 'Test Song',
                      sections: [
                        Section(id: 'v', name: 'Verse', chordChart: '[Am]one'),
                        Section(id: 'c', name: 'Chorus', chordChart: '[C]two'),
                      ],
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder card(String name) => find.widgetWithText(SectionCard, name);
  String chordText(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField)).controller!.text;

  Future<void> swipeAway(WidgetTester tester, String name) async {
    await tester.fling(card(name), const Offset(-600, 0), 2000);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('text typed just before a swipe stays', (tester) async {
    await openEditor(tester);
    final before = chordText(tester);
    // The swipe ends inside the 400 ms before the typed text is read.
    await tester.enterText(
      find.byType(TextField),
      before.replaceAll('[C]two', '[C]two [G]typed'),
    );
    tester
        .widget<Dismissible>(find.byKey(const ValueKey('dismiss_v')))
        .onDismissed!(DismissDirection.endToStart);
    await tester.pumpAndSettle();

    expect(card('Verse'), findsNothing);
    expect(chordText(tester), contains('[C]two [G]typed'));
  });

  testWidgets('a swiped section comes back with Undo', (tester) async {
    await openEditor(tester);
    await swipeAway(tester, 'Verse');
    expect(card('Verse'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(card('Verse'), findsOneWidget);

    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(result!.sections.map((s) => s.id), ['v', 'c']);
    expect(result!.sections.first.chordChart, '[Am]one');
  });

  testWidgets('two swiped sections both come back', (tester) async {
    await openEditor(tester);
    await swipeAway(tester, 'Chorus');
    await swipeAway(tester, 'Verse');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(card('Verse'), findsOneWidget);
    expect(card('Chorus'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Undo leaves with the editor', (tester) async {
    await openEditor(tester);
    await swipeAway(tester, 'Verse');
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(result!.sections.map((s) => s.id), ['c']);
  });

  testWidgets('a section opens with the text typed just before', (
    tester,
  ) async {
    await openEditor(tester);
    await tester.enterText(
      find.byType(TextField),
      chordText(tester).replaceAll('[Am]one', '[Am]one [Dm]typed'),
    );
    await tester.tap(card('Verse'));
    await tester.pumpAndSettle();
    expect(find.text('[Am]one [Dm]typed'), findsOneWidget);
  });

  testWidgets('a paste with details only lands, the map stays', (tester) async {
    await openEditor(tester);

    await tester.tap(find.text('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import lyrics & chords'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      '{title: New name}\n{key: Dm}\n{tempo: 99}',
    );
    await tester.pump();
    await tester.tap(find.widgetWithText(CustomButton, 'Import'));
    await tester.pumpAndSettle();

    // Nothing to replace: no question about the map.
    expect(find.text('You already have a song map'), findsNothing);
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(result!.title, 'New name');
    expect(result!.ourKey, 'Dm');
    expect(result!.ourBpm, 99);
    expect(result!.sections.map((s) => s.id), ['v', 'c']);
  });
}
