import 'dart:ui' show Tristate;

import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/screens/songs/song_cluster_merge_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Song _song(String id, {required int bpm}) => Song(
  id: id,
  title: 'Same Title',
  artist: 'Same Artist',
  ourBPM: bpm,
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

Future<void> _pump(WidgetTester tester, List<Song> songs) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(360, 1200);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(home: SongClusterMergeScreen(songs: songs)),
    ),
  );
}

void main() {
  testWidgets('three versions are all on screen; equal fields are hidden', (
    tester,
  ) async {
    await _pump(tester, [
      _song('1', bpm: 101),
      _song('2', bpm: 102),
      _song('3', bpm: 103),
    ]);
    for (final bpm in ['101', '102', '103']) {
      final rect = tester.getRect(find.textContaining(bpm));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(360));
    }
    expect(find.text('Title'), findsNothing);
    expect(find.text('Artist'), findsNothing);
    expect(
      find.text('Fields that are the same in every version are not shown.'),
      findsOneWidget,
    );
  });

  testWidgets('identical songs say so', (tester) async {
    await _pump(tester, [_song('1', bpm: 100), _song('2', bpm: 100)]);
    expect(find.text('These songs have the same details.'), findsOneWidget);
    expect(find.textContaining('Version 1'), findsNothing);
  });

  testWidgets('a value only a copy has is picked and survives Merge', (
    tester,
  ) async {
    final keeper = Song(
      id: '1',
      title: 'Same Title',
      artist: 'Same Artist',
      createdAt: DateTime(2023),
      updatedAt: DateTime(2023),
    );
    final copy = keeper.copyWith(
      id: '2',
      createdAt: DateTime(2024),
      notes: 'Count in four',
      originalKey: 'Em',
      ourBPM: 96,
      sections: [
        Section(id: 's', name: 'Verse', duration: 4, chordChart: '[Em]La'),
      ],
    );
    Song? merged;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              merged = await Navigator.of(context).push<Song>(
                MaterialPageRoute(
                  builder: (_) => SongClusterMergeScreen(songs: [keeper, copy]),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Merge'));
    await tester.pumpAndSettle();

    expect(merged!.id, '1');
    expect(merged!.notes, 'Count in four');
    expect(merged!.originalKey, 'Em');
    expect(merged!.ourBPM, 96);
    expect(merged!.sections.single.chordChart, '[Em]La');
  });

  testWidgets('a screen reader hears which version is picked', (tester) async {
    await _pump(tester, [_song('1', bpm: 101), _song('2', bpm: 102)]);
    bool picked(String bpm) =>
        tester
            .getSemantics(find.textContaining(bpm))
            .flagsCollection
            .isSelected ==
        Tristate.isTrue;
    final before = picked('101');
    expect(picked('102'), !before);
    await tester.tap(find.textContaining(before ? '102' : '101'));
    await tester.pumpAndSettle();
    expect(picked('101'), !before);
    expect(picked('102'), before);
  });
}
