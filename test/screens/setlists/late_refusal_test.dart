// A setlist is saved without a connection and the form closes. When the
// server refuses it later, the user is told and the text is still there.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flowgroove/screens/setlists/create_setlist_screen.dart';
import 'package:flowgroove/services/connectivity_service.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flowgroove/widgets/standard_screen_scaffold.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/two_phones.dart';

void main() {
  late FakeServer server;
  late FakePhone phone;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    deviceNetwork('wifi');
    server = FakeServer();
    phone = FakePhone(server);
  });

  /// The app opened on a list page, as after a start.
  Future<void> openApp(WidgetTester tester) async {
    final auth = signedIn();
    final repository = FirestoreSetlistRepository(firestore: phone, auth: auth);
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          offlineProvider.overrideWithValue(false),
          currentUserProvider.overrideWithValue(
            AsyncValue<User?>.data(auth.currentUser),
          ),
          firestoreProvider.overrideWithValue(ServiceOver(repository)),
          setlistRepositoryProvider.overrideWithValue(repository),
          songsProvider.overrideWith((ref) => Stream.value(const <Song>[])),
          setlistsProvider.overrideWith(
            (ref) => Stream.value(const <Setlist>[]),
          ),
        ],
        child: MaterialApp(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          home: Builder(
            builder: (context) => StandardScreenScaffold(
              title: 'Setlists',
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CreateSetlistScreen(),
                  ),
                ),
                child: const Text('New'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> saveNew(WidgetTester tester) async {
    await tester.tap(find.text('New'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Gig Night');
    await tester.tap(find.widgetWithText(PrimaryActionBar, 'Create Setlist'));
    await tester.pump();
  }

  // The UI stops waiting after 10 seconds, the repository after 30.
  for (final wait in [15, 60]) {
    testWidgets('a refusal after $wait seconds is told and the text is kept', (
      tester,
    ) async {
      await openApp(tester);
      phone.online = false;
      await saveNew(tester);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(find.byType(CreateSetlistScreen), findsNothing);

      await tester.pump(Duration(seconds: wait - 11));
      phone
        ..writesRefused = true
        ..reconnect();
      await tester.pumpAndSettle();

      expect(find.textContaining('not saved'), findsWidgets);

      // The app is closed and opened again.
      await tester.pumpWidget(const SizedBox.shrink());
      SharedPreferences.resetStatic();
      await openApp(tester);
      expect(find.textContaining('Not saved'), findsOneWidget);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(copied, contains('Gig Night'));
    });
  }

  testWidgets('a hanging save says saved on this phone, then synced', (
    tester,
  ) async {
    await openApp(tester);
    phone.online = false;
    await saveNew(tester);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.textContaining('saved on this phone'), findsOneWidget);
    // Also on the page itself, for as long as it lasts.
    await tester.pump(const Duration(seconds: 40));
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved on this phone'), findsOneWidget);

    phone.reconnect();
    await tester.pumpAndSettle();
    expect(find.textContaining('is synced'), findsOneWidget);
    expect(find.textContaining('Saved on this phone'), findsNothing);
  });

  testWidgets('a save that is answered says synced', (tester) async {
    await openApp(tester);
    await saveNew(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('is synced'), findsWidgets);
    await tester.pumpAndSettle();
  });

  testWidgets('a refused save keeps the form, and saving again clears it', (
    tester,
  ) async {
    await openApp(tester);
    phone.writesRefused = true;
    await saveNew(tester);
    await tester.pumpAndSettle();
    expect(find.byType(CreateSetlistScreen), findsOneWidget);
    expect(find.textContaining('is not saved'), findsOneWidget);

    phone.writesRefused = false;
    await tester.tap(find.widgetWithText(PrimaryActionBar, 'Create Setlist'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved'), findsNothing);
    expect(server.docs.values.single['name'], 'Gig Night');
  });
}
