import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/screens/setlists/gig_override_sheet.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final song = Song(
    id: 's1',
    title: 'Wonderwall',
    artist: 'Oasis',
    ourKey: 'F#m',
    ourBPM: 87,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Future<List<GigOverrideResult?>> open(
    WidgetTester tester, {
    String? keyOverride,
    int? bpmOverride,
    Song? of,
  }) async {
    final results = <GigOverrideResult?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => results.add(
                await showGigOverrideSheet(
                  context: context,
                  song: of ?? song,
                  keyOverride: keyOverride,
                  bpmOverride: bpmOverride,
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
    return results;
  }

  testWidgets('starts from the song and saves only what differs', (
    tester,
  ) async {
    final results = await open(tester);
    expect(find.text('Key & BPM for this gig'), findsOneWidget);
    expect(find.textContaining('the song stays F#m · 87 BPM'), findsOneWidget);
    expect(find.widgetWithText(TextField, '87'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, '87'), '92');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(results.single, (key: null, bpm: 92));
  });

  testWidgets('a song without key or BPM gets a whole sentence', (
    tester,
  ) async {
    await open(
      tester,
      of: Song(
        id: 's2',
        title: 'Bare',
        artist: 'Nobody',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
    expect(
      find.text(
        'Bare has no key or BPM of its own. Changes here are only for this '
        'gig.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('saving the song values sets no override', (tester) async {
    final results = await open(tester);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(results.single, (key: null, bpm: null));
  });

  testWidgets('starts from an existing override and can reset it', (
    tester,
  ) async {
    final results = await open(tester, keyOverride: 'Em', bpmOverride: 92);
    expect(find.widgetWithText(TextField, '92'), findsOneWidget);
    await tester.tap(find.text('Use song values'));
    await tester.pumpAndSettle();
    expect(results.single, (key: null, bpm: null));
  });

  testWidgets('Use song values is disabled with no override', (tester) async {
    final results = await open(tester);
    await tester.tap(find.text('Use song values'));
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    expect(find.text('Key & BPM for this gig'), findsOneWidget);
  });
}
