import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/band.dart';
import '../models/rehearsal.dart';
import '../models/setlist.dart';
import '../models/song.dart';
import '../models/song_lab.dart';
import '../models/tuner_launch_context.dart';
import '../providers/auth/auth_provider.dart';
import '../providers/data/data_providers.dart';
import '../screens/auth/forgot_password_screen.dart';
import '../screens/auth/register_screen.dart';
import '../screens/bands/band_about_screen.dart';
import '../screens/bands/band_invite_screen.dart';
import '../screens/bands/band_members_screen.dart';
import '../screens/bands/band_setlists_screen.dart';
import '../screens/bands/band_songs_screen.dart';
import '../screens/bands/create_band_screen.dart';
import '../screens/bands/join_band_screen.dart';
import '../screens/bands/join_welcome_screen.dart';
import '../screens/bands/my_bands_screen.dart';
import '../screens/bands/rehearsals/rehearsal_detail_screen.dart';
import '../screens/bands/rehearsals/rehearsal_edit_screen.dart';
import '../screens/bands/rehearsals/rehearsals_list_screen.dart';
import '../screens/bands/the_band_screen.dart';
import '../screens/home_screen.dart';
import '../screens/live/live_follow_screen.dart';
import '../screens/login_screen.dart';
import '../screens/main_shell.dart';
import '../screens/metronome_screen.dart';
import '../screens/practice_regions_screen.dart';
import '../screens/practice_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/recorder_screen.dart';
import '../screens/setlists/create_setlist_screen.dart';
import '../screens/setlists/event_share_screen.dart';
import '../screens/setlists/setlist_view_screen.dart';
import '../screens/setlists/setlists_list_screen.dart';
import '../screens/settings/app_settings_screen.dart';
import '../screens/songs/add_song_screen.dart';
import '../screens/songs/canonical_browse_screen.dart';
import '../screens/songs/models/song_form_data.dart';
import '../screens/songs/song_duplicates_screen.dart';
import '../screens/songs/song_page_screen.dart';
import '../screens/songs/songs_list_screen.dart';
import '../screens/tuner_screen.dart';
import '../services/analytics_service.dart';
import '../services/event_share_service.dart';
import '../widgets/route_load_error.dart';
import 'branch_stack_observer.dart';

/// Builds the Song Page from a songs-branch route state. `extra` may be a
/// bare [Song], a `{song, bandId}` map, or null (deep link / web refresh —
/// the page then resolves the song by id from the live stream). The band
/// scope survives refresh via the `bandId` query parameter.
SongPageScreen _songPageFromState(GoRouterState state, {String? tab}) {
  final extra = state.extra;
  Song? song;
  String? bandId;
  if (extra is Song) {
    song = extra;
  } else if (extra is Map) {
    final rawSong = extra['song'];
    final rawBandId = extra['bandId'];
    song = rawSong is Song ? rawSong : null;
    bandId = rawBandId is String ? rawBandId : null;
  }
  bandId ??= state.uri.queryParameters['bandId'];
  return SongPageScreen(
    songId: state.pathParameters['id']!,
    initialSong: song,
    bandId: bandId,
    initialTab: tab ?? state.uri.queryParameters['tab'],
  );
}

/// On web, go_router JSON-encodes `extra` into browser `history.state`; when
/// the browser back/forward button restores an entry, `extra` comes back as a
/// decoded Map, not the original object. Treat any wrong type as absent so
/// resolvers reload by id instead of crashing on a cast.
T? _extraAs<T>(GoRouterState state) {
  final extra = state.extra;
  return extra is T ? extra : null;
}

/// Minimal auth surface needed by the app router.
abstract class AuthRouterClient {
  Stream<User?> authStateChanges();

  User? get currentUser;
}

/// Production auth adapter for GoRouter redirects.
class FirebaseAuthRouterClient implements AuthRouterClient {
  FirebaseAuthRouterClient([FirebaseAuth? auth])
    : _auth = auth ?? FirebaseAuth.instance;

  final FirebaseAuth _auth;

  @override
  Stream<User?> authStateChanges() => _auth.authStateChanges();

  @override
  User? get currentUser => _auth.currentUser;
}

/// Refresh listenable for the router that also tracks whether the first auth
/// state has arrived.
///
/// On cold start Firebase Auth reports `currentUser == null` until it restores
/// the persisted session. [resolved] lets the redirect avoid making a
/// logged-out decision during that gap — which otherwise sends an
/// already-authenticated user to /login and orphans an incoming join deep link.
class GoRouterRefreshStream extends ChangeNotifier {
  GoRouterRefreshStream(AuthRouterClient client) {
    resolved = client.currentUser != null;
    _subscription = client.authStateChanges().listen((_) {
      resolved = true;
      notifyListeners();
    });
  }

  bool resolved = false;
  late final StreamSubscription<User?> _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

/// Root navigator key for GoRouter.
final _rootNavigatorKey = GlobalKey<NavigatorState>();

/// Production GoRouter configuration for FlowGroove.
final GoRouter appRouter = createAppRouter();

/// The root observer that gives every named route a `screen_view` event.
/// Without this, only hand-instrumented screens were ever tracked. Returns
/// empty when Firebase isn't up (unit tests, config failure) so the router
/// still builds.
List<NavigatorObserver> _analyticsObservers() {
  try {
    if (Firebase.apps.isEmpty) return const [];
    return [
      FirebaseAnalyticsObserver(
        analytics: FirebaseAnalytics.instance,
        // A screen view is an SDK call of its own, outside AnalyticsService.
        routeFilter: (route) =>
            route is PageRoute && !AnalyticsService.isGuestVisit,
      ),
    ];
  } catch (_) {
    return const [];
  }
}

/// Creates a GoRouter with injectable auth and route configuration.
GoRouter createAppRouter({
  AuthRouterClient? authClient,
  String initialLocation = '/login',
  GlobalKey<NavigatorState>? navigatorKey,
  List<RouteBase>? routes,
  bool enableAuthRedirect = true,
  List<NavigatorObserver>? observers,
}) {
  final resolvedAuthClient = authClient ?? FirebaseAuthRouterClient();
  final authRefresh = enableAuthRedirect
      ? GoRouterRefreshStream(resolvedAuthClient)
      : null;

  return GoRouter(
    navigatorKey: navigatorKey ?? _rootNavigatorKey,
    initialLocation: initialLocation,
    observers: observers ?? _analyticsObservers(),
    refreshListenable: authRefresh,
    redirect: enableAuthRedirect
        ? (context, state) {
            final isLoggedIn = resolvedAuthClient.currentUser != null;
            unawaited(
              AnalyticsService.onLocation(
                state.matchedLocation,
                signedIn: isLoggedIn,
              ),
            );
            // The shared demo account is read-only and must never join a real
            // band; treat it like a logged-out visitor for the invite flow so
            // it lands on the Welcome screen (which signs it out before login).
            final isDemo =
                resolvedAuthClient.currentUser?.email == 'demo@flowgroove.app';
            final isLoggingIn = state.matchedLocation == '/login';
            final isRegistering = state.matchedLocation == '/register';
            final isJoinWelcome = state.matchedLocation == '/join-welcome';
            final isLive = state.matchedLocation == '/live';
            final isOnMain = state.matchedLocation.startsWith('/main');
            final joinCode = state.uri.queryParameters['code'];

            // Shared event link. Deliberately reachable SIGNED OUT: a venue's
            // art director or a wedding couple gets a read-only view and can
            // suggest changes without ever creating an account. The token
            // itself is the grant, and the server scopes the payload to it, so
            // there is nothing here for the auth redirect to protect.
            if (state.matchedLocation == '/event' ||
                state.matchedLocation == '/event/') {
              return null;
            }

            // External join App Link / web deep link (/join or /join/) — map it
            // to the in-app join flow. When logged out, stash the code so login
            // can resume the join.
            final isExternalJoin =
                state.matchedLocation == '/join' ||
                state.matchedLocation == '/join/';
            if (isExternalJoin) {
              // On cold start Firebase Auth has not restored the session yet, so
              // currentUser is briefly null. Deciding now would treat an
              // authenticated user as logged out and orphan the join. Hold on the
              // /join spinner until the first auth state is known — the
              // refreshListenable re-runs this redirect once it is.
              if (authRefresh != null && !authRefresh.resolved) return null;
              AnalyticsService.logInviteLinkOpened();
              if (joinCode == null || joinCode.isEmpty) {
                return isLoggedIn ? '/main/bands' : '/login';
              }
              // A real (non-demo) signed-in user joins directly. A logged-out
              // OR demo visitor is shown the invite Welcome screen, which
              // previews the band and hands off to login (stashing the code so
              // the join resumes afterwards).
              if (isLoggedIn && !isDemo) {
                return '/main/join-band?code=$joinCode';
              }
              return '/join-welcome?code=$joinCode';
            }

            // Match /join's cold-start wait so restored sessions reach /live.
            if (isLive && authRefresh != null && !authRefresh.resolved) {
              return null;
            }

            // Not logged in and not on auth pages -> go to login.
            // If a join link (with ?code=) was opened while logged out, stash
            // the code so the login flow can resume the join afterwards.
            if (!isLoggedIn &&
                !isLoggingIn &&
                !isRegistering &&
                !isJoinWelcome) {
              if (state.matchedLocation == '/main/join-band' &&
                  joinCode != null &&
                  joinCode.isNotEmpty) {
                unawaited(PendingJoinCodeStore().setPendingJoinCode(joinCode));
              }
              final liveSession = state.uri.queryParameters['s'];
              if (isLive && liveSession != null && liveSession.isNotEmpty) {
                unawaited(
                  PendingLiveSessionStore().setPendingLiveSession(liveSession),
                );
                return '/login?next=live';
              }
              return '/login';
            }

            // Logged in and on auth pages -> go to main
            if (isLoggedIn &&
                (isLoggingIn || isRegistering) &&
                !authScreenNavigating) {
              return '/main/home';
            }

            // Logged in but on /main without child route -> go to home
            if (isLoggedIn && isOnMain && state.matchedLocation == '/main') {
              return '/main/home';
            }

            return null;
          }
        : null,
    routes: routes ?? _buildAppRoutes(),
  );
}

/// GoRouter routes for FlowGroove.
///
/// Features:
/// - Type-safe navigation with path parameters
/// - Deep linking support via flowgroove:// scheme and https://flowgroove.app
/// - Nested routes for main app shell
/// - Auth state redirect on startup
///
/// Usage:
/// ```dart
/// // In widgets:
/// context.goSongs();
/// context.goEditSong(song);
/// ```
List<RouteBase> _buildAppRoutes() {
  return [
    // Auth routes (public)
    GoRoute(
      path: '/login',
      name: 'login',
      builder: (context, state) => LoginScreen(
        forLiveSession: state.uri.queryParameters['next'] == 'live',
      ),
    ),
    GoRoute(
      path: '/register',
      name: 'register',
      builder: (context, state) => const RegisterScreen(),
    ),
    GoRoute(
      path: '/forgot-password',
      name: 'forgot-password',
      builder: (context, state) => const ForgotPasswordScreen(),
    ),
    // External join deep link target (App Link / web). The global redirect
    // always routes this onward (to join-band or login), so this builder is
    // only a brief placeholder.
    GoRoute(
      path: '/join',
      name: 'join-deeplink',
      builder: (context, state) =>
          const Scaffold(body: Center(child: CircularProgressIndicator())),
    ),
    GoRoute(
      path: '/live',
      name: 'live-follow',
      builder: (context, state) =>
          LiveFollowScreen(sessionId: state.uri.queryParameters['s'] ?? ''),
    ),
    // Invite Welcome screen. The /join redirect sends logged-out and demo
    // visitors here (with the code preserved) so they see the band they've
    // been invited to before logging in and auto-joining.
    GoRoute(
      path: '/join-welcome',
      name: 'join-welcome',
      builder: (context, state) =>
          JoinWelcomeScreen(code: state.uri.queryParameters['code'] ?? ''),
    ),

    // Shared event link (`https://app.flowgroove.app/#/event?t=<id>.<secret>`).
    // No auth: the token is the grant. See the redirect above.
    GoRoute(
      path: '/event',
      name: 'event-share',
      builder: (context, state) => EventShareScreen(
        token: eventTokenFromUri(state.uri),
        ownerUid: state.uri.queryParameters['ownerUid'],
        setlistId: state.uri.queryParameters['setlistId'],
      ),
    ),

    // Main app shell - using StatefulShellRoute.indexedStack for proper bottom nav
    StatefulShellRoute.indexedStack(
      builder: (context, state, navigationShell) {
        return MainShell(navigationShell: navigationShell);
      },
      branches: [
        // Home branch
        StatefulShellBranch(
          observers: [BranchStackObserver(0), ..._analyticsObservers()],
          routes: [
            GoRoute(
              path: '/main/home',
              name: 'home',
              builder: (context, state) => const HomeScreen(),
            ),
          ],
        ),
        // Songs branch
        StatefulShellBranch(
          observers: [BranchStackObserver(1), ..._analyticsObservers()],
          routes: [
            GoRoute(
              path: '/main/songs',
              name: 'songs',
              builder: (context, state) => const SongsListScreen(),
              routes: [
                GoRoute(
                  path: 'duplicates',
                  name: 'song-duplicates',
                  builder: (context, state) => const SongDuplicatesScreen(),
                ),
                GoRoute(
                  path: 'catalog',
                  name: 'canonical-browse',
                  builder: (context, state) => const CanonicalBrowseScreen(),
                ),
                GoRoute(
                  path: 'add',
                  name: 'add-song',
                  builder: (context, state) {
                    final bandId = state.uri.queryParameters['bandId'];
                    return AddSongScreen(
                      bandId: bandId,
                      initialFormData: state.extra is SongFormData
                          ? state.extra! as SongFormData
                          : null,
                    );
                  },
                ),
                // Legacy deep-link routes: both funnel into the Song Page on
                // the matching tab, so old links and call sites keep working.
                GoRoute(
                  path: ':id/lab',
                  name: 'song-lab',
                  builder: (context, state) =>
                      _songPageFromState(state, tab: 'lab'),
                ),
                GoRoute(
                  path: ':id/edit',
                  name: 'edit-song',
                  builder: (context, state) =>
                      _songPageFromState(state, tab: 'edit'),
                ),
                // The Song Page (Sheet · Edit · Lab). Declared last: ':id'
                // would otherwise greedily match the literal children above.
                // Band copies MUST be opened with ?bandId= (query param, so it
                // survives refresh/history) — without it the page treats the
                // song as personal and saves to the wrong copy.
                GoRoute(
                  path: ':id',
                  name: 'song',
                  builder: (context, state) => _songPageFromState(state),
                ),
              ],
            ),
          ],
        ),
        // Bands branch
        StatefulShellBranch(
          observers: [BranchStackObserver(2), ..._analyticsObservers()],
          routes: [
            GoRoute(
              path: '/main/bands',
              name: 'bands',
              builder: (context, state) => const MyBandsScreen(),
              routes: [
                // NOTE: the literal 'create' route MUST be declared before the
                // parameterized ':id' route. go_router matches child routes in
                // declaration order, so if ':id' came first it would greedily
                // match '/main/bands/create' as a band with id="create" and
                // show "Failed to load band data" instead of the create screen.
                GoRoute(
                  path: 'create',
                  name: 'create-band',
                  builder: (context, state) => const CreateBandScreen(),
                ),
                GoRoute(
                  path: ':id',
                  name: 'the-band',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => TheBandScreen(band: band),
                  ),
                ),
                GoRoute(
                  path: ':id/edit',
                  name: 'edit-band',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => CreateBandScreen(band: band),
                  ),
                ),
                GoRoute(
                  path: ':id/songs',
                  name: 'band-songs',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => BandSongsScreen(band: band),
                  ),
                ),
                GoRoute(
                  path: ':id/setlists',
                  name: 'band-setlists',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => BandSetlistsScreen(band: band),
                  ),
                ),
                // Band setlist detail lives UNDER the bands branch (not the
                // shared /main/setlists/:id) so the shell's pushed-bar title
                // resolves to the setlist's own name, not the band-setlists
                // list title, and you stay in the Bands tab.
                GoRoute(
                  path: ':id/setlists/:setlistId',
                  name: 'band-setlist-view',
                  builder: (context, state) {
                    final bandId = state.pathParameters['id'];
                    return SetlistRouteResolver(
                      setlistId: state.pathParameters['setlistId'],
                      bandId: bandId,
                      extra: _extraAs<Setlist>(state),
                      builder: (live) => SetlistViewScreen(
                        setlist: live,
                        bandId: bandId,
                        storageScope: SetlistStorageScope.band,
                      ),
                    );
                  },
                ),
                GoRoute(
                  path: ':id/about',
                  name: 'band-about',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => BandAboutScreen(band: band),
                  ),
                ),
                GoRoute(
                  path: ':id/invite',
                  name: 'band-invite',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => BandInviteScreen(band: band),
                  ),
                ),
                GoRoute(
                  path: ':id/members',
                  name: 'band-members',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => BandMembersScreen(band: band),
                  ),
                ),
                GoRoute(
                  path: ':id/rehearsals',
                  name: 'band-rehearsals',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => RehearsalsListScreen(band: band),
                  ),
                ),
                // 'create' before ':rid' so it isn't matched as rid="create".
                GoRoute(
                  path: ':id/rehearsals/create',
                  name: 'create-rehearsal',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    extra: _extraAs<Band>(state),
                    builder: (band) => RehearsalEditScreen(band: band),
                  ),
                ),
                GoRoute(
                  path: ':id/rehearsals/:rid/edit',
                  name: 'edit-rehearsal',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    builder: (band) => RehearsalRouteResolver(
                      bandId: band.id,
                      rehearsalId: state.pathParameters['rid']!,
                      extra: _extraAs<Rehearsal>(state),
                      builder: (rehearsal) =>
                          RehearsalEditScreen(band: band, rehearsal: rehearsal),
                    ),
                  ),
                ),
                GoRoute(
                  path: ':id/rehearsals/:rid',
                  name: 'rehearsal-detail',
                  builder: (context, state) => BandRouteResolver(
                    bandId: state.pathParameters['id'],
                    builder: (band) => RehearsalDetailScreen(
                      band: band,
                      rehearsalId: state.pathParameters['rid']!,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        // Setlists branch
        StatefulShellBranch(
          observers: [BranchStackObserver(3), ..._analyticsObservers()],
          routes: [
            GoRoute(
              path: '/main/setlists',
              name: 'setlists',
              builder: (context, state) => const SetlistsListScreen(),
              routes: [
                GoRoute(
                  path: 'create',
                  name: 'create-setlist',
                  builder: (context, state) {
                    final bandId = state.uri.queryParameters['bandId'];
                    final scope =
                        state.uri.queryParameters['scope'] ==
                            SetlistStorageScope.band.name
                        ? SetlistStorageScope.band
                        : SetlistStorageScope.personal;
                    return CreateSetlistScreen(
                      bandId: bandId,
                      storageScope: scope,
                    );
                  },
                ),
                // 'create' is declared above the parameterized ':id' route
                // for the same reason as the bands branch: go_router matches
                // child routes in declaration order, so ':id' first would
                // greedily match '/main/setlists/create' as a setlist with
                // id="create".
                GoRoute(
                  path: ':id',
                  name: 'setlist-view',
                  builder: (context, state) {
                    final setlist = _extraAs<Setlist>(state);
                    final scope =
                        state.uri.queryParameters['scope'] ==
                            SetlistStorageScope.band.name
                        ? SetlistStorageScope.band
                        : SetlistStorageScope.personal;
                    final bandId = state.uri.queryParameters['bandId'];
                    return SetlistRouteResolver(
                      setlistId: state.pathParameters['id'],
                      bandId: bandId,
                      extra: setlist,
                      builder: (live) => SetlistViewScreen(
                        setlist: live,
                        bandId: bandId,
                        storageScope: scope,
                      ),
                    );
                  },
                ),
                GoRoute(
                  path: ':id/edit',
                  name: 'edit-setlist',
                  builder: (context, state) {
                    final scope =
                        state.uri.queryParameters['scope'] ==
                            SetlistStorageScope.band.name
                        ? SetlistStorageScope.band
                        : SetlistStorageScope.personal;
                    final bandId = state.uri.queryParameters['bandId'];
                    return SetlistRouteResolver(
                      setlistId: state.pathParameters['id'],
                      bandId: bandId,
                      extra: _extraAs<Setlist>(state),
                      forEditing: true,
                      builder: (opened) => CreateSetlistScreen(
                        setlist: opened,
                        bandId: bandId,
                        storageScope: scope,
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        ),
        // Profile branch
        StatefulShellBranch(
          observers: [BranchStackObserver(4), ..._analyticsObservers()],
          routes: [
            GoRoute(
              path: '/main/profile',
              name: 'profile',
              builder: (context, state) => const ProfileScreen(),
            ),
          ],
        ),
      ],
    ),

    // Tool screens and Join Band are pushed on top of the
    // shell via the root navigator instead of living in a shell branch. That
    // way there's always a shell screen underneath to pop back to, so system
    // back (and the app bar back arrow) return to the app instead of exiting
    // it. Names/paths are unchanged so the deep-link redirect below (which
    // returns '/main/join-band?code=...' as a location string) still resolves.
    GoRoute(
      path: '/main/metronome',
      name: 'metronome',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) => const MetronomeScreen(),
    ),
    GoRoute(
      path: '/main/practice',
      name: 'practice',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) => const PracticeScreen(),
    ),
    GoRoute(
      path: '/main/recorder',
      name: 'recorder',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) {
        return RecorderScreen(
          autoStart: state.uri.queryParameters['autostart'] == '1',
        );
      },
    ),
    // Flat sibling of /main/recorder rather than a child: nesting under a
    // root-parented route loses the root navigator for the child.
    GoRoute(
      path: '/main/audio-note/:id',
      name: 'audio-note',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) {
        final extra = _extraAs<Map<Object?, Object?>>(state);
        final rawEntry = extra?['entry'];
        final rawBandId = extra?['bandId'];
        // extra doesn't survive a refresh, a deep link, or browser history
        // restoration (which hands back decoded JSON); there's no id-only
        // lookup for a lab entry, so send them back to the list.
        if (rawEntry is! SongLabEntry) return const RecorderScreen();
        return PracticeRegionsScreen(
          entry: rawEntry,
          bandId: rawBandId is String ? rawBandId : null,
        );
      },
    ),
    GoRoute(
      path: '/main/practice-regions/:id',
      name: 'practice-regions',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) {
        final extra = _extraAs<Map<Object?, Object?>>(state);
        final rawEntry = extra?['entry'];
        final rawBandId = extra?['bandId'];
        // extra doesn't survive a refresh, a deep link, or browser history
        // restoration (which hands back decoded JSON); there's no id-only
        // lookup for a lab entry, so send them back to the list.
        if (rawEntry is! SongLabEntry) return const RecorderScreen();
        return PracticeRegionsScreen(
          entry: rawEntry,
          bandId: rawBandId is String ? rawBandId : null,
        );
      },
    ),
    GoRoute(
      path: '/main/tuner',
      name: 'tuner',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) {
        return TunerScreen(
          launchContext: state.extra is TunerLaunchContext
              ? state.extra! as TunerLaunchContext
              : null,
        );
      },
    ),
    GoRoute(
      path: '/main/settings',
      name: 'settings',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) => const AppSettingsScreen(),
    ),
    GoRoute(
      path: '/main/join-band',
      name: 'join-band',
      parentNavigatorKey: _rootNavigatorKey,
      builder: (context, state) {
        final code = state.uri.queryParameters['code'];
        return JoinBandScreen(inviteCode: code);
      },
    ),
  ];
}

/// Extension on BuildContext for type-safe navigation.
///
/// Provides convenient methods for navigating to named routes
/// with proper type handling for path parameters and extra data.
extension GoRouterExtension on BuildContext {
  /// Navigate to home/dashboard.
  void goHome() => goNamed('home');

  /// Navigate to songs list.
  void goSongs() => goNamed('songs');

  /// Navigate to add song screen.
  void goAddSong({String? bandId, SongFormData? initialFormData}) {
    final Map<String, dynamic> params = bandId != null
        ? {'bandId': bandId}
        : {};
    goNamed('add-song', queryParameters: params, extra: initialFormData);
  }

  /// Navigate to edit song screen. Band copies MUST pass [bandId] — it scopes
  /// the save to the band's song (updateBandSong) and, as a query parameter,
  /// survives web refresh/history where `extra` does not. Without it the page
  /// silently edits the PERSONAL copy.
  void goEditSong(Song song, {String? bandId}) => goNamed(
    'edit-song',
    pathParameters: {'id': song.id},
    queryParameters: {'bandId': ?bandId},
    extra: {'song': song, 'bandId': ?bandId},
  );

  /// Navigate to bands list.
  void goBands() => goNamed('bands');

  /// Navigate to create band screen.
  void goCreateBand() => goNamed('create-band');

  /// Navigate to edit band screen.
  void goEditBand(Band band) =>
      goNamed('edit-band', pathParameters: {'id': band.id}, extra: band);

  /// Navigate to the band screen (band details page).
  void goTheBand(Band band) =>
      goNamed('the-band', pathParameters: {'id': band.id}, extra: band);

  /// Navigate to join band screen. Pushed on the root navigator (see
  /// [_buildAppRoutes]) so back returns to whatever screen is underneath
  /// instead of exiting the app.
  void goJoinBand() => pushNamed('join-band');

  /// Navigate to band songs screen.
  void goBandSongs(Band band) =>
      goNamed('band-songs', pathParameters: {'id': band.id}, extra: band);

  /// Navigate to band setlists screen.
  void goBandSetlists(Band band) =>
      goNamed('band-setlists', pathParameters: {'id': band.id}, extra: band);

  /// Navigate to band about screen.
  void goBandAbout(Band band) =>
      goNamed('band-about', pathParameters: {'id': band.id}, extra: band);

  /// Navigate to setlists list.
  void goSetlists() => goNamed('setlists');

  /// Navigate to create setlist screen.
  void goCreateSetlist({
    String? bandId,
    SetlistStorageScope storageScope = SetlistStorageScope.personal,
  }) {
    final Map<String, dynamic> params = {};
    if (bandId != null) params['bandId'] = bandId;
    if (storageScope == SetlistStorageScope.band) {
      params['scope'] = SetlistStorageScope.band.name;
    }
    goNamed('create-setlist', queryParameters: params);
  }

  /// Navigate to create shared band setlist screen.
  void goCreateBandSetlist(Band band) {
    goCreateSetlist(bandId: band.id, storageScope: SetlistStorageScope.band);
  }

  /// Navigate to edit setlist screen.
  void goEditSetlist(Setlist setlist) => goNamed(
    'edit-setlist',
    pathParameters: {'id': setlist.id},
    extra: setlist,
  );

  /// Navigate to profile screen.
  void goProfile() => goNamed('profile');

  /// Navigate to metronome screen. Pushed on the root navigator (see
  /// [_buildAppRoutes]) so back returns to whatever screen is underneath
  /// instead of exiting the app.
  void goMetronome() => pushNamed('metronome');

  /// Navigate to tuner screen. Pushed on the root navigator (see
  /// [_buildAppRoutes]) so back returns to whatever screen is underneath
  /// instead of exiting the app.
  void goTuner({TunerLaunchContext? launchContext}) =>
      pushNamed('tuner', extra: launchContext);

  /// Open a recording in the audio note editor (trim, waveform, notes, share).
  void goAudioNote(SongLabEntry entry, {String? bandId}) => pushNamed(
    'audio-note',
    pathParameters: {'id': entry.id},
    extra: {'entry': entry, 'bandId': bandId},
  );

  /// Open named regions for looping a recording or a transition.
  void goPracticeRegions(SongLabEntry entry, {String? bandId}) => pushNamed(
    'practice-regions',
    pathParameters: {'id': entry.id},
    extra: {'entry': entry, 'bandId': bandId},
  );

  /// Navigate to login screen.
  void goLogin() => goNamed('login');

  /// Navigate to register screen.
  void goRegister() => goNamed('register');

  /// Navigate to forgot password screen.
  void goForgotPassword() => goNamed('forgot-password');
}

/// Resolves the [Band] for band detail routes.
///
/// go_router does NOT persist `state.extra` across app restarts or deep links,
/// so a band route opened by route restoration (e.g. after an app update) has a
/// null Band and previously showed "Failed to load band data". This widget
/// falls back to looking the band up by its id from the user's loaded bands.
class BandRouteResolver extends ConsumerWidget {
  const BandRouteResolver({
    required this.bandId,
    required this.builder,
    this.extra,
    super.key,
  });

  final String? bandId;
  final Band? extra;
  final Widget Function(Band band) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Prefer the live band from the stream so edits made elsewhere (name, tags,
    // description, member roles) show up without re-navigating. `extra` is only a
    // navigation-time snapshot, used as a fallback while the stream loads or if
    // the band isn't in the list yet.
    final bandsAsync = ref.watch(bandsProvider);
    final bands = bandsAsync.asData?.value;
    if (bands != null) {
      for (final candidate in bands) {
        if (candidate.id == bandId) return builder(candidate);
      }
      // The stream has data and this band is NOT in it — the user left or was
      // removed. Do not fall back to the stale `extra` snapshot: it would
      // render band metadata with permission gates that can never succeed.
      return _bandLoadError(context);
    }

    if (extra != null) return builder(extra!);
    if (bandsAsync.hasFailed) {
      return RouteLoadError(
        message: 'Could not load this band.',
        onRetry: () => reloadList(ref, bandsProvider),
      );
    }
    return _routeLoading;
  }

  Widget _bandLoadError(BuildContext context) =>
      const RouteLoadError(message: 'Failed to load band data');
}

/// Resolves the [Setlist] for the setlist-view and edit-setlist routes.
///
/// Same rationale as [BandRouteResolver]: `state.extra` is a navigation-time
/// snapshot that go_router does not persist across restarts/deep links, and it
/// goes stale if the setlist was renamed elsewhere (#91). Prefer the live
/// setlist from the stream; fall back to `extra` only until the list has
/// loaded: a loaded list without the setlist means it was deleted.
///
/// [forEditing] opens a form instead of a view. The form fills its fields once
/// and compares them on save with the copy it was given, so it waits for the
/// live setlist and then keeps that copy: a newer one would make fields the
/// user never touched look like their edits. (Saving looks up the newest
/// stored copy itself.) `extra` opens the form only when loading failed.
class SetlistRouteResolver extends ConsumerStatefulWidget {
  const SetlistRouteResolver({
    required this.setlistId,
    required this.bandId,
    required this.builder,
    this.extra,
    this.forEditing = false,
    super.key,
  });

  final String? setlistId;
  final String? bandId;
  final Setlist? extra;
  final bool forEditing;
  final Widget Function(Setlist setlist) builder;

  @override
  ConsumerState<SetlistRouteResolver> createState() =>
      _SetlistRouteResolverState();
}

class _SetlistRouteResolverState extends ConsumerState<SetlistRouteResolver> {
  /// The copy the form was opened with, see [SetlistRouteResolver.forEditing].
  Setlist? _opened;

  @override
  void didUpdateWidget(SetlistRouteResolver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.setlistId != widget.setlistId ||
        oldWidget.bandId != widget.bandId) {
      _opened = null;
    }
  }

  Widget _show(Setlist setlist) {
    if (widget.forEditing) _opened = setlist;
    return KeyedSubtree(
      key: ValueKey((widget.bandId, widget.setlistId)),
      child: widget.builder(setlist),
    );
  }

  /// Without a live setlist: the snapshot, an error or a spinner.
  Widget _showFallback({required bool failed, required VoidCallback onRetry}) {
    final extra = widget.extra;
    if (extra != null && (failed || !widget.forEditing)) return _show(extra);
    if (!failed) return _routeLoading;
    return RouteLoadError(
      message: 'Could not load this setlist.',
      onRetry: onRetry,
    );
  }

  @override
  Widget build(BuildContext context) {
    final SetlistRouteResolver(:setlistId, :bandId) = widget;
    final bands = bandId == null ? null : ref.watch(bandsProvider).value;
    if (_opened case final opened?) return _show(opened);

    // A guest cannot run the band-setlists LIST query, so for them this used to
    // fall through to `extra` — the navigation-time snapshot. Tapping in from
    // "Guest appearances" worked; a refresh or a cold link had no `extra` and
    // sat on a spinner for ever. They resolve from the scoped event payload
    // instead, which needs nothing but the two route ids.
    //
    // Hydration lives HERE and not in the screen so there is one owner: the
    // resolver decides which Setlist, the screen decides which songs.
    // `== true` on purpose: null means the band list has not loaded, and a
    // guest guessed as a member here would fall through to the band-setlists
    // query the rules deny them. Unknown falls to `extra`/spinner and resolves
    // a beat later.
    if (bandId != null &&
        setlistId != null &&
        isEventGuestOf(bands, bandId) == true) {
      final provider = eventViewProvider((bandId, setlistId));
      final event = ref.watch(provider);
      if (event.value case final view?) {
        return _show(setlistFromEventView(view, bandId));
      }
      return _showFallback(
        failed: event.hasFailed,
        onRetry: () => reloadList(ref, provider),
      );
    }

    final provider = bandId != null
        ? bandSetlistsProvider(bandId)
        : setlistsProvider;
    final setlistsAsync = ref.watch(provider);
    final setlists = setlistsAsync.asData?.value;
    if (setlists != null) {
      for (final candidate in setlists) {
        if (candidate.id == setlistId) return _show(candidate);
      }
      // While it loads again (after a save) the list may still be the old one.
      if (!setlistsAsync.isLoading) {
        return const RouteLoadError(
          message: 'This setlist was deleted or you no longer have access.',
        );
      }
    }
    return _showFallback(
      failed: setlistsAsync.hasFailed,
      onRetry: () => reloadList(ref, provider),
    );
  }
}

const _routeLoading = Scaffold(
  body: Center(child: CircularProgressIndicator()),
);

/// Resolves the [Rehearsal] for the edit-rehearsal route. `extra` is gone after
/// a page refresh; without this the form opened empty and saved a duplicate.
///
/// Like [SetlistRouteResolver.forEditing]: the form opens with the stored
/// rehearsal and keeps that copy; `extra` is used only when loading failed.
class RehearsalRouteResolver extends ConsumerStatefulWidget {
  const RehearsalRouteResolver({
    required this.bandId,
    required this.rehearsalId,
    required this.builder,
    this.extra,
    super.key,
  });

  final String bandId;
  final String rehearsalId;
  final Rehearsal? extra;
  final Widget Function(Rehearsal rehearsal) builder;

  @override
  ConsumerState<RehearsalRouteResolver> createState() =>
      _RehearsalRouteResolverState();
}

class _RehearsalRouteResolverState
    extends ConsumerState<RehearsalRouteResolver> {
  Rehearsal? _opened;

  @override
  void didUpdateWidget(RehearsalRouteResolver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rehearsalId != widget.rehearsalId ||
        oldWidget.bandId != widget.bandId) {
      _opened = null;
    }
  }

  Widget _show(Rehearsal rehearsal) {
    _opened = rehearsal;
    return KeyedSubtree(
      key: ValueKey((widget.bandId, widget.rehearsalId)),
      child: widget.builder(rehearsal),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_opened case final opened?) return _show(opened);
    final provider = rehearsalProvider((widget.bandId, widget.rehearsalId));
    final async = ref.watch(provider);
    if (async.value case final rehearsal?) return _show(rehearsal);
    if (async.hasFailed) {
      if (widget.extra case final extra?) return _show(extra);
      return RouteLoadError(
        message: 'Could not load this rehearsal.',
        onRetry: () => reloadList(ref, provider),
      );
    }
    if (async.isLoading) return _routeLoading;
    return const RouteLoadError(
      message: 'This rehearsal was deleted or you no longer have access.',
    );
  }
}

/// Reads both legacy web links and native links with a fragment.
String? eventTokenFromUri(Uri uri) =>
    uri.queryParameters['t'] ?? Uri.splitQueryString(uri.fragment)['t'];
