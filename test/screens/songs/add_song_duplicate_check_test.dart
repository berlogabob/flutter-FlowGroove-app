import 'dart:async';

import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/song_form_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/add_song_app.dart';
import '../../helpers/fake_song_repository.dart';
import '../../helpers/field_finders.dart';

void main() {
  late FakeSongRepository repo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    repo = FakeSongRepository();
  });

  Song stored(String id) => Song(
    id: id,
    title: 'Wonderwall',
    artist: 'Oasis',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Future<void> type(WidgetTester tester) async {
    await tester.enterText(
      fieldLabelled(TextFormField, 'Title *'),
      'Wonderwall',
    );
    await tester.enterText(fieldLabelled(TextFormField, 'Artist'), 'Oasis');
    await tester.pump();
  }

  final warning = find.text('Similar Song Exists');
  final homePage = find.text('home page');

  testWidgets('Save still works when the library cannot be read', (
    tester,
  ) async {
    await openAddSong(tester, repo);
    await type(tester);
    repo.readError = ApiError.network();
    await tester.tap(find.text('Save Song'));
    await tester.pumpAndSettle();

    expect(repo.writes.single.title, 'Wonderwall');
    expect(homePage, findsOneWidget);
  });

  testWidgets('without an answer Save waits 3 seconds, then stores the song', (
    tester,
  ) async {
    await openAddSong(tester, repo);
    await type(tester);
    repo.readGate = Completer();
    await tester.tap(find.text('Save Song'));
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    expect(repo.writes.single.title, 'Wonderwall');
    expect(homePage, findsOneWidget);
  });

  testWidgets('the songs on this phone are checked without the server', (
    tester,
  ) async {
    repo.onPhone = [stored('other')];
    final container = await openAddSong(tester, repo);
    container.listen(songsProvider, (_, _) {});
    await type(tester);
    repo.readGate = Completer();
    await tester.tap(find.text('Save Song'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(warning, findsOneWidget);
    expect(repo.reads, 0);
  });

  testWidgets('a second press during the check does nothing', (tester) async {
    final container = await openAddSong(tester, repo);
    await type(tester);
    repo
      ..library = [stored('other')]
      ..readGate = Completer();
    // Both presses land before the screen is drawn again.
    await tester.tap(find.text('Save Song'));
    await tester.tap(find.text('Save Song'));
    await tester.pump();
    expect(container.read(songFormStateProvider).isSaving, isTrue);

    repo.readGate!.complete();
    await tester.pumpAndSettle();
    expect(repo.reads, 1);
    expect(warning, findsOneWidget);

    await tester.tap(find.text('Save Anyway'));
    await tester.pumpAndSettle();
    expect(warning, findsNothing);
    expect(repo.writes, hasLength(1));
    expect(homePage, findsOneWidget);
  });

  testWidgets('Cancel in the warning lets the user save again', (tester) async {
    await openAddSong(tester, repo);
    await type(tester);
    repo.library = [stored('other')];
    await tester.tap(find.text('Save Song'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.writes, isEmpty);

    await tester.tap(find.text('Save Song'));
    await tester.pumpAndSettle();
    expect(warning, findsOneWidget);
  });

  testWidgets('leaving during the check shows no warning later', (
    tester,
  ) async {
    await openAddSong(tester, repo);
    await type(tester);
    repo
      ..library = [stored('other')]
      ..readGate = Completer();
    await tester.tap(find.text('Save Song'));
    await tester.pump();
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    repo.readGate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(warning, findsNothing);
    expect(repo.writes.single.title, 'Wonderwall');
  });

  testWidgets('a song stored by the auto-save is not its own duplicate', (
    tester,
  ) async {
    final container = await openAddSong(tester, repo);
    await type(tester);
    await container
        .read(songFormStateProvider.notifier)
        .autoSave(songRepo: repo, uid: 'u1');
    repo.library = [repo.writes.single];
    await tester.tap(find.text('Save Song'));
    await tester.pumpAndSettle();

    expect(warning, findsNothing);
    expect(repo.writes.last.id, repo.writes.first.id);
    expect(homePage, findsOneWidget);
  });

  testWidgets('a catalog match for a song in the library is warned about', (
    tester,
  ) async {
    final container = await openAddSong(tester, repo);
    await type(tester);
    container
        .read(songFormStateProvider.notifier)
        .selectSuggestion(
          const SongSuggestion(
            id: 'canonical-1',
            title: 'Wonderwall',
            artist: 'Oasis',
            source: SuggestionSource.canonical,
            type: SuggestionType.exact,
            canonicalSongId: 'canonical-1',
          ),
        );
    repo.library = [stored('other')];
    await tester.tap(find.text('Save Song'));
    await tester.pumpAndSettle();

    expect(warning, findsOneWidget);
    expect(repo.writes, isEmpty);
  });
}
