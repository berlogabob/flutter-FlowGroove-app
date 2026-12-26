import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../models/api_error.dart';
import '../../models/user.dart';
import '../../repositories/firestore_timeout.dart';
import '../../services/analytics_service.dart';
import '../../services/cache_service.dart';
import '../../services/secure_storage_service.dart';
import '../../utils/music_role_icon.dart';
import '../../utils/snackbar.dart';
import '../live_session_providers.dart';

/// Provider for the FirebaseAuth instance.
final firebaseAuthProvider = Provider<FirebaseAuth>((ref) {
  return FirebaseAuth.instance;
});

/// Provider for the FirebaseFirestore instance.
final firebaseFirestoreProvider = Provider<FirebaseFirestore>((ref) {
  return FirebaseFirestore.instance;
});

/// Lightweight adapter used to override analytics calls in tests.
class AnalyticsClient {
  Future<void> logLogin({required String loginMethod}) {
    return AnalyticsService.logLogin(loginMethod: loginMethod);
  }

  Future<void> logLoginSuccess({required String loginMethod}) {
    return AnalyticsService.logLoginSuccess(loginMethod: loginMethod);
  }

  Future<void> logDemoLogin() {
    return AnalyticsService.logDemoLogin();
  }

  Future<void> logLogout() {
    return AnalyticsService.logLogout();
  }

  Future<void> setUserProperties({
    required AppUser user,
    required int bandCount,
  }) {
    return AnalyticsService.setUserProperties(user: user, bandCount: bandCount);
  }
}

final analyticsClientProvider = Provider<AnalyticsClient>((ref) {
  return AnalyticsClient();
});

/// Storage boundary for pending invite codes captured before auth.
class PendingJoinCodeStore {
  /// Persists an invite code captured before the user authenticated (e.g. from
  /// a shared join link opened while logged out), so the login flow can resume
  /// the join afterwards.
  Future<void> setPendingJoinCode(String code) async {
    await secureStorage.write(key: 'pending_join_code', value: code);
  }

  Future<String?> getAndClearPendingJoinCode() async {
    final code = await secureStorage.read(key: 'pending_join_code');
    if (code != null) {
      await secureStorage.delete(key: 'pending_join_code');
    }
    return code;
  }
}

final pendingJoinCodeStoreProvider = Provider<PendingJoinCodeStore>((ref) {
  return PendingJoinCodeStore();
});

/// Storage boundary for a share token captured before auth.
///
/// Same shape as [PendingJoinCodeStore], for the same reason: someone opens a
/// shared event link, discovers they were given something to EDIT, and has to
/// sign in first. Editing requires an account (so every change carries an
/// author); reading and suggesting never do. Without this the token is lost at
/// the login screen and the grant can never be claimed.
class PendingEventTokenStore {
  Future<void> setPendingEventToken(String token) async {
    await secureStorage.write(key: 'pending_event_token', value: token);
  }

  /// Reading keeps it: only a claim that worked, or was refused for good, may
  /// [clear] it.
  Future<String?> getPendingEventToken() =>
      secureStorage.read(key: 'pending_event_token');

  /// Never throws: a leftover link is no reason to fail what the user did.
  Future<void> clear() async {
    try {
      await secureStorage.delete(key: 'pending_event_token');
    } catch (_) {
      // Logged by secureStorage.
    }
  }
}

final pendingEventTokenStoreProvider = Provider<PendingEventTokenStore>((ref) {
  return PendingEventTokenStore();
});

/// True while the login or register screen finishes its own navigation after
/// auth (pending event token, live link, join code). The router's "signed in
/// on an auth page" redirect waits meanwhile; otherwise it sends the user to
/// /main/home first, the screen unmounts, and the pending link is dropped.
bool authScreenNavigating = false;

/// Storage boundary for a live session captured before auth.
class PendingLiveSessionStore {
  Future<void> setPendingLiveSession(String id) async {
    await secureStorage.write(key: 'pending_live_session', value: id);
  }

  Future<String?> getAndClearPendingLiveSession() async {
    final id = await secureStorage.read(key: 'pending_live_session');
    if (id != null) {
      await secureStorage.delete(key: 'pending_live_session');
    }
    return id;
  }
}

final pendingLiveSessionStoreProvider = Provider<PendingLiveSessionStore>((
  ref,
) {
  return PendingLiveSessionStore();
});

/// Provider for the CacheService.
/// Exported from data_providers but also available here for auth operations.
final cacheServiceProvider = Provider<CacheService>((ref) {
  return CacheService();
});

/// Provider that watches the Firebase auth state.
///
/// Returns a stream of User? that emits the current user
/// whenever the auth state changes.
final authStateProvider = StreamProvider<User?>((ref) {
  try {
    return ref.watch(firebaseAuthProvider).authStateChanges();
  } catch (e) {
    debugPrint(
      'FirebaseAuth is unavailable for authStateProvider; '
      'falling back to signed-out state.',
    );
    return Stream.value(null);
  }
});

/// Provider that returns the current Firebase user as an AsyncValue.
///
/// This returns the same AsyncValue as authStateProvider,
/// providing a convenient way to access the current user with proper
/// loading/error state handling.
final currentUserProvider = Provider<AsyncValue<User?>>((ref) {
  return ref.watch(authStateProvider);
});

/// Live users/{uid} document for the signed-in user.
///
/// A snapshot stream (not a one-shot get) so avatar/role changes — including
/// server-side ones like Telegram/Google avatar imports — propagate to every
/// screen without an app restart (#91).
final userDocProvider = StreamProvider<Map<String, dynamic>?>((ref) {
  final user = ref.watch(authStateProvider).asData?.value;
  if (user == null) return Stream.value(null);
  try {
    return ref
        .watch(firebaseFirestoreProvider)
        .collection('users')
        .doc(user.uid)
        .snapshots()
        .map((doc) => doc.exists ? doc.data() : null);
  } catch (_) {
    return Stream.value(null);
  }
});

/// Provider for the AppUser state with error handling.
///
/// This provider watches the auth state and converts Firebase User
/// to AppUser, handling errors appropriately.
final appUserProvider = NotifierProvider<AppUserNotifier, AsyncValue<AppUser?>>(
  () {
    return AppUserNotifier();
  },
);

/// Notifier for managing AppUser state.
///
/// IMPORTANT: Properly disposes resources to prevent memory leaks.
class AppUserNotifier extends Notifier<AsyncValue<AppUser?>> {
  /// Tracks which uid analytics user-properties were synced for, so the sync
  /// runs once per sign-in instead of on every users/{uid} emission.
  String? _analyticsSyncedUid;

  /// Profiles being made now, by uid: sign-in and the live document may both
  /// ask for one.
  final _profileSaves = <String, Future<void>>{};
  Timer? _profileRetry;
  int _failedProfileSaves = 0;

  /// The account that is being deleted: its profile must stay gone.
  String? _deletingUid;

  @override
  AsyncValue<AppUser?> build() {
    ref.onDispose(() => _profileRetry?.cancel());
    final authState = ref.watch(authStateProvider);

    return authState.when(
      data: (user) {
        if (user == null) {
          _failedProfileSaves = 0;
          return const AsyncValue.data(null);
        }

        String displayName = user.displayName ?? '';
        if (displayName.isEmpty) {
          // Use email or fallback to 'User'
          final emailPrefix = user.email?.split('@').first ?? 'User';
          displayName = emailPrefix.isNotEmpty ? emailPrefix : 'User';
        }

        // Compose from the LIVE users/{uid} doc: every doc change rebuilds
        // the AppUser, so avatar/role updates reach all screens without an
        // app restart (#91). While the doc is still loading (or missing),
        // fall back to auth-only data.
        final doc = ref.watch(userDocProvider);
        final data = doc.asData?.value;

        if (data == null) {
          // Registration makes no profile itself, and any earlier try may have
          // failed: this is where every account ends up with one.
          if (doc.hasValue && !doc.isLoading) {
            unawaited(_ensureUserDocument(user));
          }
          return AsyncValue.data(
            AppUser(
              uid: user.uid,
              email: user.email,
              displayName: displayName,
              photoURL: user.photoURL,
              createdAt: DateTime.now(),
            ),
          );
        }

        // The doc name is the one the user edited; auth's displayName does not
        // refresh on updateDisplayName, so it would show the old name.
        final docName = (data['displayName'] as String?)?.trim() ?? '';
        if (docName.isNotEmpty) displayName = docName;

        final telegramConsent = data['telegramConsent'] == true;
        final telegramUsername = telegramConsent
            ? data['telegramUsername'] as String?
            : null;
        final telegramPhotoURL = telegramConsent
            ? data['telegramPhotoURL'] as String?
            : null;

        if (displayName == 'User' && telegramUsername != null) {
          displayName = telegramUsername;
        }
        // Avatar precedence: the doc's photoURL is the user's chosen avatar
        // and is authoritative; fall back to Telegram, then auth photo.
        final photoURL =
            (data['photoURL'] as String?) ?? telegramPhotoURL ?? user.photoURL;

        final appUser = AppUser(
          uid: user.uid,
          email: user.email,
          displayName: displayName,
          photoURL: photoURL,
          accessRole: (data['accessRole'] as String?) ?? 'member',
          musicRoles: List<String>.from(
            (data['musicRoles'] as List?) ?? const [],
          ),
          systemTags: List<String>.from(
            (data['systemTags'] as List?) ?? const [],
          ),
          bandIds: List<String>.from((data['bandIds'] as List?) ?? const []),
          createdAt: _createdAt(data['createdAt']),
        );
        _syncAnalytics(appUser);
        return AsyncValue.data(appUser);
      },
      loading: () => const AsyncValue.loading(),
      error: (error, stack) {
        // Convert Firebase auth errors to ApiError
        final apiError = ApiError.fromException(error, stackTrace: stack);
        return AsyncValue.error(apiError, stack);
      },
    );
  }

  /// The app writes an ISO string, other writers a Timestamp.
  static DateTime _createdAt(Object? value) =>
      switch (value) {
        Timestamp() => value.toDate(),
        String() => DateTime.tryParse(value),
        _ => null,
      } ??
      DateTime.now();

  /// Syncs analytics user-properties once per signed-in uid.
  void _syncAnalytics(AppUser user) {
    if (_analyticsSyncedUid == user.uid) return;
    _analyticsSyncedUid = user.uid;

    final analytics = ref.read(analyticsClientProvider);
    Future(() async {
      try {
        await analytics.setUserProperties(
          user: user,
          bandCount: user.bandIds.length,
        );
      } catch (e) {
        debugPrint('Error setting user properties: $e');
      }
    });
  }

  FirebaseFirestore? _readFirestoreIfAvailable() {
    try {
      return ref.read(firebaseFirestoreProvider);
    } catch (_) {
      return null;
    }
  }

  FirebaseAuth _readFirebaseAuthOrThrow() {
    try {
      return ref.read(firebaseAuthProvider);
    } catch (e, stackTrace) {
      final apiError = ApiError.auth(
        message: 'Firebase Auth is not initialized.',
        exception: e,
        stackTrace: stackTrace,
      );
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    }
  }

  void dispose() {
    // No stream subscriptions to cancel
    // Riverpod automatically manages ref.watch subscriptions
  }

  /// Signs out the current user.
  ///
  /// Clears the user's cache before signing out.
  /// Throws [ApiError] if sign out fails.
  Future<void> signOut() async {
    try {
      final auth = _readFirebaseAuthOrThrow();
      // A hosted live session ends while this user may still write it, so that
      // followers do not wait for it to time out.
      await ref.read(liveHostControllerProvider.notifier).end();
      // Get current user UID before signing out
      final user = auth.currentUser;
      if (user != null) {
        // Clear cache for this user
        final cache = ref.read(cacheServiceProvider);
        await cache.clearAllUserCache(user.uid);
      }

      await auth.signOut();
      unawaited(ref.read(analyticsClientProvider).logLogout());
      // An event link that is still waiting was this person's, not the next's.
      unawaited(ref.read(pendingEventTokenStoreProvider).clear());
      state = const AsyncValue.data(null);
    } on FirebaseAuthException catch (e, stackTrace) {
      final apiError = _mapFirebaseAuthException(e);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    } catch (e, stackTrace) {
      final apiError = ApiError.fromException(e, stackTrace: stackTrace);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    }
  }

  /// Signs in with email and password.
  ///
  /// Throws [ApiError] if sign in fails.
  Future<UserCredential> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _readFirebaseAuthOrThrow()
          .signInWithEmailAndPassword(email: email, password: password);
      // Security rules read users/{uid}.accessRole; a missing doc blocks band
      // create/join and other writes. Backfill it for accounts created before
      // this was ensured.
      await _ensureUserDocument(credential.user);
      return credential;
    } on FirebaseAuthException catch (e, stackTrace) {
      final apiError = _mapFirebaseAuthException(e);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    } catch (e, stackTrace) {
      final apiError = ApiError.fromException(e, stackTrace: stackTrace);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    }
  }

  /// OAuth **Web** client ID used as the `serverClientId` for google_sign_in v7.
  ///
  /// Unlike v6, the v7 Android plugin does NOT auto-read the
  /// google-services-generated `default_web_client_id`, so without this the
  /// returned account has a null ID token and Firebase sign-in silently fails
  /// (account picker shows, then bounces back to the login screen). This is the
  /// public Web client from `google-services.json` (`client_type: 3`); override
  /// per environment with `--dart-define=GOOGLE_WEB_CLIENT_ID=...`.
  static const String _googleServerClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue: '703941154390-kq214etvh0r0ka6ahs01gbi5hhd5ii66.apps.googleusercontent.com',
  );

  /// google_sign_in v7 requires a one-time [GoogleSignIn.initialize] before
  /// any authentication call. We pass [serverClientId] so the returned account
  /// carries an ID token whose audience Firebase accepts.
  static bool _googleSignInInitialized = false;

  Future<void> _ensureGoogleSignInInitialized(GoogleSignIn googleSignIn) async {
    if (_googleSignInInitialized) return;
    final clientId = _googleServerClientId.isEmpty
        ? null
        : _googleServerClientId;
    await googleSignIn.initialize(
      // The web plugin asserts serverClientId == null and wants clientId
      // instead; it's the same public web client either way.
      clientId: kIsWeb ? clientId : null,
      serverClientId: kIsWeb ? null : clientId,
    );
    _googleSignInInitialized = true;
  }

  /// Public wrapper so the web login screen can initialize GIS before
  /// rendering the Google button.
  Future<void> ensureGoogleSignInInitialized() =>
      _ensureGoogleSignInInitialized(GoogleSignIn.instance);

  /// Signs in with Google on **mobile** via the `google_sign_in` plugin, then
  /// ensures a Firestore user document exists (security rules read
  /// `users/{uid}.accessRole`, so a missing doc would block all writes).
  ///
  /// Not for web: there GIS only issues tokens through its own rendered button
  /// (Firebase's popup/redirect flows are broken by Safari popup-blocking /
  /// ITP), so the login screen renders `web_only.renderButton()` and calls
  /// [completeWebGoogleSignIn] with the resulting ID token.
  ///
  /// Throws [ApiError] if sign in fails or is cancelled.
  Future<UserCredential> signInWithGoogle() async {
    if (kIsWeb) {
      throw UnsupportedError(
        'On web, Google sign-in is driven by the GIS button; '
        'use completeWebGoogleSignIn.',
      );
    }
    return _guardAuthErrors(() async {
      final auth = _readFirebaseAuthOrThrow();
      // google_sign_in v7: singleton + initialize() + authenticate().
      final googleSignIn = GoogleSignIn.instance;
      await _ensureGoogleSignInInitialized(googleSignIn);

      final GoogleSignInAccount googleUser;
      try {
        googleUser = await googleSignIn.authenticate();
      } on GoogleSignInException catch (e) {
        if (e.code == GoogleSignInExceptionCode.canceled) {
          // User aborted the Google sign-in sheet.
          throw ApiError.auth(message: 'Google sign-in was cancelled.');
        }
        rethrow;
      }

      // v7 only exposes an ID token here; that is sufficient for Firebase.
      final idToken = googleUser.authentication.idToken;
      if (idToken == null) {
        throw ApiError.auth(
          message: 'Google sign-in failed: missing ID token.',
        );
      }
      return _signInWithGoogleIdToken(auth, idToken);
    });
  }

  /// Completes a **web** Google sign-in started by the GIS rendered button:
  /// exchanges the GIS [idToken] for a Firebase session and ensures the
  /// Firestore user doc exists. Throws [ApiError] on failure.
  Future<UserCredential> completeWebGoogleSignIn(String idToken) =>
      _guardAuthErrors(
        () => _signInWithGoogleIdToken(_readFirebaseAuthOrThrow(), idToken),
      );

  Future<UserCredential> _signInWithGoogleIdToken(
    FirebaseAuth auth,
    String idToken,
  ) async {
    final credential = await auth.signInWithCredential(
      GoogleAuthProvider.credential(idToken: idToken),
    );
    await _ensureUserDocument(credential.user);
    return credential;
  }

  /// Maps failures of a Google sign-in in [body] to [ApiError] and
  /// records them in [state].
  Future<T> _guardAuthErrors<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on FirebaseAuthException catch (e, stackTrace) {
      // Google has no password to get wrong: the code means its answer was
      // rejected.
      final apiError = e.code == 'invalid-credential'
          ? ApiError.auth(
              message: 'Google sign-in did not work. Please try again.',
              exception: e,
            )
          : _mapFirebaseAuthException(e);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    } on ApiError {
      rethrow;
    } catch (e, stackTrace) {
      final apiError = ApiError.fromException(e, stackTrace: stackTrace);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    }
  }

  /// Makes the default profile (accessRole `member`) when [user] has none.
  /// Never throws: after a failure the user is told and it is tried again until
  /// it works.
  Future<void> _ensureUserDocument(User? user) async {
    if (user == null) return;
    await (_profileSaves[user.uid] ??= _saveMissingProfile(user)
        .whenComplete(() {
          _profileSaves.remove(user.uid);
        }));
  }

  Future<void> _saveMissingProfile(User user) async {
    final firestore = _readFirestoreIfAvailable();
    if (firestore == null || user.uid == _deletingUid) return;
    _profileRetry?.cancel();
    try {
      final docRef = firestore.collection('users').doc(user.uid);
      // A transaction asks the server, so a profile that is only missing on
      // this phone is never replaced.
      await firestore
          .runTransaction((transaction) async {
            if ((await transaction.get(docRef)).exists) return;
            // Fails when the account was deleted on another device.
            await user.reload();
            final fallbackName = user.email?.split('@').first;
            transaction.set(
              docRef,
              AppUser(
                uid: user.uid,
                email: user.email,
                displayName: (user.displayName?.isNotEmpty ?? false)
                    ? user.displayName
                    : (fallbackName?.isNotEmpty ?? false)
                    ? fallbackName
                    : 'User',
                photoURL: user.photoURL,
                createdAt: DateTime.now(),
              ).toJson(),
            );
          })
          .timeout(const Duration(seconds: 10));
      if (_failedProfileSaves > 0) {
        _failedProfileSaves = 0;
        showGlobalSnackBar('Your profile is ready.');
      }
    } catch (e) {
      debugPrint('Error ensuring user document: $e');
      if (e is FirebaseAuthException &&
          const {
            'user-not-found',
            'user-disabled',
            'user-token-expired',
          }.contains(e.code)) {
        return;
      }
      if (!ref.mounted ||
          ref.read(firebaseAuthProvider).currentUser?.uid != user.uid) {
        return;
      }
      if (_failedProfileSaves++ == 0) {
        showGlobalSnackBar(
          'Your profile is not ready yet. The app keeps trying.',
          error: true,
        );
      }
      _profileRetry = Timer(
        Duration(
          seconds: _failedProfileSaves > 5 ? 60 : 2 * _failedProfileSaves,
        ),
        () => _ensureUserDocument(user),
      );
    }
  }

  /// Runs [delete], which deletes this account on the server, without putting
  /// back the profile that disappears meanwhile.
  Future<void> whileDeletingAccount(Future<void> Function() delete) async {
    final user = _readFirebaseAuthOrThrow().currentUser;
    _deletingUid = user?.uid;
    _profileRetry?.cancel();
    try {
      await delete();
    } catch (_) {
      _deletingUid = null;
      unawaited(_ensureUserDocument(user));
      rethrow;
    }
  }

  /// Creates a new user with email and password.
  ///
  /// Throws [ApiError] if registration fails.
  Future<UserCredential> createUserWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    try {
      final credential = await _readFirebaseAuthOrThrow()
          .createUserWithEmailAndPassword(email: email, password: password);
      // Create the users/{uid} doc up front so security rules (which read
      // accessRole) allow band create/join and other writes.
      await _ensureUserDocument(credential.user);
      return credential;
    } on FirebaseAuthException catch (e, stackTrace) {
      final apiError = _mapFirebaseAuthException(e);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    } catch (e, stackTrace) {
      final apiError = ApiError.fromException(e, stackTrace: stackTrace);
      state = AsyncValue.error(apiError, stackTrace);
      throw apiError;
    }
  }

  /// Sends a password reset email.
  ///
  /// To avoid account enumeration, a `user-not-found` result is treated as
  /// success (no error): the caller always shows the same neutral message.
  /// Genuine failures (network, rate-limit, invalid email) still throw
  /// [ApiError] so the user can act on them.
  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _readFirebaseAuthOrThrow().sendPasswordResetEmail(email: email);
    } on FirebaseAuthException catch (e) {
      if (e.code == 'user-not-found') return;
      throw _mapFirebaseAuthException(e);
    } catch (e, stackTrace) {
      final apiError = ApiError.fromException(e, stackTrace: stackTrace);
      throw apiError;
    }
  }

  /// Applies a targeted merge write to users/{uid}.
  ///
  /// The live [userDocProvider] snapshot then rebuilds AppUser on every
  /// screen (with Firestore latency compensation the UI updates immediately).
  /// Merge writes replace the old full-doc `saveUser` set(), which clobbered
  /// doc fields not present on a possibly-stale in-memory AppUser (#91).
  Future<void> _updateUserDoc(Map<String, Object?> fields) async {
    if (state.value == null) {
      throw ApiError.auth(message: 'No user logged in');
    }
    final user = _readFirebaseAuthOrThrow().currentUser;
    final firestore = _readFirestoreIfAvailable();
    if (user == null || firestore == null) {
      throw ApiError.auth(message: 'No user logged in');
    }

    try {
      await withFirestoreTimeout(
        'updateUserDoc',
        () => firestore
            .collection('users')
            .doc(user.uid)
            .set(fields, SetOptions(merge: true)),
      );
    } catch (e, stackTrace) {
      // Not in [state]: the user is still signed in, and may try again.
      throw ApiError.fromException(e, stackTrace: stackTrace);
    }
  }

  /// Updates the user's music roles.
  ///
  /// Throws [ApiError] if update fails.
  Future<void> updateMusicRoles(List<String> roles) async {
    await _updateUserDoc({'musicRoles': MusicRoleIcon.normalizeKeys(roles)});
  }

  /// Updates the user's profile photo URL.
  ///
  /// Throws [ApiError] if update fails.
  Future<void> updateProfilePhoto(String photoUrl) async {
    await _updateUserDoc({'photoURL': photoUrl});
  }

  /// Removes the user's profile photo.
  ///
  /// Throws [ApiError] if update fails.
  Future<void> removeProfilePhoto() async {
    await _updateUserDoc({'photoURL': null});
  }

  /// Updates the user's display name.
  ///
  /// The profile name is the one the app shows. The name in Firebase Auth is
  /// only its fallback, so nobody waits for that.
  ///
  /// Throws [ApiError] if update fails.
  Future<void> updateDisplayName(String newName) async {
    await _updateUserDoc({'displayName': newName});
    unawaited(_updateAuthName(newName));
  }

  Future<void> _updateAuthName(String newName) async {
    try {
      await _readFirebaseAuthOrThrow().currentUser?.updateDisplayName(newName);
    } catch (e) {
      debugPrint('Name in Firebase Auth not updated: $e');
    }
  }

  /// Maps Firebase Auth exceptions to ApiError with user-friendly messages.
  ApiError _mapFirebaseAuthException(FirebaseAuthException e) {
    final message = '${e.code} ${e.message ?? ''} $e'.toLowerCase();
    if (e.code == 'invalid-credential' ||
        e.code == 'invalid-login-credentials' ||
        message.contains('invalid credential') ||
        message.contains('invalid login') ||
        message.contains('invalid_login_credentials')) {
      // Firebase does not say which of the two it was.
      return ApiError.auth(
        message: 'Wrong email or password. Please try again.',
        exception: e,
      );
    }

    switch (e.code) {
      case 'user-not-found':
        return ApiError.auth(
          message: 'No account found with this email address.',
          exception: e,
        );
      case 'wrong-password':
        return ApiError.auth(
          message: 'Incorrect password. Please try again.',
          exception: e,
        );
      case 'email-already-in-use':
        return ApiError.validation(
          message: 'An account with this email already exists.',
          exception: e,
        );
      case 'weak-password':
        return ApiError.validation(
          message: 'Password is too weak. Please use at least 6 characters.',
          exception: e,
        );
      case 'invalid-email':
        return ApiError.validation(
          message: 'Invalid email address.',
          exception: e,
        );
      case 'user-disabled':
        return ApiError.auth(
          message: 'This account has been disabled.',
          exception: e,
        );
      case 'requires-recent-login':
        return ApiError.auth(
          message: 'Please sign in again to perform this action.',
          exception: e,
        );
      case 'network-request-failed':
        return ApiError.network(exception: e);
      case 'too-many-requests':
        return ApiError.auth(
          message: 'Too many failed attempts. Please try again later.',
          exception: e,
        );
      case 'operation-not-allowed':
        return ApiError.auth(
          message: 'This sign-in method is not enabled.',
          exception: e,
        );
      default:
        return ApiError.fromException(e);
    }
  }
}
