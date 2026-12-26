import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/widgets/async_list.dart';
import 'package:flowgroove/widgets/empty_state.dart';
import 'package:flowgroove/widgets/error_banner.dart';
import 'package:flowgroove/widgets/loading_indicator.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final song = Song(
    id: '1',
    title: 'Song',
    artist: 'Artist',
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );

  Future<void> pump(WidgetTester tester, List<dynamic> overrides) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides.cast(),
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => AsyncList<Song>(
                value: ref.watch(songsProvider),
                failedMessage: 'Could not load songs.',
                onRetry: () => reloadList(ref, songsProvider),
                empty: EmptyState.songs(),
                builder: (songs) => Text('${songs.length} songs'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  testWidgets('loading: a spinner', (tester) async {
    await pump(tester, [
      songsProvider.overrideWith(
        (ref) => Stream.fromFuture(Completer<List<Song>>().future),
      ),
    ]);
    expect(find.byType(LoadingIndicator), findsOneWidget);
    expect(find.byType(EmptyState), findsNothing);
  });

  testWidgets('loaded: the entries, or the empty state without any', (
    tester,
  ) async {
    final songs = StreamController<List<Song>>();
    addTearDown(() => unawaited(songs.close()));
    await pump(tester, [songsProvider.overrideWith((ref) => songs.stream)]);

    songs.add([]);
    await tester.pump();
    await tester.pump();
    expect(find.byType(EmptyState), findsOneWidget);

    songs.add([song]);
    await tester.pump();
    await tester.pump();
    expect(find.text('1 songs'), findsOneWidget);
    expect(find.byType(EmptyState), findsNothing);
  });

  testWidgets('failed: says so at once, and Retry loads the list', (
    tester,
  ) async {
    var online = false;
    await pump(tester, [
      songsProvider.overrideWith(
        (ref) => online
            ? Stream.value([song])
            : Stream<List<Song>>.error(Exception('offline')),
      ),
    ]);
    expect(find.byType(ErrorBanner), findsOneWidget);
    expect(find.textContaining('Could not load songs.'), findsOneWidget);
    expect(find.byType(EmptyState), findsNothing);

    online = true;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text('1 songs'), findsOneWidget);
  });

  testWidgets('Retry also loads the account when that was what failed', (
    tester,
  ) async {
    var online = false;
    await pump(tester, [
      authStateProvider.overrideWith(
        (ref) => online
            ? Stream<User?>.value(null)
            : Stream<User?>.error(Exception('offline')),
      ),
    ]);
    expect(find.byType(ErrorBanner), findsOneWidget);

    online = true;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(find.byType(EmptyState), findsOneWidget);
  });
}
