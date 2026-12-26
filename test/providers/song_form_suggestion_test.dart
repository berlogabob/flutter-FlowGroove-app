import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/providers/song_form_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_song_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const picked = SongSuggestion(
    id: 'canonical-1',
    title: 'Song One',
    artist: 'Artist One',
    source: SuggestionSource.canonical,
    type: SuggestionType.exact,
    canonicalSongId: 'canonical-1',
    album: 'Album One',
    durationMs: 1000,
    musicBrainzId: 'mb-1',
  );

  late FakeSongRepository repo;
  late SongFormStateNotifier notifier;

  setUp(() {
    repo = FakeSongRepository();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    notifier = container.read(songFormStateProvider.notifier)
      ..selectSuggestion(picked);
  });

  Future<void> save() async =>
      expect(await notifier.saveSong(songRepo: repo, uid: 'u1'), isTrue);

  void expectNotLinked() {
    final saved = repo.writes.last;
    expect(saved.canonicalSongId, isNull);
    expect(saved.album, isNull);
    expect(saved.durationMs, isNull);
    expect(saved.musicbrainzId, isNull);
  }

  test('a different title is saved without the picked song data', () async {
    notifier.updateTitle('Another song');
    await save();
    expect(repo.writes.last.title, 'Another song');
    expectNotLinked();
  });

  test('a different artist is saved without the picked song data', () async {
    notifier.updateArtist('Another artist');
    await save();
    expectNotLinked();
  });

  test('correcting the title back keeps the picked song', () async {
    notifier
      ..updateTitle('Song On')
      ..updateTitle('song one ');
    await save();
    expect(repo.writes.last.canonicalSongId, 'canonical-1');
    expect(repo.writes.last.album, 'Album One');
  });

  test('"Create New" after a picked song starts without its data', () async {
    notifier.applySuggestionToForm(picked);
    await save();
    expectNotLinked();
  });
}
