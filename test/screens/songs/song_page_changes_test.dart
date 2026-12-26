import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' show User;
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/providers/song_form_provider.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/screens/songs/add_song_screen.dart';
import 'package:flowgroove/screens/songs/song_editor_screen.dart';
import 'package:flowgroove/screens/songs/song_page_screen.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flowgroove/widgets/menu_items_scope.dart';
import 'package:flowgroove/widgets/performance_sheet_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/mocks.dart';
import '../../helpers/mocks.mocks.dart';
import '../../helpers/test_helpers.dart';

/// Keeps the edits it was asked to save; [answer] is the server's.
class _Songs extends Fake implements SongRepository {
  final saved = <Song>[];
  Future<void> Function() answer = () async {};

  @override
  Future<void> saveSongEdit(
    Song edited, {
    required Song original,
    String? uid,
    String? bandId,
  }) {
    saved.add(edited);
    return answer();
  }

  @override
  Future<void> deleteBandSong(String bandId, String songId) => answer();
}

void main() {
  final song = MockDataHelper.createMockSong(id: 's1', bandId: 'b1').copyWith(
    title: 'Our song',
    sections: [Section(id: 'v', name: 'Verse', chordChart: '[Am]one')],
  );
  late _Songs songs;
  late StreamController<List<Song>> library;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await initializeFirebaseForTests();
    songs = _Songs();
    library = StreamController<List<Song>>.broadcast();
    addTearDown(library.close);
  });

  Future<void> open(
    WidgetTester tester, {
    String? tab,
    bool loaded = true,
  }) async {
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    await pumpAppWidget(
      tester,
      SongPageScreen(
        songId: 's1',
        initialSong: song,
        bandId: 'b1',
        initialTab: tab,
      ),
      overrides: [
        firebaseAuthProvider.overrideWithValue(MockFirebaseAuth()),
        currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
        isDemoUserProvider.overrideWithValue(false),
        songRepositoryProvider.overrideWithValue(songs),
        canEditBandProvider('b1').overrideWithValue(true),
        songsProvider.overrideWith((ref) => Stream.value(const <Song>[])),
        bandsProvider.overrideWith((ref) => Stream.value(const <Band>[])),
        bandSongsProvider.overrideWith((ref, id) => library.stream),
      ],
    );
    if (loaded) library.add([song]);
    await tester.pumpAndSettle();
  }

  void menu(WidgetTester tester, String label) => tester
      .widget<MenuItemsScope>(find.byType(MenuItemsScope).first)
      .items
      .singleWhere((item) => item.label == label)
      .onTap!();

  Future<void> edit(WidgetTester tester, {String? chords}) async {
    menu(tester, 'Song editor');
    await tester.pumpAndSettle();
    if (chords != null) {
      final field = find.descendant(
        of: find.byType(SongEditorScreen),
        matching: find.byType(TextField),
      );
      final text = tester.widget<TextField>(field).controller!.text;
      await tester.enterText(field, text.replaceAll('[Am]one', chords));
    }
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
  }

  group('closing the song editor', () {
    testWidgets('saves nothing when nothing was changed', (tester) async {
      await open(tester);
      await edit(tester);
      expect(songs.saved, isEmpty);
    });

    testWidgets('saves what was changed', (tester) async {
      await open(tester);
      await edit(tester, chords: '[Am]one [G]two');
      expect(songs.saved.single.sections.single.chordChart, '[Am]one [G]two');
    });

    testWidgets('without a connection says it is saved on this phone', (
      tester,
    ) async {
      songs.answer = () => Completer<void>().future;
      await open(tester);
      await edit(tester, chords: '[G]two');
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(find.textContaining('saved on this phone'), findsOneWidget);
      expect(find.textContaining('Could not save'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('keeps the chords when the save is refused', (tester) async {
      songs.answer = () async => throw ApiError.permission(message: 'No.');
      await open(tester);
      await edit(tester, chords: '[G]two');
      final container = ProviderScope.containerOf(
        tester.element(find.byType(SongPageScreen)),
      );
      expect(
        container.read(savesProvider).unsaved.single.text,
        contains('[G]two'),
      );
      expect(find.textContaining('is not saved'), findsOneWidget);
    });
  });

  group('a song deleted on another device', () {
    const deleted = 'This song was deleted or you no longer have access.';

    testWidgets('says so', (tester) async {
      await open(tester);
      library.add(const []);
      await tester.pumpAndSettle();
      expect(find.text(deleted), findsOneWidget);
      expect(find.byType(PerformanceSheetView), findsNothing);
    });

    testWidgets('is shown until the library has loaded', (tester) async {
      await open(tester, loaded: false);
      expect(find.byType(PerformanceSheetView), findsOneWidget);
      library.add(const []);
      await tester.pumpAndSettle();
      expect(find.text(deleted), findsOneWidget);
    });

    testWidgets('keeps what was typed in the Edit tab on screen', (
      tester,
    ) async {
      await open(tester, tab: 'edit');
      await tester.enterText(find.byType(TextFormField).first, 'New title');
      ProviderScope.containerOf(tester.element(find.byType(AddSongScreen)))
          .read(songFormStateProvider.notifier)
          .markAsChanged();
      await tester.pumpAndSettle();
      library.add(const []);
      await tester.pumpAndSettle();
      expect(find.text('New title'), findsOneWidget);
      expect(find.textContaining('was deleted'), findsOneWidget);
    });
  });

  testWidgets('deleting a song here does not call it missing meanwhile', (
    tester,
  ) async {
    songs.answer = () => Completer<void>().future;
    await open(tester);
    menu(tester, 'Delete');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    library.add(const []);
    await tester.pumpAndSettle();
    expect(find.textContaining('was deleted'), findsNothing);
    expect(find.byType(PerformanceSheetView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
