import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/router/app_router.dart';
import 'package:flowgroove/router/branch_stack_observer.dart';
import 'package:flowgroove/screens/auth/register_screen.dart';
import 'package:flowgroove/screens/bands/my_bands_screen.dart';
import 'package:flowgroove/screens/login_screen.dart';
import 'package:flowgroove/screens/main_shell.dart';
import 'package:flowgroove/screens/setlists/setlists_list_screen.dart';
import 'package:flowgroove/screens/songs/songs_list_screen.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/utils/adaptive_text_scale.dart';
import 'package:flowgroove/widgets/menu_items_scope.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class TestAuthRouterClient implements AuthRouterClient {
  TestAuthRouterClient({this.user});

  final User? user;

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() => Stream<User?>.value(user);
}

class FakeAnalyticsClient extends AnalyticsClient {
  final List<String> loginMethods = <String>[];
  final List<String> loginSuccessMethods = <String>[];
  int demoLoginCount = 0;

  @override
  Future<void> logLogin({required String loginMethod}) async {
    loginMethods.add(loginMethod);
  }

  @override
  Future<void> logLoginSuccess({required String loginMethod}) async {
    loginSuccessMethods.add(loginMethod);
  }

  @override
  Future<void> logDemoLogin() async {
    demoLoginCount += 1;
  }

  @override
  Future<void> setUserProperties({
    required AppUser user,
    required int bandCount,
  }) async {}
}

class FakePendingJoinCodeStore extends PendingJoinCodeStore {
  FakePendingJoinCodeStore([this.pendingCode]);

  String? pendingCode;
  int readCount = 0;

  @override
  Future<String?> getAndClearPendingJoinCode() async {
    readCount += 1;
    final code = pendingCode;
    pendingCode = null;
    return code;
  }
}

/// Mirrors [FakePendingJoinCodeStore] for the event share token. Without an
/// override the login flow reaches real secure storage and hangs the test.
class FakePendingEventTokenStore extends PendingEventTokenStore {
  FakePendingEventTokenStore([this.pendingToken]);

  String? pendingToken;
  int readCount = 0;

  @override
  Future<String?> getPendingEventToken() async {
    readCount += 1;
    return pendingToken;
  }

  @override
  Future<void> clear() async {
    pendingToken = null;
  }

  @override
  Future<void> setPendingEventToken(String token) async {
    pendingToken = token;
  }
}

class FakePendingLiveSessionStore extends PendingLiveSessionStore {
  FakePendingLiveSessionStore([this.pendingId]);

  String? pendingId;

  @override
  Future<String?> getAndClearPendingLiveSession() async {
    final id = pendingId;
    pendingId = null;
    return id;
  }
}

class TestAppUserNotifier extends AppUserNotifier {
  TestAppUserNotifier(this.mockUser);

  final AppUser? mockUser;

  @override
  AsyncValue<AppUser?> build() => AsyncValue<AppUser?>.data(mockUser);
}

class TestRouteMarker extends StatelessWidget {
  const TestRouteMarker(this.routeName, {super.key});

  final String routeName;

  @override
  Widget build(BuildContext context) {
    final uri = GoRouterState.of(context).uri;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [Text('route:$routeName'), Text('uri:$uri')],
        ),
      ),
    );
  }
}

GoRouter createRoutedTestRouter({
  String initialLocation = '/login',
  List<RouteBase>? routes,
}) {
  return createAppRouter(
    authClient: TestAuthRouterClient(),
    initialLocation: initialLocation,
    navigatorKey: GlobalKey<NavigatorState>(),
    enableAuthRedirect: false,
    routes:
        routes ??
        [
          GoRoute(
            path: '/login',
            name: 'login',
            builder: (context, state) => const LoginScreen(),
          ),
          GoRoute(
            path: '/register',
            name: 'register',
            builder: (context, state) => const RegisterScreen(),
          ),
          GoRoute(
            path: '/main/join-band',
            name: 'join-band',
            builder: (context, state) => const TestRouteMarker('join-band'),
          ),
          GoRoute(
            path: '/live',
            name: 'live-follow',
            builder: (context, state) => const TestRouteMarker('live-follow'),
          ),
          // Mirror production: the 5 main branches live under the real
          // MainShell, so tests exercise the bottom-first navigation (tab
          // bar / rail, Menu-in-bottom-bar sheet, pushed-mode Back).
          StatefulShellRoute.indexedStack(
            builder: (context, state, navigationShell) =>
                MainShell(navigationShell: navigationShell),
            branches: [
              StatefulShellBranch(
                observers: [BranchStackObserver(0)],
                routes: [
                  GoRoute(
                    path: '/main/home',
                    name: 'home',
                    builder: (context, state) => const TestRouteMarker('home'),
                  ),
                ],
              ),
              StatefulShellBranch(
                observers: [BranchStackObserver(1)],
                routes: [
                  GoRoute(
                    path: '/main/songs',
                    name: 'songs',
                    builder: (context, state) => const SongsListScreen(),
                    routes: [
                      GoRoute(
                        path: 'add',
                        name: 'add-song',
                        builder: (context, state) =>
                            const TestRouteMarker('add-song'),
                      ),
                      GoRoute(
                        path: ':id/edit',
                        name: 'edit-song',
                        builder: (context, state) =>
                            const TestRouteMarker('edit-song'),
                      ),
                      GoRoute(
                        path: ':id',
                        name: 'song',
                        builder: (context, state) =>
                            const TestRouteMarker('song'),
                      ),
                    ],
                  ),
                ],
              ),
              StatefulShellBranch(
                observers: [BranchStackObserver(2)],
                routes: [
                  GoRoute(
                    path: '/main/bands',
                    name: 'bands',
                    builder: (context, state) => const MyBandsScreen(),
                    routes: [
                      GoRoute(
                        path: 'create',
                        name: 'create-band',
                        builder: (context, state) =>
                            const TestRouteMarker('create-band'),
                      ),
                      GoRoute(
                        path: ':id',
                        name: 'the-band',
                        builder: (context, state) =>
                            const TestRouteMarker('the-band'),
                      ),
                      GoRoute(
                        path: ':id/edit',
                        name: 'edit-band',
                        builder: (context, state) =>
                            const TestRouteMarker('edit-band'),
                      ),
                      GoRoute(
                        path: ':id/songs',
                        name: 'band-songs',
                        builder: (context, state) =>
                            const TestRouteMarker('band-songs'),
                      ),
                      GoRoute(
                        path: ':id/setlists',
                        name: 'band-setlists',
                        builder: (context, state) =>
                            const TestRouteMarker('band-setlists'),
                      ),
                    ],
                  ),
                ],
              ),
              StatefulShellBranch(
                observers: [BranchStackObserver(3)],
                routes: [
                  GoRoute(
                    path: '/main/setlists',
                    name: 'setlists',
                    builder: (context, state) => const SetlistsListScreen(),
                    routes: [
                      GoRoute(
                        path: 'create',
                        name: 'create-setlist',
                        builder: (context, state) =>
                            const TestRouteMarker('create-setlist'),
                      ),
                      GoRoute(
                        path: ':id',
                        name: 'setlist-view',
                        builder: (context, state) =>
                            const TestRouteMarker('setlist-view'),
                      ),
                      GoRoute(
                        path: ':id/edit',
                        name: 'edit-setlist',
                        builder: (context, state) =>
                            const TestRouteMarker('edit-setlist'),
                      ),
                    ],
                  ),
                ],
              ),
              StatefulShellBranch(
                observers: [BranchStackObserver(4)],
                routes: [
                  GoRoute(
                    path: '/main/profile',
                    name: 'profile',
                    builder: (context, state) =>
                        const TestRouteMarker('profile'),
                  ),
                ],
              ),
            ],
          ),
        ],
  );
}

Future<GoRouter> pumpRoutedTestApp(
  WidgetTester tester, {
  required String initialLocation,
  List<dynamic> overrides = const [],
  List<RouteBase>? routes,
  ThemeMode? themeMode,
  double textScale = 1.0,
  Key? boundaryKey,
  bool productionRoutes = false,
  Widget Function(Widget app)? around,
}) async {
  // The menu registry is process-global; wipe it so a previous test's
  // published items (with closures over disposed containers) can't leak in.
  MenuScopeRegistry.reset();
  BranchStackObserver.reset();
  final container = ProviderContainer(overrides: overrides.cast());
  // Production routes render the real screens (design renders); no analytics
  // observer, it needs a Firebase app.
  final router = productionRoutes
      ? createAppRouter(
          authClient: TestAuthRouterClient(),
          initialLocation: initialLocation,
          enableAuthRedirect: false,
          observers: const [],
        )
      : createRoutedTestRouter(
          initialLocation: initialLocation,
          routes: routes,
        );

  addTearDown(container.dispose);
  addTearDown(router.dispose);

  Widget app = themeMode == null
      ? MaterialApp.router(routerConfig: router)
      : MaterialApp.router(
          routerConfig: router,
          debugShowCheckedModeBanner: false,
          theme: MonoPulseTheme.lightTheme,
          darkTheme: MonoPulseTheme.theme,
          themeMode: themeMode,
          // Same wrapping as lib/main.dart: user text scale, then AdaptiveTextScale.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: AdaptiveTextScale(child: child ?? const SizedBox.shrink()),
          ),
        );
  if (boundaryKey != null) {
    app = RepaintBoundary(key: boundaryKey, child: app);
  }
  app = UncontrolledProviderScope(container: container, child: app);
  await tester.pumpWidget(around?.call(app) ?? app);
  await tester.pump();

  return router;
}

/// NOTE: this reports the last top-level `go` location; routes opened with
/// `pushNamed` do NOT update it. For pushed routes assert the rendered
/// `TestRouteMarker` text instead.
Uri currentRouterUri(GoRouter router) {
  return router.routeInformationProvider.value.uri;
}
