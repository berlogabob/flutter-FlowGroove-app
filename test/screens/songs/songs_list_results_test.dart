import 'dart:async';

import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/screens/songs/songs_list_screen.dart';
import 'package:flowgroove/widgets/tag_cloud_widget.dart';
import 'package:flowgroove/widgets/unified_item/unified_filter_sort_widget.dart';
import 'package:flowgroove/widgets/unified_item/unified_item_list.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/mocks.mocks.dart';
import '../../helpers/routed_test_harness.dart';

class _Repo extends Fake implements SongRepository {
  /// Offline: a write is taken but never answered.
  bool offline = false;
  Set<String> refused = {};
  final saved = <String>[];

  Future<void> _write(String key) {
    if (refused.contains(key)) return Future.error(StateError('refused'));
    saved.add(key);
    return offline ? Completer<void>().future : Future.value();
  }

  @override
  Future<void> saveSong(Song song, {String? uid}) => _write(song.title);

  @override
  Future<void> deleteSong(String songId, {String? uid}) => _write(songId);
}

Song _song(String id, String title, {List<String> tags = const []}) => Song(
  id: id,
  title: title,
  artist: 'Artist',
  tags: tags,
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

final _abc = [_song('a', 'Alpha'), _song('b', 'Bravo'), _song('c', 'Charlie')];

Future<void> _pump(
  WidgetTester tester, {
  Stream<List<Song>>? songs,
  _Repo? repo,
}) async {
  final user = MockUser();
  when(user.uid).thenReturn('u1');
  final auth = MockFirebaseAuth();
  when(auth.currentUser).thenReturn(user);
  await tester.pumpWidget(const SizedBox());
  await pumpRoutedTestApp(
    tester,
    initialLocation: '/main/songs',
    overrides: [
      appUserProvider.overrideWith(
        () => TestAppUserNotifier(
          AppUser(uid: 'u1', displayName: 'T', createdAt: DateTime(2024)),
        ),
      ),
      currentUserProvider.overrideWith((ref) => AsyncValue.data(user)),
      firebaseAuthProvider.overrideWithValue(auth),
      firebaseFirestoreProvider.overrideWithValue(MockFirebaseFirestore()),
      songRepositoryProvider.overrideWithValue(repo ?? _Repo()),
      songsProvider.overrideWith((ref) => songs ?? Stream.value(_abc)),
      bandsProvider.overrideWith((ref) => Stream<List<Band>>.value([])),
    ],
  );
  await tester.pumpAndSettle();
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(SongsListScreen)));

/// Titles of the listed songs, top to bottom.
List<String> _listed(WidgetTester tester) {
  final titles = [
    for (final t in ['Alpha', 'Bravo', 'Charlie', 'Delta'])
      if (find.text(t).evaluate().isNotEmpty) t,
  ];
  double y(String t) => tester.getTopLeft(find.text(t)).dy;
  return titles..sort((a, b) => y(a).compareTo(y(b)));
}

Future<void> _manual(WidgetTester tester) async {
  _container(tester)
      .read(songsFilterSortProvider.notifier)
      .setSortOption(SortOption.manual);
  await tester.pumpAndSettle();
}

Future<void> _reorder(WidgetTester tester, int from, int to) async {
  tester
      .widget<UnifiedItemList<dynamic>>(
        find.byWidgetPredicate((w) => w is UnifiedItemList),
      )
      .onReorder!(from, to);
  await tester.pumpAndSettle();
}

Future<void> _search(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the tag cloud follows the songs', (tester) async {
    final songs = StreamController<List<Song>>();
    addTearDown(songs.close);
    songs.add([
      _song('a', 'Alpha', tags: ['rock']),
    ]);
    await _pump(tester, songs: songs.stream);
    expect(find.text('rock (1)'), findsOneWidget);

    songs.add([
      _song('a', 'Alpha', tags: ['jazz']),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('jazz (1)'), findsOneWidget);
    expect(find.text('rock (1)'), findsNothing);
  });

  testWidgets('a tag past the tenth gets a chip', (tester) async {
    final tags = [for (var i = 1; i <= 15; i++) 'tag$i'];
    await _pump(tester, songs: Stream.value([_song('a', 'Alpha', tags: tags)]));
    final cloud = tester.widget<TagCloudWidget>(find.byType(TagCloudWidget));
    expect(cloud.tagCounts.keys.take(cloud.maxTags), containsAll(tags));
  });

  testWidgets('manual order hides no song', (tester) async {
    final songs = StreamController<List<Song>>();
    addTearDown(songs.close);
    songs.add(_abc);
    await _pump(tester, songs: songs.stream);
    await _search(tester, 'Bravo');
    await _manual(tester);
    await _search(tester, '');
    expect(_listed(tester), ['Alpha', 'Bravo', 'Charlie']);

    songs.add([..._abc, _song('d', 'Delta')]);
    await tester.pumpAndSettle();
    expect(_listed(tester), ['Alpha', 'Bravo', 'Charlie', 'Delta']);
  });

  testWidgets('dragging in a filtered list moves the dragged song', (
    tester,
  ) async {
    final songs = [
      _song('a', 'Alpha', tags: ['x']),
      _song('b', 'Bravo'),
      _song('c', 'Charlie', tags: ['x']),
    ];
    await _pump(tester, songs: Stream.value(songs));
    await _manual(tester);
    _container(tester).read(songsFilterSortProvider.notifier).setTagFilter('x');
    await tester.pumpAndSettle();
    await _reorder(tester, 1, 0);
    expect(_listed(tester), ['Charlie', 'Alpha']);
    _container(tester)
        .read(songsFilterSortProvider.notifier)
        .setTagFilter(null);
    await tester.pumpAndSettle();
    expect(_listed(tester), ['Charlie', 'Alpha', 'Bravo']);
  });

  testWidgets('the dragged order survives leaving the screen', (tester) async {
    await _pump(tester);
    await _manual(tester);
    await _reorder(tester, 2, 0);
    expect(_listed(tester), ['Charlie', 'Alpha', 'Bravo']);

    await _pump(tester);
    await _manual(tester);
    expect(_listed(tester), ['Charlie', 'Alpha', 'Bravo']);
  });

  Future<void> deleteAll(WidgetTester tester, _Repo repo) async {
    await _pump(tester, repo: repo);
    await tester.tap(find.byTooltip('Library actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select songs'));
    await tester.pumpAndSettle();
    for (final song in _abc) {
      await tester.tap(find.text(song.title));
    }
    await tester.pump();
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pump();
  }

  testWidgets('a bulk delete that partly fails says so and offers Undo', (
    tester,
  ) async {
    final repo = _Repo()..refused = {'b'};
    await deleteAll(tester, repo);
    await tester.pumpAndSettle();
    expect(find.textContaining('2 of 3 songs deleted'), findsOneWidget);
    expect(find.text('3 selected'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(repo.saved, ['a', 'c', 'Alpha', 'Charlie']);
  });

  testWidgets('a bulk delete offline ends soon, saved on this phone', (
    tester,
  ) async {
    await deleteAll(tester, _Repo()..offline = true);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('3 songs deleted · saved on this phone'), findsOneWidget);
  });

  Future<void> import(WidgetTester tester, _Repo repo, int count) async {
    final json = [
      for (var i = 0; i < count; i++) '{"title":"Song $i","artist":"A"}',
    ].join(',');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': '[$json]'} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await _pump(tester, repo: repo);
    await tester.tap(find.byTooltip('Library actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import songs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste from clipboard'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import $count changes'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('an import offline ends soon, saved on this phone', (
    tester,
  ) async {
    await import(tester, _Repo()..offline = true, 20);
    expect(find.text('Importing songs'), findsNothing);
    expect(
      find.text('Imported 20 new, merged 0 · saved on this phone'),
      findsOneWidget,
    );
  });

  testWidgets('an import names the songs it could not save', (tester) async {
    await import(tester, _Repo()..refused = {'Song 1'}, 3);
    expect(find.textContaining('Song 1: not saved.'), findsOneWidget);
    expect(find.textContaining('Imported 2 new'), findsOneWidget);
  });
}
