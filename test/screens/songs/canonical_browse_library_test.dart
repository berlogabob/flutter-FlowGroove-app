import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/canonical_song_repository.dart';
import 'package:flowgroove/screens/songs/canonical_browse_screen.dart';
import 'package:flowgroove/utils/canonical_import.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Catalog implements CanonicalSongRepository {
  _Catalog(this.songs);
  final List<CanonicalSong> songs;

  @override
  Future<List<CanonicalSong>> search({
    required String query,
    int limit = 20,
  }) async => songs;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  final owned = CanonicalSong(id: 'c1', title: 'Hey Joe', artist: 'Band');
  final other = CanonicalSong(id: 'c2', title: 'Hey Jude', artist: 'Band');

  testWidgets('a song already in the library cannot be added again', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          canonicalSongRepositoryProvider.overrideWithValue(
            _Catalog([owned, other]),
          ),
          songsProvider.overrideWith(
            (ref) => Stream<List<Song>>.value([canonicalToSong(owned)]),
          ),
        ],
        child: const MaterialApp(home: CanonicalBrowseScreen()),
      ),
    );

    await tester.enterText(find.byType(TextField), 'hey');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Add'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(ListTile, 'Hey Joe'),
        matching: find.byIcon(Icons.check_circle),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a library that could not be loaded says so and offers no Add', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          canonicalSongRepositoryProvider.overrideWithValue(_Catalog([owned])),
          songsProvider.overrideWith(
            (ref) => Stream<List<Song>>.error(Exception('offline')),
          ),
        ],
        child: const MaterialApp(home: CanonicalBrowseScreen()),
      ),
    );

    await tester.enterText(find.byType(TextField), 'hey');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.textContaining('Could not load your songs.'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Add'), findsNothing);
  });
}
