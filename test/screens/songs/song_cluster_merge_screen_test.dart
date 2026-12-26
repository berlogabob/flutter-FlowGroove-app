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
}
