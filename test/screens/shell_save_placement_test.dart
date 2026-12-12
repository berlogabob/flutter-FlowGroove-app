// UX audit P1-8 and P3-12: a form's Save rides in the shell's bar. Portrait:
// the middle slot of [Back] [Save] [Menu], one bar instead of two stacked.
// Landscape: the bar is a side rail, so Save and the title sit in a top bar
// beside it. Outside the shell the form keeps its own pinned bar.
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/screens/main_shell.dart';
import 'package:flowgroove/widgets/bottom_nav_or_action_bar.dart';
import 'package:flowgroove/widgets/menu_items_scope.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flowgroove/widgets/standard_screen_scaffold.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/mocks.dart';
import '../helpers/routed_test_harness.dart'
    show TestAppUserNotifier, TestRouteMarker;

class _Form extends StatelessWidget {
  const _Form({required this.onSave});

  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return StandardScreenScaffold(
      title: 'New Rehearsal',
      body: const Center(child: Text('form body')),
      primaryAction: PrimaryActionBar(label: 'Save', onPressed: onSave),
    );
  }
}

void main() {
  Future<void> pumpShell(
    WidgetTester tester, {
    required Size size,
    required VoidCallback onSave,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    MenuScopeRegistry.reset();

    final router = GoRouter(
      initialLocation: '/main/bands/form',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) =>
              MainShell(navigationShell: navigationShell),
          branches: [
            for (final root in const [
              '/main/home',
              '/main/songs',
              '/main/bands',
              '/main/setlists',
              '/main/profile',
            ])
              StatefulShellBranch(
                routes: [
                  GoRoute(
                    path: root,
                    builder: (context, state) =>
                        TestRouteMarker(root.split('/').last),
                    routes: [
                      if (root == '/main/bands')
                        GoRoute(
                          path: 'form',
                          builder: (context, state) => _Form(onSave: onSave),
                        ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentUserProvider.overrideWithValue(
            const AsyncValue<User?>.data(null),
          ),
          appUserProvider.overrideWith(
            () => TestAppUserNotifier(MockDataHelper.createMockAppUser()),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('portrait: Save sits in the shell bar, no second bar', (
    tester,
  ) async {
    var saved = 0;
    await pumpShell(tester, size: const Size(400, 800), onSave: () => saved++);

    expect(find.byType(PrimaryActionBar), findsNothing);
    final save = find.descendant(
      of: find.byType(AppBottomBar),
      matching: find.text('Save'),
    );
    expect(save, findsOneWidget);
    expect(find.byType(RailTitleBar), findsNothing);

    await tester.tap(save);
    expect(saved, 1);
  });

  testWidgets('landscape: title and Save in the top bar beside the rail', (
    tester,
  ) async {
    var saved = 0;
    await pumpShell(tester, size: const Size(900, 420), onSave: () => saved++);

    expect(find.byType(AppBottomBar), findsNothing);
    expect(find.byType(PrimaryActionBar), findsNothing);
    final bar = find.byType(RailTitleBar);
    expect(bar, findsOneWidget);
    expect(
      find.descendant(of: bar, matching: find.text('New Rehearsal')),
      findsOneWidget,
    );
    final save = find.descendant(of: bar, matching: find.text('Save'));
    expect(save, findsOneWidget);
    // Top of the content, right of the rail.
    expect(tester.getTopLeft(bar).dy, lessThan(48));

    await tester.tap(save);
    expect(saved, 1);
  });

  testWidgets('outside the shell the form keeps its pinned Save bar', (
    tester,
  ) async {
    var saved = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: _Form(onSave: () => saved++)),
      ),
    );

    expect(find.byType(PrimaryActionBar), findsOneWidget);
    await tester.tap(find.text('Save'));
    expect(saved, 1);
  });
}
