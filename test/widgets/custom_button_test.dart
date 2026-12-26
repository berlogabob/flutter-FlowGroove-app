import 'package:flowgroove/widgets/custom_button.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_helpers.dart';

void main() {
  group('CustomButton', () {
    testWidgets('renders primary button with label', (tester) async {
      await pumpAppWidget(tester, const CustomButton(label: 'Click Me'));

      expect(findText('Click Me'), findsOneWidget);
      expect(find.byType(ElevatedButton), findsOneWidget);
    });

    testWidgets('renders secondary button', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(
          label: 'Secondary',
          variant: ButtonVariant.secondary,
        ),
      );

      expect(findText('Secondary'), findsOneWidget);
      expect(find.byType(ElevatedButton), findsOneWidget);
    });

    testWidgets('renders outline button', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: 'Outline', variant: ButtonVariant.outline),
      );

      expect(findText('Outline'), findsOneWidget);
      expect(find.byType(OutlinedButton), findsOneWidget);
    });

    testWidgets('renders text button', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: 'Text', variant: ButtonVariant.text),
      );

      expect(findText('Text'), findsOneWidget);
      expect(find.byType(TextButton), findsOneWidget);
    });

    testWidgets('renders button with icon', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: 'With Icon', icon: Icons.add),
      );

      expect(findText('With Icon'), findsOneWidget);
      expect(findIcon(Icons.add), findsOneWidget);
    });

    testWidgets('renders loading state', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: 'Loading', isLoading: true),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(findText('Loading'), findsOneWidget);
    });

    testWidgets('renders loading state without label', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: '', isLoading: true),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('calls onPressed when tapped', (tester) async {
      bool wasPressed = false;

      await pumpAppWidget(
        tester,
        CustomButton(label: 'Press Me', onPressed: () => wasPressed = true),
      );

      await tester.tap(findText('Press Me'));
      await tester.pump();

      expect(wasPressed, isTrue);
    });

    testWidgets('does not call onPressed when disabled', (tester) async {
      const bool wasPressed = false;

      await pumpAppWidget(tester, const CustomButton(label: 'Disabled'));

      await tester.tap(findText('Disabled'));
      await tester.pump();

      expect(wasPressed, isFalse);
      expect(
        tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed,
        isNull,
      );
    });

    testWidgets('does not call onPressed when loading', (tester) async {
      bool wasPressed = false;

      await pumpAppWidget(
        tester,
        CustomButton(
          label: 'Loading',
          isLoading: true,
          onPressed: () => wasPressed = true,
        ),
      );

      // The spinner may stand where the label was, so tap the button itself.
      await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
      await tester.pump();

      expect(wasPressed, isFalse);
    });

    testWidgets('renders full width button', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: 'Full Width', fullWidth: true),
      );

      final buttonFinder = find.byType(ElevatedButton);
      final buttonSize = tester.getSize(buttonFinder);
      final screenSize = tester.getSize(find.byType(MaterialApp));

      expect(buttonSize.width, equals(screenSize.width));
    });

    testWidgets('renders small button', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: 'Small', size: ButtonSize.small),
      );

      expect(findText('Small'), findsOneWidget);
    });

    testWidgets('renders medium button', (tester) async {
      await pumpAppWidget(tester, const CustomButton(label: 'Medium'));

      expect(findText('Medium'), findsOneWidget);
    });

    testWidgets('renders large button', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomButton(label: 'Large', size: ButtonSize.large),
      );

      expect(findText('Large'), findsOneWidget);
    });

    testWidgets('renders button without icon when icon is null', (
      tester,
    ) async {
      await pumpAppWidget(tester, const CustomButton(label: 'No Icon'));

      expect(findText('No Icon'), findsOneWidget);
    });

    testWidgets('without an icon the label is centred and loading keeps the '
        'size', (tester) async {
      Future<Size> pump({required bool isLoading}) async {
        await pumpAppWidget(
          tester,
          Center(
            child: CustomButton(label: 'Save', isLoading: isLoading),
          ),
        );
        return tester.getSize(find.byType(ElevatedButton));
      }

      final idle = await pump(isLoading: false);
      expect(
        tester.getCenter(find.text('Save')).dx,
        moreOrLessEquals(tester.getCenter(find.byType(ElevatedButton)).dx),
      );
      expect(await pump(isLoading: true), idle);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('tonal is a FilledButton, danger is red and disables while '
        'loading', (tester) async {
      await pumpAppWidget(
        tester,
        const Column(
          children: [
            CustomButton(label: 'Add', variant: ButtonVariant.tonal),
            CustomButton(
              label: 'Delete',
              variant: ButtonVariant.danger,
              isLoading: true,
            ),
          ],
        ),
      );

      expect(find.byType(FilledButton), findsOneWidget);
      final danger = tester.widget<ElevatedButton>(find.byType(ElevatedButton));
      expect(danger.onPressed, isNull);
      expect(
        danger.style!.backgroundColor!.resolve({}),
        const Color(0xFFFF2D55),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });
}
