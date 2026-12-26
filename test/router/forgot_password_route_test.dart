import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/router/app_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flowgroove/screens/auth/forgot_password_screen.dart';

class _SignedOut implements AuthRouterClient {
  @override
  User? get currentUser => null;

  @override
  Stream<User?> authStateChanges() => Stream.value(null);
}

void main() {
  testWidgets('the password reset page opens signed out', (tester) async {
    final router = createAppRouter(
      authClient: _SignedOut(),
      initialLocation: '/forgot-password',
      navigatorKey: GlobalKey<NavigatorState>(),
      observers: const [],
      routes: [
        GoRoute(path: '/login', builder: (_, _) => const Text('login page')),
        GoRoute(
          path: '/forgot-password',
          builder: (_, _) => const ForgotPasswordScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ForgotPasswordScreen), findsOneWidget);
  });
}
