import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A list is "loading" while the account loads and "failed" when it could not
/// be loaded; neither may look like an account without any songs or bands.
void main() {
  final lists = {
    'songs': songsProvider,
    'bands': bandsProvider,
    'setlists': setlistsProvider,
    'guest events': guestEventsProvider,
  };

  ProviderContainer containerWith(Stream<User?> Function() account) {
    final container = ProviderContainer(
      overrides: [authStateProvider.overrideWith((ref) => account())],
    );
    addTearDown(container.dispose);
    return container;
  }

  for (final MapEntry(key: name, value: provider) in lists.entries) {
    test('$name: loading while the account loads', () async {
      final container = containerWith(
        () => Stream.fromFuture(Completer<User?>().future),
      );
      container.listen(provider, (_, _) {});
      await pumpEventQueue();

      final state = container.read(provider);
      expect(state.hasValue, isFalse);
      expect(state.isLoading, isTrue);
      expect(state.hasError, isFalse);
    });

    test('$name: failed when the account could not be loaded', () async {
      final container = containerWith(() => Stream.error(Exception('offline')));
      container.listen(provider, (_, _) {});
      await pumpEventQueue();

      final state = container.read(provider);
      expect(state.hasValue, isFalse);
      expect(state.hasError, isTrue);
    });

    test('$name: empty when signed out', () async {
      final container = containerWith(() => Stream.value(null));
      container.listen(provider, (_, _) {});
      await pumpEventQueue();

      expect(container.read(provider).value, isEmpty);
    });
  }

  test('songs of an event fail when the bands could not be loaded', () async {
    final container = ProviderContainer(
      overrides: [
        bandsProvider.overrideWith(
          (ref) => Stream<List<Band>>.error(Exception('offline')),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(setlistSongsProvider(('b1', 's1')), (_, _) {});
    await pumpEventQueue();

    expect(container.read(setlistSongsProvider(('b1', 's1'))).hasError, isTrue);
  });
}
