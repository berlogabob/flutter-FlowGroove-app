import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/setlist_repository.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/screens/songs/song_duplicates_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../../helpers/fake_merge_firestore.dart';
import '../../helpers/mocks.mocks.dart';

class _Songs implements SongRepository {
  final List<String> deleted = [];
  bool failDelete = false;

  @override
  Future<void> saveSong(Song song, {String? uid}) async {}

  @override
  Future<void> deleteSong(String songId, {String? uid}) async {
    if (failDelete) throw Exception('offline');
    deleted.add(songId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Setlists implements SetlistRepository {
  _Setlists(this.store);

  final FakeMergeFirestore store;

  @override
  Future<void> saveSetlist(Setlist setlist, {String? uid}) async =>
      store.putSetlist(uid!, setlist);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Song _song(String id, int month) => Song(
  id: id,
  title: 'Night Train',
  artist: 'Band',
  createdAt: DateTime(2024, month),
  updatedAt: DateTime(2024, month),
);

Setlist _setlist(List<String> songIds) => Setlist(
  id: 'gig',
  bandId: '',
  name: 'Gig',
  items: [
    for (final (i, id) in songIds.indexed)
      SetlistItem(id: 'item-$i', songId: id),
  ],
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

void main() {
  late FakeMergeFirestore store;
  late _Songs songs;

  setUp(() {
    store = FakeMergeFirestore();
    songs = _Songs();
  });

  Future<void> merge(
    WidgetTester tester, {
    required Stream<List<Setlist>> Function() setlists,
  }) async {
    final user = MockUser();
    when(user.uid).thenReturn('u');
    final auth = MockFirebaseAuth();
    when(auth.currentUser).thenReturn(user);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          songsProvider.overrideWith(
            (ref) => Stream.value([_song('a', 1), _song('b', 2)]),
          ),
          setlistsProvider.overrideWith((ref) => setlists()),
          firebaseFirestoreProvider.overrideWithValue(store),
          firebaseAuthProvider.overrideWithValue(auth),
          songRepositoryProvider.overrideWithValue(songs),
          setlistRepositoryProvider.overrideWithValue(_Setlists(store)),
        ],
        child: const MaterialApp(home: SongDuplicatesScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Merge…'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Merge'));
    await tester.pumpAndSettle();
  }

  testWidgets('setlists not yet loaded on screen are still rewritten', (
    tester,
  ) async {
    store.putSetlist('u', _setlist(['b']));

    await merge(tester, setlists: () => const Stream.empty());

    expect(store.songIdsOf('u', 'gig'), ['a']);
    expect(songs.deleted, ['b']);
  });

  testWidgets('nothing is deleted when setlists cannot be loaded', (
    tester,
  ) async {
    store.putSetlist('u', _setlist(['b']));
    store.unreadable.add('setlists');

    await merge(tester, setlists: () => Stream.error(Exception('offline')));

    expect(songs.deleted, isEmpty);
    expect(store.songIdsOf('u', 'gig'), ['b']);
    expect(find.textContaining('Nothing was merged'), findsOneWidget);
  });

  testWidgets('a song added to a setlist elsewhere is kept', (tester) async {
    store.putSetlist('u', _setlist(['b', 'new']));

    await merge(
      tester,
      setlists: () => Stream.value([
        _setlist(['b']),
      ]),
    );

    expect(store.songIdsOf('u', 'gig'), ['a', 'new']);
  });

  testWidgets('a duplicate with Song Lab work is not deleted', (tester) async {
    store.putSetlist('u', _setlist(['b']));
    store.docs['users/u/songs/b/tasks/t1'] = {'title': 'Learn the solo'};

    await merge(
      tester,
      setlists: () => Stream.value([
        _setlist(['b']),
      ]),
    );

    expect(songs.deleted, isEmpty);
    expect(store.songIdsOf('u', 'gig'), ['b']);
    expect(
      find.textContaining('"Night Train" by Band has Song Lab tasks'),
      findsOneWidget,
    );
  });

  testWidgets('a history that cannot be saved does not undo the merge', (
    tester,
  ) async {
    store.unwritable.add('song_merges');

    await merge(tester, setlists: () => const Stream.empty());

    expect(songs.deleted, ['b']);
    expect(find.textContaining('Merged 2 songs'), findsOneWidget);
    expect(find.textContaining('history was not saved'), findsOneWidget);
  });

  testWidgets('a copy that cannot be deleted says what was saved', (
    tester,
  ) async {
    songs.failDelete = true;

    await merge(tester, setlists: () => const Stream.empty());

    expect(find.textContaining('The merged song is saved'), findsOneWidget);
    expect(find.textContaining('Merge again'), findsOneWidget);
    // The history is kept before anything is deleted.
    expect(
      store.docs.keys.where((k) => k.startsWith('users/u/song_merges/')),
      hasLength(1),
    );
  });
}
