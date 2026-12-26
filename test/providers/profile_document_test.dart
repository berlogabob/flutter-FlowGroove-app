import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../helpers/fake_firestore.dart';
import '../helpers/mocks.mocks.dart';
import '../helpers/routed_test_harness.dart';
import '../helpers/test_helpers.dart';

class _FlakyFirestore extends FakeFirestore {
  int failures = 0;
  int tries = 0;

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) {
    tries += 1;
    if (failures-- > 0) {
      throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
    }
    return super.runTransaction(transactionHandler);
  }
}

class _Analytics extends FakeAnalyticsClient {
  AppUser? user;
  int? bandCount;

  @override
  Future<void> setUserProperties({
    required AppUser user,
    required int bandCount,
  }) async {
    this.user = user;
    this.bandCount = bandCount;
  }
}

void main() {
  late _FlakyFirestore firestore;
  late MockFirebaseAuth auth;
  late User user;
  late _Analytics analytics;
  late StreamController<Map<String, dynamic>?> profile;

  setUp(() {
    firestore = _FlakyFirestore();
    analytics = _Analytics();
    profile = StreamController.broadcast();
    user = createMockUserCredential(uid: 'u1', email: 'kim@example.com').user!;
    when(user.photoURL).thenReturn(null);
    when(user.reload()).thenAnswer((_) async {});
    auth = MockFirebaseAuth();
    when(auth.currentUser).thenReturn(user);
    when(auth.authStateChanges()).thenAnswer((_) => Stream.value(user));
  });
  tearDown(() => profile.close());

  /// The running app of somebody who is signed in.
  Future<AppUserNotifier> start(WidgetTester tester) async {
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        firebaseFirestoreProvider.overrideWithValue(firestore),
        analyticsClientProvider.overrideWithValue(analytics),
        userDocProvider.overrideWith((ref) => profile.stream),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          home: Consumer(
            builder: (_, ref, _) => Scaffold(
              body: Text('${ref.watch(appUserProvider).value?.uid}'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    return container.read(appUserProvider.notifier);
  }

  testWidgets('a missing profile is made, tried again, and the user is told', (
    tester,
  ) async {
    firestore.failures = 1;
    await start(tester);
    profile.add(null);
    await tester.pump();
    await tester.pump();

    expect(firestore.docs, isEmpty);
    expect(
      find.text('Your profile is not ready yet. The app keeps trying.'),
      findsOneWidget,
    );

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(firestore.docs['users/u1'], containsPair('accessRole', 'member'));
    expect(firestore.docs['users/u1'], containsPair('displayName', 'kim'));
    expect(find.text('Your profile is ready.'), findsOneWidget);
  });

  testWidgets('a profile the server has is never replaced', (tester) async {
    firestore.docs['users/u1'] = {'displayName': 'Kim', 'accessRole': 'admin'};
    await start(tester);
    // What an offline start without a copy on the phone looks like.
    profile.add(null);
    await tester.pumpAndSettle();
    expect(firestore.docs['users/u1'], {
      'displayName': 'Kim',
      'accessRole': 'admin',
    });
  });

  testWidgets('a deleted account does not get its profile back', (
    tester,
  ) async {
    final notifier = await start(tester);
    final server = Completer<void>();
    final deleting = notifier.whileDeletingAccount(() => server.future);
    profile.add(null);
    await tester.pumpAndSettle();
    server.complete();
    await deleting;
    await tester.pump(const Duration(minutes: 2));
    expect(firestore.docs, isEmpty);
  });

  testWidgets('an account deleted on another device stays deleted', (
    tester,
  ) async {
    when(user.reload())
        .thenThrow(FirebaseAuthException(code: 'user-not-found'));
    await start(tester);
    profile.add(null);
    await tester.pump(const Duration(minutes: 2));
    expect(firestore.docs, isEmpty);
    expect(firestore.tries, 1);
  });

  testWidgets('a failed deletion puts a lost profile back', (tester) async {
    final notifier = await start(tester);
    await expectLater(
      notifier.whileDeletingAccount(() async => throw StateError('down')),
      throwsStateError,
    );
    await tester.pumpAndSettle();
    expect(firestore.docs, contains('users/u1'));
  });

  testWidgets('sign-in does not wait for ever for the profile', (tester) async {
    final notifier = await start(tester);
    firestore.failures = 1000;
    final credential = MockUserCredential();
    when(credential.user).thenReturn(user);
    when(auth.signInWithEmailAndPassword(email: 'e', password: 'p'))
        .thenAnswer((_) async => credential);
    expect(
      await notifier.signInWithEmailAndPassword(email: 'e', password: 'p'),
      credential,
    );
  });

  for (final createdAt in [
    '2024-01-02T00:00:00.000',
    Timestamp.fromDate(DateTime(2024, 1, 2)),
  ]) {
    testWidgets('account age and bands come from the profile ($createdAt)', (
      tester,
    ) async {
      await start(tester);
      profile.add({
        'createdAt': createdAt,
        'bandIds': ['b1', 'b2'],
      });
      await tester.pumpAndSettle();
      expect(analytics.user!.createdAt, DateTime(2024, 1, 2));
      expect(analytics.user!.bandIds, ['b1', 'b2']);
      expect(analytics.bandCount, 2);
    });
  }

  testWidgets('a profile change offline stops waiting', (tester) async {
    final notifier = await start(tester);
    profile.add({'displayName': 'Kim'});
    await tester.pump();
    firestore.offline = true;
    Object? error;
    unawaited(
      notifier.updateMusicRoles(['drummer']).catchError((Object e) {
        error = e;
      }),
    );
    await tester.pump(const Duration(seconds: 31));
    expect(error, isA<ApiError>().having((e) => e.isNetwork, 'network', true));
    // Only the wait ended: the signed-in user is still there.
    expect(notifier.state.value?.displayName, 'Kim');
  });

  testWidgets('a Google sign-in that fails does not speak of a password', (
    tester,
  ) async {
    final notifier = await start(tester);
    when(auth.signInWithCredential(any))
        .thenThrow(FirebaseAuthException(code: 'invalid-credential'));
    await expectLater(
      notifier.completeWebGoogleSignIn('token'),
      throwsA(
        isA<ApiError>().having(
          (e) => e.message,
          'message',
          'Google sign-in did not work. Please try again.',
        ),
      ),
    );
  });

  testWidgets('a waiting event link is gone after signing out', (tester) async {
    final tokens = FakePendingEventTokenStore('share-token');
    final cache = MockCacheService();
    when(cache.clearAllUserCache(any)).thenAnswer((_) async {});
    final container = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(auth),
        cacheServiceProvider.overrideWithValue(cache),
        analyticsClientProvider.overrideWithValue(analytics),
        pendingEventTokenStoreProvider.overrideWithValue(tokens),
        appUserProvider.overrideWith(() => TestAppUserNotifier(null)),
      ],
    );
    addTearDown(container.dispose);
    when(auth.signOut()).thenAnswer((_) async {});
    await container.read(appUserProvider.notifier).signOut();
    expect(tokens.pendingToken, isNull);
  });
}
