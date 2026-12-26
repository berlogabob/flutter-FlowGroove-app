import 'dart:async';

import 'package:flowgroove/models/canonical_song.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/canonical_song_repository.dart';
import 'package:flowgroove/screens/songs/canonical_browse_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Answers each search only when the test says so.
class _SlowCatalog implements CanonicalSongRepository {
  final pending = <String, Completer<List<CanonicalSong>>>{};

  void answer(String query) => pending[query]!.complete([
    CanonicalSong(id: query, title: 'Song $query', artist: 'Band'),
  ]);

  @override
  Future<List<CanonicalSong>> search({required String query, int limit = 20}) =>
      (pending[query] = Completer()).future;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  Future<_SlowCatalog> pump(WidgetTester tester) async {
    final repo = _SlowCatalog();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [canonicalSongRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(home: CanonicalBrowseScreen()),
      ),
    );
    await tester.pump();
    return repo;
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('a slow earlier answer does not replace the newer one', (
    tester,
  ) async {
    final repo = await pump(tester);
    await type(tester, 'ab');
    await type(tester, 'abc');
    repo.answer('abc');
    await tester.pump();
    repo.answer('ab');
    await tester.pump();

    expect(find.text('Song abc'), findsOneWidget);
    expect(find.text('Song ab'), findsNothing);
  });

  testWidgets('a late answer is ignored after the text is cleared', (
    tester,
  ) async {
    final repo = await pump(tester);
    await type(tester, 'ab');
    await type(tester, '');
    repo.answer('ab');
    await tester.pump();

    expect(find.text('Song ab'), findsNothing);
    expect(find.text('Browse the shared catalog'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('a failed search says so and drops the old results', (
    tester,
  ) async {
    final repo = await pump(tester);
    await type(tester, 'ab');
    repo.answer('ab');
    await tester.pump();
    await type(tester, 'abc');
    repo.pending['abc']!.completeError(Exception('offline'));
    await tester.pumpAndSettle();

    expect(find.text('Search failed'), findsOneWidget);
    expect(find.text('Song ab'), findsNothing);
  });
}
