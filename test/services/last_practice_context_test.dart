import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/services/last_practice_context.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/mocks.mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('last practice survives a store round trip', () async {
    SharedPreferences.setMockInitialValues({});
    final context = LastPracticeContext(
      songId: 's1',
      bandId: 'b1',
      title: 'Blue',
      bpm: 120,
      updatedAt: DateTime.utc(2026),
    );
    await LastPracticeContextStore().save(context);
    final saved = await LastPracticeContextStore().load();
    expect(saved?.songId, 's1');
    expect(saved?.bandId, 'b1');
    expect(saved?.title, 'Blue');
    expect(saved?.bpm, 120);
    expect(saved?.updatedAt, DateTime.utc(2026));
  });
  for (final raw in [
    'broken',
    '{}',
    '{"songId":"s1"}',
    '{"songId":"","title":"Blue"}',
  ]) {
    test('invalid context is absent: $raw', () async {
      SharedPreferences.setMockInitialValues({'practice.last_context': raw});
      expect(await LastPracticeContextStore().load(), isNull);
    });
  }

  test('the resume card follows the signed-in account', () async {
    SharedPreferences.setMockInitialValues({});
    MockUser user(String uid) {
      final user = MockUser();
      when(user.uid).thenReturn(uid);
      return user;
    }

    final account = StreamController<User?>();
    final container = ProviderContainer(
      overrides: [authStateProvider.overrideWith((ref) => account.stream)],
    );
    addTearDown(() async {
      container.dispose();
      await account.close();
    });
    container.listen(lastPracticeContextProvider, (_, _) {});
    account.add(user('first'));
    await pumpEventQueue();
    await container
        .read(lastPracticeContextStoreProvider)
        .save(
          LastPracticeContext(
            songId: 's1',
            title: 'Blue',
            updatedAt: DateTime.utc(2026),
          ),
        );
    container.invalidate(lastPracticeContextProvider);
    await pumpEventQueue();
    expect(container.read(lastPracticeContextProvider).value?.title, 'Blue');

    account.add(user('second'));
    await pumpEventQueue();
    expect(container.read(lastPracticeContextProvider).value, isNull);

    account.add(user('first'));
    await pumpEventQueue();
    expect(container.read(lastPracticeContextProvider).value?.title, 'Blue');
  });

  test('a record that names no account is not shown to one', () async {
    SharedPreferences.setMockInitialValues({
      LastPracticeContextStore.key:
          '{"songId":"s1","title":"Blue","updatedAt":"2026-01-01T00:00:00Z"}',
    });
    expect(await LastPracticeContextStore(uid: 'any').load(), isNull);
  });
}
