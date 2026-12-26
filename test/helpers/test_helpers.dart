import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flowgroove/utils/snackbar.dart' show rootScaffoldMessengerKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import 'mocks.mocks.dart';

// Initialize Firebase for tests (only once)
bool _firebaseInitialized = false;

Future<void> initializeFirebaseForTests() async {
  if (!_firebaseInitialized) {
    try {
      await Firebase.initializeApp();
      _firebaseInitialized = true;
    } catch (e) {
      // Firebase may already be initialized
      _firebaseInitialized = true;
    }
  }
}

/// Pump widget with full app setup including navigation
Future<void> pumpAppWidget(
  WidgetTester tester,
  Widget widget, {
  List<dynamic> overrides = const [],
  List<NavigatorObserver>? navigatorObservers,
}) async {
  final providerContainer = ProviderContainer(overrides: overrides.cast());
  addTearDown(providerContainer.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: providerContainer,
      child: MaterialApp(
        // Mirrors main.dart so showGlobalSnackBar (post-dispose save errors)
        // renders in tests instead of silently no-oping.
        scaffoldMessengerKey: rootScaffoldMessengerKey,
        home: Material(child: widget),
        navigatorObservers: navigatorObservers ?? [],
      ),
    ),
  );

  await tester.pump();
  await tester.pump(); // Second pump for addPostFrameCallback initialization
}

/// Find widget by text content
Finder findText(String text) {
  return find.text(text);
}

/// Find icon by icon data
Finder findIcon(IconData icon) {
  return find.byIcon(icon);
}

/// Enter text into a text field
Future<void> enterText(WidgetTester tester, Finder finder, String text) async {
  await tester.enterText(finder, text);
  await tester.pump();
}

/// Verify widget is not found
void verifyNotFound(Finder finder) {
  expect(finder, findsNothing);
}

/// Create mock user credential
UserCredential createMockUserCredential({
  String uid = 'test-user-id',
  String? email = 'test@example.com',
  String? displayName,
}) {
  final mockCredential = MockUserCredential();
  final mockUser = MockUser();

  when(mockCredential.user).thenReturn(mockUser);
  when(mockUser.uid).thenReturn(uid);
  when(mockUser.email).thenReturn(email);
  when(mockUser.displayName).thenReturn(displayName);
  when(mockUser.isAnonymous).thenReturn(false);

  return mockCredential;
}
