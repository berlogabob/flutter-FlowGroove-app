import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/firestore_song_repository.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/fake_firestore.dart';
import '../../helpers/mocks.mocks.dart';
import '../../helpers/routed_test_harness.dart';

class _RecordingRepo extends Fake implements SongRepository {
  final saved = <Song>[];
  final deleted = <String>[];
  final tagged = <String, List<String>>{};

  @override
  Future<bool> updateSongFields(
    String songId, {
    Map<String, dynamic> fields = const {},
    List<String> addTags = const [],
    String? uid,
    String? bandId,
  }) async {
    tagged[songId] = addTags;
    return false;
  }

  @override
  Future<void> saveSong(Song song, {String? uid}) async => saved.add(song);

  @override
  Future<void> deleteSong(String songId, {String? uid}) async =>
      deleted.add(songId);
}

Song _song(String id, String title, {List<String> tags = const []}) => Song(
  id: id,
  title: title,
  artist: 'Artist',
  tags: tags,
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

void main() {
  late _RecordingRepo repo;

  Future<void> pump(WidgetTester tester, {SongRepository? songRepo}) async {
    SharedPreferences.setMockInitialValues({});
    repo = _RecordingRepo();
    final user = MockUser();
    when(user.uid).thenReturn('u1');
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
        songRepositoryProvider.overrideWithValue(songRepo ?? repo),
        songsProvider.overrideWith(
          (ref) => Stream.value([
            _song('a', 'Alpha'),
            _song('b', 'Bravo', tags: ['rock']),
            _song('c', 'Charlie'),
          ]),
        ),
        bandsProvider.overrideWith((ref) => Stream<List<Band>>.value([])),
      ],
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Library actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select songs'));
    await tester.pumpAndSettle();
  }

  testWidgets('select two songs and delete them in one go', (tester) async {
    await pump(tester);
    expect(find.text('0 selected'), findsOneWidget);
    await tester.tap(find.text('Alpha'));
    await tester.tap(find.text('Charlie'));
    await tester.pump();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete 2 songs'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(repo.deleted, ['a', 'c']);
    expect(find.text('2 songs deleted'), findsOneWidget);
    expect(find.text('2 selected'), findsNothing);
  });

  testWidgets('add a tag to the selected songs', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Bravo'));
    await tester.tap(find.text('Charlie'));
    await tester.pump();
    await tester.tap(find.byTooltip('Add tags'));
    await tester.pumpAndSettle();
    expect(find.text('Add tags to 2 songs'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'rock');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    // Bravo already had the tag, so only Charlie is written.
    expect(repo.tagged.keys, ['c']);
    expect(repo.tagged['c'], ['rock']);
    expect(repo.saved, isEmpty);
  });

  Future<void> tagAll(
    WidgetTester tester,
    List<String> titles, {
    void Function()? whileOpen,
  }) async {
    for (final title in titles) {
      await tester.tap(find.text(title));
    }
    await tester.pump();
    await tester.tap(find.byTooltip('Add tags'));
    await tester.pumpAndSettle();
    whileOpen?.call();
    await tester.enterText(find.byType(TextField).last, 'live');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
  }

  testWidgets('tagging keeps what another device saved meanwhile', (
    tester,
  ) async {
    final firestore = FakeFirestore();
    final doc = firestore.docs['users/u1/songs/c'] = _song(
      'c',
      'Charlie',
    ).toJson();
    await pump(
      tester,
      songRepo: FirestoreSongRepository(
        firestore: firestore,
        auth: MockFirebaseAuth(),
      ),
    );
    await tagAll(
      tester,
      ['Charlie'],
      whileOpen: () => doc
        ..['title'] = 'Newer title'
        ..['notes'] = 'Newer notes'
        ..['tags'] = ['ready'],
    );
    await tester.pumpAndSettle();

    final after = firestore.docs['users/u1/songs/c']!;
    expect(after['title'], 'Newer title');
    expect(after['notes'], 'Newer notes');
    expect(after['tags'], ['ready', 'live']);
    expect(find.text('Tagged 1 songs'), findsOneWidget);
  });

  testWidgets('without a connection every picked song is tagged on the phone', (
    tester,
  ) async {
    final firestore = FakeFirestore();
    firestore.docs['users/u1/songs/a'] = _song('a', 'Alpha').toJson();
    firestore.docs['users/u1/songs/c'] = _song('c', 'Charlie').toJson();
    await pump(
      tester,
      songRepo: FirestoreSongRepository(
        firestore: firestore,
        auth: MockFirebaseAuth(),
      ),
    );
    firestore.offline = true;
    await tagAll(tester, ['Alpha', 'Charlie']);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 1));

    expect(firestore.docs['users/u1/songs/a']!['tags'], ['live']);
    expect(firestore.docs['users/u1/songs/c']!['tags'], ['live']);
    expect(find.textContaining('No connection.'), findsOneWidget);
    await tester.pumpAndSettle();
  });
}
