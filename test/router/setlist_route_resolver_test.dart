import 'dart:async';

import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/router/app_router.dart';
import 'package:flowgroove/screens/setlists/create_setlist_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/mocks.dart';
import '../helpers/routed_test_harness.dart';

void main() {
  Setlist setlist(String name, {String id = 's1'}) => Setlist(
    id: id,
    bandId: '',
    name: name,
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );

  group('SetlistRouteResolver', () {
    Future<void> pump(
      WidgetTester tester,
      Stream<List<Setlist>> setlists, {
      Setlist? extra,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [setlistsProvider.overrideWith((ref) => setlists)],
          child: MaterialApp(
            home: SetlistRouteResolver(
              setlistId: 's1',
              bandId: null,
              extra: extra,
              builder: (Setlist? live) => Text(live?.name ?? 'empty form'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('shows a spinner while the list loads', (tester) async {
      await pump(tester, Stream.fromFuture(Completer<List<Setlist>>().future));
      expect(find.text('empty form'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('shows the snapshot while the list loads', (tester) async {
      await pump(
        tester,
        Stream.fromFuture(Completer<List<Setlist>>().future),
        extra: setlist('Snapshot'),
      );
      expect(find.text('Snapshot'), findsOneWidget);
    });

    testWidgets('a deleted setlist is not shown from the snapshot', (
      tester,
    ) async {
      await pump(
        tester,
        Stream.value([setlist('Other', id: 's2')]),
        extra: setlist('Snapshot'),
      );
      expect(find.text('Snapshot'), findsNothing);
      expect(find.textContaining('was deleted'), findsOneWidget);
    });

    testWidgets('a failed list offers Retry at once', (tester) async {
      await pump(tester, Stream.error(Exception('offline')));
      expect(find.text('Could not load this setlist.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  group('edit-setlist route', () {
    Future<GoRouter> open(
      WidgetTester tester,
      Stream<List<Setlist>> setlists,
    ) async {
      final router = createAppRouter(
        authClient: TestAuthRouterClient(),
        initialLocation: '/main/setlists/s1/edit',
        enableAuthRedirect: false,
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appUserProvider.overrideWith(
              () => TestAppUserNotifier(MockDataHelper.createMockAppUser()),
            ),
            bandsProvider.overrideWith((ref) => Stream<List<Band>>.value([])),
            songsProvider.overrideWith((ref) => Stream<List<Song>>.value([])),
            setlistsProvider.overrideWith((ref) => setlists),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
      return router;
    }

    Setlist? opened(WidgetTester tester) => tester
        .widget<CreateSetlistScreen>(find.byType(CreateSetlistScreen))
        .setlist;

    testWidgets('after a reload the form waits and opens filled in', (
      tester,
    ) async {
      final list = StreamController<List<Setlist>>();
      addTearDown(() => unawaited(list.close()));
      await open(tester, list.stream);
      expect(find.byType(CreateSetlistScreen), findsNothing);

      list.add([setlist('Friday gig')]);
      await tester.pump();
      await tester.pump();
      expect(find.widgetWithText(TextFormField, 'Friday gig'), findsOneWidget);
    });

    testWidgets('an open form keeps the copy it opened with', (tester) async {
      final list = StreamController<List<Setlist>>();
      addTearDown(() => unawaited(list.close()));
      await open(tester, list.stream);
      list.add([setlist('Friday gig')]);
      await tester.pump();
      await tester.pump();

      // Saving compares the form with that copy: a newer one there would make
      // the untouched fields look like this user's edits.
      list.add([setlist('Renamed by a bandmate')]);
      await tester.pump();
      await tester.pump();
      expect(opened(tester)?.name, 'Friday gig');

      // Deleted meanwhile: what was typed is not thrown away.
      list.add([]);
      await tester.pump();
      await tester.pump();
      expect(opened(tester)?.name, 'Friday gig');
    });

    testWidgets('another setlist opens its own form', (tester) async {
      final router = await open(
        tester,
        Stream.value([setlist('One'), setlist('Two', id: 's2')]),
      );
      await tester.pump();
      expect(opened(tester)?.name, 'One');

      router.go('/main/setlists/s2/edit');
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Two'), findsOneWidget);
    });
  });
}
