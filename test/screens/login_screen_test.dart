import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/screens/auth/register_screen.dart';
import 'package:flowgroove/screens/login_screen.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flowgroove/widgets/error_banner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../helpers/mocks.mocks.dart';
import '../helpers/routed_test_harness.dart';
import '../helpers/test_helpers.dart';

void main() {
  group('LoginScreen', () {
    late MockFirebaseAuth mockAuth;
    late FakeAnalyticsClient analytics;
    late FakePendingJoinCodeStore pendingJoinCodeStore;
    late FakePendingEventTokenStore pendingEventTokenStore;

    List<dynamic> overrides() => [
      firebaseAuthProvider.overrideWithValue(mockAuth),
      analyticsClientProvider.overrideWithValue(analytics),
      pendingJoinCodeStoreProvider.overrideWithValue(pendingJoinCodeStore),
      pendingEventTokenStoreProvider.overrideWithValue(pendingEventTokenStore),
      pendingLiveSessionStoreProvider.overrideWithValue(
        FakePendingLiveSessionStore(),
      ),
      appUserProvider.overrideWith(() => TestAppUserNotifier(null)),
    ];

    setUp(() {
      mockAuth = MockFirebaseAuth();
      analytics = FakeAnalyticsClient();
      pendingJoinCodeStore = FakePendingJoinCodeStore();
      pendingEventTokenStore = FakePendingEventTokenStore();
    });

    testWidgets('renders login screen with all elements', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      expect(find.text('FlowGroove'), findsOneWidget);
      expect(find.text('Sign in to manage your band'), findsOneWidget);
      expect(find.text('Email'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Sign In'), findsOneWidget);
      expect(find.text("Don't have an account?"), findsOneWidget);
      expect(find.text('Sign Up'), findsOneWidget);
      expect(find.text('Try Demo Account'), findsOneWidget);
    });

    testWidgets('a new try clears the old error, and Sign Up gets the email', (
      tester,
    ) async {
      when(
        mockAuth.signInWithEmailAndPassword(
          email: anyNamed('email'),
          password: anyNamed('password'),
        ),
      ).thenThrow(FirebaseAuthException(code: 'invalid-credential'));
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
        productionRoutes: true,
      );
      final (email, password) = (
        find.byType(TextFormField).at(0),
        find.byType(TextFormField).at(1),
      );
      for (final field in [email, password]) {
        await tester.enterText(email, 'test@example.com');
        await tester.enterText(password, 'wrong-password');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(find.byType(ErrorBanner), findsOneWidget);
        await tester.enterText(field, 'test@example.org');
        await tester.pump();
        expect(find.byType(ErrorBanner), findsNothing);
      }

      await tester.ensureVisible(find.text('Sign Up'));
      await tester.tap(find.text('Sign Up'));
      await tester.pumpAndSettle();
      expect(find.byType(RegisterScreen), findsOneWidget);
      expect(find.text('test@example.com'), findsOneWidget);
    });

    testWidgets('displays email and password icons', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      expect(find.byIcon(Icons.email_outlined), findsOneWidget);
      expect(find.byIcon(Icons.lock_outlined), findsOneWidget);
    });

    testWidgets('allows entering email and password', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'test@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Password123');
      await tester.pump();

      expect(find.text('test@example.com'), findsOneWidget);
    });

    testWidgets('shows validation errors for empty submit', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pump();

      expect(find.text('Email is required'), findsOneWidget);
      expect(find.text('Password is required'), findsOneWidget);
      verifyNever(
        mockAuth.signInWithEmailAndPassword(
          email: anyNamed('email'),
          password: anyNamed('password'),
        ),
      );
    });

    testWidgets('shows password validation after email entry', (tester) async {
      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      await tester.enterText(
        find.byType(TextFormField).first,
        'test@example.com',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pump();

      expect(find.text('Password is required'), findsOneWidget);
    });

    testWidgets('shows loading indicator while login is pending', (
      tester,
    ) async {
      final completer = Completer<UserCredential>();
      when(
        mockAuth.signInWithEmailAndPassword(
          email: 'test@example.com',
          password: 'Password123',
        ),
      ).thenAnswer((_) => completer.future);

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'test@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Password123');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      completer.complete(createMockUserCredential());
      await tester.pumpAndSettle();
    });

    testWidgets('navigates to register with GoRouter when tapping Sign Up', (
      tester,
    ) async {
      final router = await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      await tester.tap(find.text('Sign Up'));
      await tester.pumpAndSettle();

      expect(currentRouterUri(router).path, '/register');
      expect(find.text('Join FlowGroove'), findsOneWidget);
    });

    testWidgets('successful login logs analytics and navigates home', (
      tester,
    ) async {
      when(
        mockAuth.signInWithEmailAndPassword(
          email: 'test@example.com',
          password: 'Password123',
        ),
      ).thenAnswer((_) async => createMockUserCredential());

      final router = await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'test@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Password123');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pumpAndSettle();

      expect(currentRouterUri(router).path, '/main/home');
      expect(analytics.loginMethods, ['email']);
      expect(analytics.loginSuccessMethods, ['email']);
      expect(pendingJoinCodeStore.readCount, 1);
    });

    testWidgets(
      'signs in with a password that fails the sign-up strength rule',
      (tester) async {
        when(
          mockAuth.signInWithEmailAndPassword(
            email: 'test@example.com',
            password: 'jam-test-1234',
          ),
        ).thenAnswer((_) async => createMockUserCredential());

        final router = await pumpRoutedTestApp(
          tester,
          initialLocation: '/login',
          overrides: overrides(),
        );

        await tester.enterText(
          find.byType(TextFormField).at(0),
          'test@example.com',
        );
        await tester.enterText(
          find.byType(TextFormField).at(1),
          'jam-test-1234',
        );
        await tester.pump();
        expect(find.textContaining('must contain'), findsNothing);
        await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
        await tester.pumpAndSettle();

        expect(currentRouterUri(router).path, '/main/home');
      },
    );

    testWidgets(
      'successful login with pending join code navigates to join band',
      (tester) async {
        pendingJoinCodeStore.pendingCode = 'ABC123';
        when(
          mockAuth.signInWithEmailAndPassword(
            email: 'test@example.com',
            password: 'Password123',
          ),
        ).thenAnswer((_) async => createMockUserCredential());

        await pumpRoutedTestApp(
          tester,
          initialLocation: '/login',
          overrides: overrides(),
        );

        await tester.enterText(
          find.byType(TextFormField).at(0),
          'test@example.com',
        );
        await tester.enterText(find.byType(TextFormField).at(1), 'Password123');
        await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
        await tester.pumpAndSettle();

        // join-band is a pushed route: the router's reported URI goes stale,
        // so assert the rendered marker (TestRouteMarker also prints the full
        // uri, query included).
        expect(find.text('route:join-band'), findsOneWidget);
        expect(find.text('uri:/main/join-band?code=ABC123'), findsOneWidget);
      },
    );

    testWidgets('demo login uses injected analytics and navigates home', (
      tester,
    ) async {
      when(
        mockAuth.signInWithEmailAndPassword(
          email: 'demo@flowgroove.app',
          password: 'demo1234',
        ),
      ).thenAnswer((_) async => createMockUserCredential());

      final router = await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      // The demo button sits below the 600px test viewport; scroll to it.
      await tester.ensureVisible(find.text('Try Demo Account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try Demo Account'));
      await tester.pumpAndSettle();

      expect(currentRouterUri(router).path, '/main/home');
      expect(analytics.demoLoginCount, 1);
    });

    testWidgets('demo login opens the live link it came from', (tester) async {
      when(
        mockAuth.signInWithEmailAndPassword(
          email: 'demo@flowgroove.app',
          password: 'demo1234',
        ),
      ).thenAnswer((_) async => createMockUserCredential());

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: {
          for (final o in [
            ...overrides(),
            pendingLiveSessionStoreProvider.overrideWithValue(
              FakePendingLiveSessionStore('abc'),
            ),
          ])
            (o as dynamic).origin: o,
        }.values.toList(),
      );
      await tester.ensureVisible(find.text('Try Demo Account'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Try Demo Account'));
      await tester.pumpAndSettle();

      expect(find.text('uri:/live?s=abc'), findsOneWidget);
    });

    testWidgets('displays auth error messages', (tester) async {
      when(
        mockAuth.signInWithEmailAndPassword(
          email: 'test@example.com',
          password: 'Password123',
        ),
      ).thenThrow(FirebaseAuthException(code: 'wrong-password'));

      await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: overrides(),
      );

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'test@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(1), 'Password123');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pumpAndSettle();

      expect(
        find.text('Incorrect password. Please try again.'),
        findsOneWidget,
      );
    });

    Future<GoRouter> signIn(
      WidgetTester tester, {
      String email = 'test@example.com',
      List<RouteBase>? routes,
      List<dynamic> extra = const [],
    }) async {
      final router = await pumpRoutedTestApp(
        tester,
        initialLocation: '/login',
        overrides: [...overrides(), ...extra],
        routes: routes,
      );
      await tester.enterText(find.byType(TextFormField).at(0), email);
      await tester.enterText(find.byType(TextFormField).at(1), 'Password123');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Sign In'));
      await tester.pumpAndSettle();
      return router;
    }

    testWidgets(
      'a refused sign-in does not claim to know which part is wrong',
      (tester) async {
        when(
          mockAuth.signInWithEmailAndPassword(
            email: 'test@example.com',
            password: 'Password123',
          ),
        ).thenThrow(FirebaseAuthException(code: 'invalid-credential'));
        await signIn(tester);
        expect(
          find.text('Wrong email or password. Please try again.'),
          findsOneWidget,
        );
      },
    );

    for (final email in ["o'neil@example.com", 'жук@пример.рф']) {
      testWidgets('signs in with $email', (tester) async {
        when(
          mockAuth.signInWithEmailAndPassword(
            email: email,
            password: 'Password123',
          ),
        ).thenAnswer((_) async => createMockUserCredential());
        final router = await signIn(tester, email: email);
        expect(currentRouterUri(router).path, '/main/home');
      });
    }

    testWidgets('Back from a band invite does not show the login form', (
      tester,
    ) async {
      pendingJoinCodeStore.pendingCode = 'ABC123';
      when(
        mockAuth.signInWithEmailAndPassword(
          email: 'test@example.com',
          password: 'Password123',
        ),
      ).thenAnswer((_) async => createMockUserCredential());
      final router = await signIn(tester);
      expect(find.text('route:join-band'), findsOneWidget);
      expect(router.canPop(), isFalse);
    });

    group('an event link', () {
      late List<String> claims;
      Object? failure;

      Future<void> open(WidgetTester tester) async {
        pendingEventTokenStore.pendingToken = 'share-token';
        claims = [];
        when(
          mockAuth.signInWithEmailAndPassword(
            email: 'test@example.com',
            password: 'Password123',
          ),
        ).thenAnswer((_) async => createMockUserCredential());
        await signIn(
          tester,
          routes: [
            GoRoute(
              path: '/login',
              builder: (context, state) => const LoginScreen(),
            ),
            GoRoute(
              path: '/main/home',
              builder: (context, state) => const TestRouteMarker('home'),
            ),
            GoRoute(
              path: '/main/bands/:id/setlists/:setlistId',
              name: 'band-setlist-view',
              builder: (context, state) => const TestRouteMarker('event'),
            ),
          ],
          extra: [
            eventShareServiceProvider.overrideWithValue(
              EventShareService(
                invoker: (name, args) async {
                  claims.add(args['token'] as String);
                  if (failure != null) throw failure!;
                  return {'bandId': 'band-1', 'setlistId': 'gig-1'};
                },
              ),
            ),
          ],
        );
      }

      testWidgets('is kept when the connection fails, and can be tried again', (
        tester,
      ) async {
        failure = FirebaseFunctionsException(
          code: 'unavailable',
          message: 'down',
        );
        await open(tester);
        expect(find.text('route:home'), findsOneWidget);
        expect(pendingEventTokenStore.pendingToken, 'share-token');

        failure = null;
        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();
        expect(find.text('route:event'), findsOneWidget);
        expect(claims, ['share-token', 'share-token']);
        expect(pendingEventTokenStore.pendingToken, isNull);
      });

      testWidgets('is forgotten when the server refuses it', (tester) async {
        failure = FirebaseFunctionsException(
          code: 'permission-denied',
          message: 'used',
        );
        await open(tester);
        expect(find.text('Try again'), findsNothing);
        expect(pendingEventTokenStore.pendingToken, isNull);
      });
    });
  });
}
