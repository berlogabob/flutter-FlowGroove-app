import 'dart:async';

import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/models/musicbrainz_recording.dart';
import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/song_autocomplete_provider.dart';
import 'package:flowgroove/repositories/canonical_song_repository.dart';
import 'package:flowgroove/services/musicbrainz_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers each search only when the test says so.
class _SlowCatalog implements CanonicalSongRepository {
  final pending = <String, Completer<List<CanonicalSong>>>{};

  void answer(String query) => pending[query]!.complete([
    CanonicalSong(id: query, title: query, artist: 'Band'),
  ]);

  @override
  Future<List<CanonicalSong>> search({required String query, int limit = 20}) =>
      (pending[query] = Completer()).future;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _NoMusicBrainz extends MusicBrainzService {
  @override
  Future<List<MusicBrainzRecording>> searchRecording({
    required String title,
    String? artist,
    int limit = 10,
    int offset = 0,
  }) async => [];
}

void main() {
  late _SlowCatalog catalog;
  late ProviderContainer container;

  AutocompleteSearchNotifier notifier() =>
      container.read(autocompleteSearchProvider.notifier);
  AutocompleteSearchState state() => container.read(autocompleteSearchProvider);
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  Future<void> type(String query) async {
    notifier().updateQuery(query, debounceMs: 0);
    await settle();
  }

  setUp(() {
    catalog = _SlowCatalog();
    container = ProviderContainer(
      overrides: [
        canonicalSongRepositoryProvider.overrideWithValue(catalog),
        musicBrainzServiceProvider.overrideWithValue(_NoMusicBrainz()),
      ],
    );
    addTearDown(container.dispose);
  });

  test('a slow earlier answer does not replace the newer one', () async {
    await type('ab');
    await type('abc');
    catalog.answer('abc');
    await settle();
    catalog.answer('ab');
    await settle();

    expect(state().suggestions.map((s) => s.title), ['abc']);
    expect(state().isLoading, isFalse);
  });

  test('a late answer does not bring the list back after clear', () async {
    await type('ab');
    notifier().clear();
    catalog.answer('ab');
    await settle();

    expect(state().suggestions, isEmpty);
  });

  test('a late answer does not bring the list back after a pick', () async {
    await type('ab');
    notifier().selectSuggestion(
      SongSuggestion.fromCanonical(id: 'x', title: 'Picked', artist: 'Band'),
    );
    catalog.answer('ab');
    await settle();

    expect(state().suggestions, isEmpty);
  });

  test('a pick cancels the search that has not started yet', () async {
    notifier().updateQuery('ab', debounceMs: 0);
    notifier().selectSuggestion(
      SongSuggestion.fromCanonical(id: 'x', title: 'Picked', artist: 'Band'),
    );
    await settle();

    expect(catalog.pending, isEmpty);
  });
}
