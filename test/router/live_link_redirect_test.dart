import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/router/app_router.dart';
import 'package:flowgroove/screens/login_screen.dart';
import 'package:flowgroove/utils/event_share_url.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/routed_test_harness.dart';

class _MockUser extends Mock implements User {}

List<RouteBase> _routes() {
  Widget marker(String name) =>
      Scaffold(body: Center(child: Text('route:$name')));
  return [
    GoRoute(
      path: '/login',
      builder: (c, s) => marker('login:${s.uri.queryParameters['next']}'),
    ),
    GoRoute(
      path: '/live',
      builder: (c, s) => marker('live:${s.uri.queryParameters['s']}'),
    ),
  ];
}

void main() {
  Future<void> pumpAt(WidgetTester tester, String location, User? user) async {
    final router = createAppRouter(
      authClient: TestAuthRouterClient(user: user),
      initialLocation: location,
      navigatorKey: GlobalKey<NavigatorState>(),
      routes: _routes(),
      observers: const [],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
  }

  test('the shared link is a path the Android app and the site claim', () {
    final link = Uri.parse(liveSessionUrl('a b'));
    expect('${link.host}${link.path}', 'flowgroove.app/live');
    expect(link.queryParameters['s'], 'a b');
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains('android:path="${link.path}"'),
    );
    expect(
      File('site/static${link.path}/index.html').readAsStringSync(),
      contains('https://app.flowgroove.app/#/live?s='),
    );
  });

  testWidgets('/live opens the session for a signed-in user', (tester) async {
    await pumpAt(tester, '/live?s=abc', _MockUser());
    expect(find.text('route:live:abc'), findsOneWidget);
  });

  testWidgets('/live sends a signed-out visitor to sign in for it', (
    tester,
  ) async {
    await pumpAt(tester, '/live?s=abc', null);
    expect(find.text('route:login:live'), findsOneWidget);
  });

  testWidgets('sign-in says it is for the live session', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pendingLiveSessionStoreProvider.overrideWithValue(
            FakePendingLiveSessionStore(),
          ),
        ],
        child: const MaterialApp(home: LoginScreen(forLiveSession: true)),
      ),
    );
    expect(find.text('Sign in to join the live session'), findsOneWidget);
  });
}
