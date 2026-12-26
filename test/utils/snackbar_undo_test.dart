import 'package:flowgroove/services/analytics_service.dart';
import 'package:flowgroove/utils/snackbar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('showAppSnackBar - analytics', () {
    setUp(() {
      AnalyticsService.enabled = true;
      AnalyticsService.debugLogAttempts = 0;
    });

    testWidgets(
      'logs undo_shown when actionLabel and analyticsAction are both provided',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showAppSnackBar(
                      context,
                      'Section deleted',
                      actionLabel: 'Undo',
                      analyticsAction: 'section_delete',
                      onAction: () {},
                    );
                  },
                  child: const Text('Show SnackBar'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byType(ElevatedButton));
        await tester.pumpAndSettle();

        // undo_shown fired immediately when the snackbar is shown.
        expect(AnalyticsService.debugLogAttempts, 1);

        // Tapping the action fires undo_used on top of undo_shown.
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();
        expect(AnalyticsService.debugLogAttempts, 2);
      },
    );

    testWidgets('does not log when analyticsAction is omitted', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showAppSnackBar(
                    context,
                    'Section deleted',
                    actionLabel: 'Undo',
                    onAction: () {},
                  );
                },
                child: const Text('Show SnackBar'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(ElevatedButton));
      await tester.pumpAndSettle();

      expect(AnalyticsService.debugLogAttempts, 0);
    });
  });

  group('showAppSnackBar - Action Rendering', () {
    testWidgets(
      'renders snackbar with action when both actionLabel and onAction provided',
      (tester) async {
        bool actionCalled = false;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () {
                    showAppSnackBar(
                      context,
                      'Test message',
                      actionLabel: 'Undo',
                      onAction: () {
                        actionCalled = true;
                      },
                    );
                  },
                  child: const Text('Show SnackBar'),
                ),
              ),
            ),
          ),
        );

        // Trigger the snackbar
        await tester.tap(find.byType(ElevatedButton));
        await tester.pumpAndSettle();

        // Verify message is displayed
        expect(find.text('Test message'), findsOneWidget);

        // Verify action button is displayed
        expect(find.text('Undo'), findsOneWidget);

        // Tap the action button
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();

        // Verify callback was called
        expect(actionCalled, true);
      },
    );

    testWidgets('renders snackbar without action when only message provided', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showAppSnackBar(context, 'Test message');
                },
                child: const Text('Show SnackBar'),
              ),
            ),
          ),
        ),
      );

      // Trigger the snackbar
      await tester.tap(find.byType(ElevatedButton));
      await tester.pumpAndSettle();

      // Verify message is displayed
      expect(find.text('Test message'), findsOneWidget);

      // Verify no action button is present
      expect(find.byType(SnackBarAction), findsNothing);
    });

    testWidgets('uses longer duration when action is present', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showAppSnackBar(
                    context,
                    'Test message',
                    actionLabel: 'Undo',
                    onAction: () {},
                  );
                },
                child: const Text('Show SnackBar'),
              ),
            ),
          ),
        ),
      );

      // Trigger the snackbar
      await tester.tap(find.byType(ElevatedButton));
      await tester.pumpAndSettle();

      // Find the SnackBar and verify duration
      final SnackBar snackBar =
          find.byType(SnackBar).evaluate().single.widget as SnackBar;

      expect(snackBar.duration, const Duration(seconds: 5));
    });

    testWidgets('ignores onAction if actionLabel is null', (tester) async {
      bool actionCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showAppSnackBar(
                    context,
                    'Test message',
                    onAction: () {
                      actionCalled = true;
                    },
                  );
                },
                child: const Text('Show SnackBar'),
              ),
            ),
          ),
        ),
      );

      // Trigger the snackbar
      await tester.tap(find.byType(ElevatedButton));
      await tester.pumpAndSettle();

      // Verify message is displayed
      expect(find.text('Test message'), findsOneWidget);

      // Verify no action button is present (actionLabel was null)
      expect(find.byType(SnackBarAction), findsNothing);

      // Wait for snackbar to disappear
      await tester.pumpAndSettle(const Duration(seconds: 5));

      // Verify callback was NOT called
      expect(actionCalled, false);
    });
  });

  group('showAppSnackBar - pending Undo', () {
    Future<BuildContext> pumpHost(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                ctx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );
      return ctx;
    }

    testWidgets('a later toast queues behind Undo instead of replacing it', (
      tester,
    ) async {
      final context = await pumpHost(tester);
      var undone = false;
      showAppSnackBar(
        context,
        'Setlist deleted',
        actionLabel: 'Undo',
        onAction: () => undone = true,
      );
      await tester.pumpAndSettle();
      showAppSnackBar(context, 'Copied links');
      await tester.pump();

      // The Undo is still on screen and still works.
      expect(find.text('Setlist deleted'), findsOneWidget);
      expect(find.text('Copied links'), findsNothing);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(undone, isTrue);

      // The queued toast shows once the Undo snackbar is gone.
      expect(find.text('Copied links'), findsOneWidget);
    });

    for (final screenReader in [false, true]) {
      testWidgets('Undo leaves in time and lets the next message in, '
          'screen reader: $screenReader', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(accessibleNavigation: screenReader);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final context = await pumpHost(tester);
        showAppSnackBar(
          context,
          'Recording deleted',
          actionLabel: 'Undo',
          onAction: () {},
        );
        await tester.pumpAndSettle();
        showAppSnackBar(context, 'Could not save', error: true);

        // Well inside the 8 seconds a deleted recording's audio is kept for.
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
        expect(find.text('Undo'), findsNothing);
        expect(find.text('Could not save'), findsOneWidget);
      });
    }

    testWidgets('without a pending Undo a new toast replaces the old one', (
      tester,
    ) async {
      final context = await pumpHost(tester);
      showAppSnackBar(context, 'First');
      await tester.pumpAndSettle();
      showAppSnackBar(context, 'Second');
      await tester.pumpAndSettle();

      expect(find.text('First'), findsNothing);
      expect(find.text('Second'), findsOneWidget);
    });
  });
}
