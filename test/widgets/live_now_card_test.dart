import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/live_session_providers.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/live/live_now_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/mocks.mocks.dart';

const _gig = BandLiveSession(
  sessionId: 'jam-live',
  bandId: 'band',
  bandName: 'Jam band',
  setlistId: 'gig',
  setlistName: 'Jam night',
  hostName: 'Keys',
  isHost: false,
);

Future<GoRouter> _pump(
  WidgetTester tester, {
  required List<BandLiveSession> sessions,
  String? setlistId,
}) async {
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) =>
            Scaffold(body: LiveNowCard(setlistId: setlistId)),
      ),
      GoRoute(
        path: '/live',
        builder: (context, state) =>
            Text('follow ${state.uri.queryParameters['s']}'),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [myLiveSessionsProvider.overrideWith((ref) async => sessions)],
      child: MaterialApp.router(
        theme: MonoPulseTheme.theme,
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('drummer sees the live gig and joins with one tap', (
    tester,
  ) async {
    await _pump(tester, sessions: const [_gig]);

    expect(find.text('Live now · Jam night'), findsOneWidget);
    expect(find.text('Keys is playing · Jam band'), findsOneWidget);
    expect(find.text('LIVE'), findsOneWidget);

    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(find.text('follow jam-live'), findsOneWidget);
  });

  testWidgets('shows nothing when no session is live', (tester) async {
    await _pump(tester, sessions: const []);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('on an event page shows only that event', (tester) async {
    await _pump(tester, sessions: const [_gig], setlistId: 'other');
    expect(find.byType(ListTile), findsNothing);
    await _pump(tester, sessions: const [_gig], setlistId: 'gig');
    expect(find.text('Live now · Jam night'), findsOneWidget);
    // The band's own page leaves the band name out.
    expect(find.text('Keys is playing'), findsOneWidget);
  });

  test('provider drops sessions the user hosts and survives errors', () async {
    final user = MockUser();
    var fail = false;
    final service = EventShareService(
      invoker: (name, payload) async {
        expect(name, 'getMyLiveSessions');
        if (fail) throw StateError('offline');
        return {
          'sessions': [
            {'sessionId': 'a', 'setlistName': 'Mine', 'isHost': true},
            {'sessionId': 'b', 'setlistName': 'Theirs', 'isHost': false},
          ],
        };
      },
    );
    final container = ProviderContainer(
      overrides: [
        authStateProvider.overrideWith((ref) => Stream.value(user)),
        eventShareServiceProvider.overrideWithValue(service),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(myLiveSessionsProvider, (_, _) {});
    addTearDown(sub.close);
    await container.read(authStateProvider.future);
    final sessions = await container.read(myLiveSessionsProvider.future);
    expect(sessions.map((s) => s.sessionId), ['b']);

    fail = true;
    container.invalidate(myLiveSessionsProvider);
    expect(await container.read(myLiveSessionsProvider.future), isEmpty);
  });
}
