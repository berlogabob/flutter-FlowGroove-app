import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/widgets/unified_item/adapters/song_item_adapter.dart';
import 'package:flowgroove/widgets/unified_item/unified_item_card.dart';
import 'package:flowgroove/widgets/unified_item/unified_item_list.dart';
import 'package:flowgroove/widgets/unified_item/unified_item_model.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final item = SongItemAdapter(
    Song(
      id: 'song',
      title: 'Song title',
      artist: 'Artist',
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
    ),
  );

  testWidgets('card tap and semantics expose the song', (tester) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    var actionTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnifiedItemCard(
            item: item,
            onTap: () => taps++,
            customActions: [
              IconAction(
                icon: Icons.timer,
                tooltip: 'Metronome',
                semanticLabel: 'Metronome for Song title',
                onPressed: () => actionTaps++,
              ),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('Song title'));
    expect(taps, 1);
    final node = tester.getSemantics(find.text('Song title'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(node.getSemanticsData().hasFlag(SemanticsFlag.isButton), isTrue);
    expect(node.label, contains('Song title'));
    expect(node.label, contains('Artist'));
    expect(find.bySemanticsLabel('Metronome for Song title'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.timer));
    expect(actionTaps, 1);
    expect(taps, 1);
    semantics.dispose();
  });

  testWidgets('list falls back to edit when no tap callback is supplied', (
    tester,
  ) async {
    var edits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnifiedItemList(items: [item], onEdit: (_) => edits++),
        ),
      ),
    );

    await tester.tap(find.text('Song title'));
    expect(edits, 1);
  });

  group('gestures of a list row', () {
    Future<void> pump(
      WidgetTester tester, {
      void Function(int)? onDelete,
      void Function(int, int)? onReorder,
      bool enableReorder = false,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: UnifiedItemList(
            items: [item],
            onDelete: onDelete,
            onReorder: onReorder,
            enableReorder: enableReorder,
          ),
        ),
      ),
    );

    double left(WidgetTester tester) =>
        tester.getTopLeft(find.text('Song title')).dx;

    /// How far the row follows a finger that moves [dx].
    Future<double> swipe(WidgetTester tester, double dx) async {
      final start = left(tester);
      final finger = await tester.startGesture(
        tester.getCenter(find.text('Song title')),
      );
      await finger.moveBy(Offset(dx / 2, 0));
      await finger.moveBy(Offset(dx / 2, 0));
      await tester.pump();
      final moved = left(tester) - start;
      await finger.up();
      await tester.pumpAndSettle();
      return moved;
    }

    testWidgets('a row that cannot be deleted does not swipe', (tester) async {
      await pump(tester);
      expect(await swipe(tester, -200), 0);
    });

    testWidgets('a row swipes to the left only', (tester) async {
      var deletes = 0;
      await pump(tester, onDelete: (_) => deletes++);
      expect(await swipe(tester, 200), 0);
      expect(await swipe(tester, -760), lessThan(0));
      expect(deletes, 1);
    });

    for (final enabled in [false, true]) {
      testWidgets('long press lifts the row: $enabled', (tester) async {
        await pump(tester, onReorder: (_, _) {}, enableReorder: enabled);
        final finger = await tester.startGesture(
          tester.getCenter(find.text('Song title')),
        );
        await tester.pump(const Duration(seconds: 1));
        await finger.moveBy(const Offset(0, 80));
        await tester.pump();
        final top = tester.getTopLeft(find.text('Song title')).dy;
        expect(top > 60, enabled);
        await finger.up();
        await tester.pumpAndSettle();
      });
    }
  });
}
