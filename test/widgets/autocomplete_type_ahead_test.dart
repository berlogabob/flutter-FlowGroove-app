import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/musicbrainz_error.dart';
import 'package:flowgroove/models/musicbrainz_recording.dart';
import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/song_autocomplete_provider.dart';
import 'package:flowgroove/repositories/canonical_song_repository.dart';
import 'package:flowgroove/services/musicbrainz_service.dart';
import 'package:flowgroove/widgets/autocomplete_type_ahead.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Catalog implements CanonicalSongRepository {
  List<String> titles = ['Zombie', 'Zombie Nation'];

  @override
  Future<List<CanonicalSong>> search({
    required String query,
    int limit = 20,
  }) async => [
    for (final title in titles)
      CanonicalSong(id: title, title: title, artist: 'Band'),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _MusicBrainz extends MusicBrainzService {
  Exception? error;

  @override
  Future<List<MusicBrainzRecording>> searchRecording({
    required String title,
    String? artist,
    int limit = 10,
    int offset = 0,
  }) async {
    final error = this.error;
    if (error != null) throw error;
    return [];
  }
}

void main() {
  late _Catalog catalog;
  late _MusicBrainz musicBrainz;
  late List<SongSuggestion> picked;

  Future<void> search(WidgetTester tester, String text) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          canonicalSongRepositoryProvider.overrideWithValue(catalog),
          musicBrainzServiceProvider.overrideWithValue(musicBrainz),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AutocompleteTypeAhead(onSuggestionSelected: picked.add),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  setUp(() {
    catalog = _Catalog();
    musicBrainz = _MusicBrainz();
    picked = [];
  });

  testWidgets('arrow keys and Enter pick a suggestion', (tester) async {
    await search(tester, 'zombie');

    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.enter);

    expect(picked.map((s) => s.title), ['Zombie']);
    // The list stays closed, also after the cursor moves.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Zombie Nation'), findsNothing);
  });

  testWidgets('a search with no matches says so', (tester) async {
    catalog.titles = [];
    await search(tester, 'zombie');

    expect(find.text('No songs found'), findsOneWidget);
  });

  testWidgets('a failed search says so', (tester) async {
    catalog.titles = [];
    musicBrainz.error = const NetworkError();
    await search(tester, 'zombie');

    expect(find.text('Search failed'), findsOneWidget);
  });

  testWidgets('one source failing still shows what the other found', (
    tester,
  ) async {
    musicBrainz.error = const NetworkError();
    await search(tester, 'zombie');

    expect(find.text('Zombie'), findsOneWidget);
    expect(find.text('Search failed'), findsNothing);
  });

  testWidgets('a picked song leaves no empty-result message', (tester) async {
    await search(tester, 'zombie');
    await tester.tap(find.text('Zombie Nation'));
    await tester.pumpAndSettle();

    expect(picked.map((s) => s.title), ['Zombie Nation']);
    expect(find.text('No songs found'), findsNothing);
  });
}
