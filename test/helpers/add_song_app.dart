import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/song_autocomplete_provider.dart';
import 'package:flowgroove/screens/songs/add_song_screen.dart';
import 'package:flowgroove/utils/snackbar.dart' show rootScaffoldMessengerKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import 'fake_song_repository.dart';
import 'mocks.dart';
import 'mocks.mocks.dart';

class _NoSearch extends AutocompleteSearchNotifier {
  @override
  AutocompleteSearchState build() => const AutocompleteSearchState.initial();
  @override
  void init({String? userId, String? bandId}) {}
  @override
  void updateQuery(String query, {int debounceMs = 300}) {}
}

class _SignedIn extends AppUserNotifier {
  @override
  AsyncValue<AppUser?> build() =>
      AsyncValue.data(MockDataHelper.createMockAppUser());
}

/// Starts the app anew on a home page, signed in as [uid], and opens the Add
/// Song form. What an earlier start held in memory is gone.
Future<ProviderContainer> openAddSong(
  WidgetTester tester,
  FakeSongRepository repo, {
  String uid = 'u1',
}) async {
  final user = MockUser();
  when(user.uid).thenReturn(uid);
  final container = ProviderContainer(
    overrides: [
      currentUserProvider.overrideWithValue(AsyncValue.data(user)),
      appUserProvider.overrideWith(_SignedIn.new),
      songRepositoryProvider.overrideWithValue(repo),
      songsProvider.overrideWith((ref) => Stream.value(const [])),
      autocompleteSearchProvider.overrideWith(_NoSearch.new),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      key: UniqueKey(),
      container: container,
      child: MaterialApp(
        scaffoldMessengerKey: rootScaffoldMessengerKey,
        home: const Scaffold(body: Text('home page')),
      ),
    ),
  );
  await openForm(tester);
  return container;
}

/// Opens the Add Song form over the page that is shown now.
Future<void> openForm(WidgetTester tester) async {
  tester
      .state<NavigatorState>(find.byType(Navigator).first)
      .push(MaterialPageRoute<void>(builder: (_) => const AddSongScreen()))
      .ignore();
  await tester.pumpAndSettle();
}
