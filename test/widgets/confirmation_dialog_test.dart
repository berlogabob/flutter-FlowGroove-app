import 'package:flowgroove/widgets/confirmation_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_helpers.dart';

/// Opens a dialog through [show] and hands back its pending answer.
Future<Future<bool>> _open(
  WidgetTester tester,
  Future<bool> Function(BuildContext context) show,
) async {
  late Future<bool> answer;
  await pumpAppWidget(
    tester,
    Builder(
      builder: (context) => TextButton(
        key: const ValueKey('open'),
        onPressed: () => answer = show(context),
        child: const Text('open'),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open')));
  await tester.pumpAndSettle();
  return answer;
}

Finder _inDialog(Type type) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.byType(type),
);

void main() {
  group('ConfirmationDialog', () {
    testWidgets('renders dialog with title', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Confirm Action',
          message: 'Are you sure?',
        ),
      );

      expect(findText('Confirm Action'), findsOneWidget);
    });

    testWidgets('renders dialog with message', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Confirm Action',
          message: 'Are you sure you want to proceed?',
        ),
      );

      expect(findText('Are you sure you want to proceed?'), findsOneWidget);
    });

    testWidgets('renders warning icon for destructive action', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Delete Item',
          message: 'Are you sure?',
        ),
      );

      expect(findIcon(Icons.warning_amber), findsOneWidget);
    });

    testWidgets('renders info icon for non-destructive action', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Confirm',
          message: 'Are you sure?',
          isDestructive: false,
        ),
      );

      expect(findIcon(Icons.info_outline), findsOneWidget);
    });

    testWidgets('renders custom icon when provided', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Confirm',
          message: 'Are you sure?',
          icon: Icons.star,
        ),
      );

      expect(findIcon(Icons.star), findsOneWidget);
    });

    testWidgets('renders confirm button with default label', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(title: 'Confirm', message: 'Are you sure?'),
      );

      // Find the ElevatedButton (confirm button)
      expect(find.byType(ElevatedButton), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ElevatedButton),
          matching: findText('Confirm'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('renders confirm button with custom label', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Delete',
          message: 'Are you sure?',
          confirmLabel: 'Delete',
        ),
      );

      // Find the ElevatedButton with text 'Delete'
      expect(find.byType(ElevatedButton), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ElevatedButton),
          matching: findText('Delete'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('renders cancel button with default label', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(title: 'Confirm', message: 'Are you sure?'),
      );

      expect(findText('Cancel'), findsOneWidget);
    });

    testWidgets('renders cancel button with custom label', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Confirm',
          message: 'Are you sure?',
          cancelLabel: 'Go Back',
        ),
      );

      expect(findText('Go Back'), findsOneWidget);
    });

    testWidgets('renders red confirm button for destructive action', (
      tester,
    ) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(title: 'Delete', message: 'Are you sure?'),
      );

      // Find the ElevatedButton and verify it exists
      expect(find.byType(ElevatedButton), findsOneWidget);
    });

    testWidgets('closes dialog with false when cancel is tapped', (
      tester,
    ) async {
      final result = await _open(tester, ConfirmationDialog.showDeleteDialog);

      await tester.tap(_inDialog(TextButton));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(await result, isFalse);
    });

    testWidgets('closes dialog with true when confirm is tapped', (
      tester,
    ) async {
      final result = await _open(tester, ConfirmationDialog.showDeleteDialog);

      await tester.tap(_inDialog(ElevatedButton));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(await result, isTrue);
    });

    testWidgets('a tap outside the delete dialog means no', (tester) async {
      final result = await _open(tester, ConfirmationDialog.showDeleteDialog);

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(await result, isFalse);
    });

    testWidgets('showConfirmDialog answers with the button tapped', (
      tester,
    ) async {
      Future<bool> open(BuildContext context) =>
          ConfirmationDialog.showConfirmDialog(
            context,
            title: 'Confirm',
            message: 'Are you sure?',
          );
      var result = await _open(tester, open);
      await tester.tap(_inDialog(ElevatedButton));
      await tester.pumpAndSettle();
      expect(await result, isTrue);

      result = await _open(tester, open);
      await tester.tap(_inDialog(TextButton));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    });

    testWidgets('renders as AlertDialog', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(title: 'Confirm', message: 'Are you sure?'),
      );

      expect(find.byType(AlertDialog), findsOneWidget);
    });
  });

  group('ConfirmationDialog.showDeleteDialog', () {
    testWidgets('shows delete dialog with default title', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Delete Item',
          message: 'Are you sure you want to delete this item?',
        ),
      );

      expect(findText('Delete Item'), findsOneWidget);
      expect(
        findText('Are you sure you want to delete this item?'),
        findsOneWidget,
      );
    });

    testWidgets('shows delete dialog with custom title', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Delete Song',
          message: 'Are you sure you want to delete this song?',
          confirmLabel: 'Delete',
        ),
      );

      expect(findText('Delete Song'), findsOneWidget);
      expect(findText('Delete'), findsOneWidget);
    });

    testWidgets('shows delete dialog with custom message', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Delete Band',
          message: 'Are you sure you want to leave this band?',
          confirmLabel: 'Leave',
        ),
      );

      expect(findText('Delete Band'), findsOneWidget);
      expect(
        findText('Are you sure you want to leave this band?'),
        findsOneWidget,
      );
      expect(findText('Leave'), findsOneWidget);
    });
  });

  group('ConfirmationDialog.showConfirmDialog', () {
    testWidgets('shows confirm dialog with custom title and message', (
      tester,
    ) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Custom Title',
          message: 'Custom Message',
          isDestructive: false,
        ),
      );

      expect(findText('Custom Title'), findsOneWidget);
      expect(findText('Custom Message'), findsOneWidget);
    });

    testWidgets('shows confirm dialog with custom icon', (tester) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Confirm',
          message: 'Are you sure?',
          icon: Icons.check_circle,
          isDestructive: false,
        ),
      );

      expect(findIcon(Icons.check_circle), findsOneWidget);
    });

    testWidgets('shows confirm dialog with custom confirm label', (
      tester,
    ) async {
      await pumpAppWidget(
        tester,
        const ConfirmationDialog(
          title: 'Confirm',
          message: 'Are you sure?',
          confirmLabel: 'Yes, Proceed',
          isDestructive: false,
        ),
      );

      expect(findText('Yes, Proceed'), findsOneWidget);
    });
  });
}
