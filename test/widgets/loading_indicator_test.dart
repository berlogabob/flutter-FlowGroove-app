import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/loading_indicator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_helpers.dart';

Color? _spinnerColor(WidgetTester tester) => tester
    .widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator))
    .valueColor
    ?.value;

void main() {
  group('LoadingIndicator', () {
    testWidgets('renders loading spinner', (tester) async {
      await pumpAppWidget(tester, const LoadingIndicator());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('renders with default size', (tester) async {
      await pumpAppWidget(tester, const LoadingIndicator());

      final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );

      // Default size is 40
      expect(spinner.strokeWidth, equals(3));
    });

    testWidgets('renders with custom size', (tester) async {
      await pumpAppWidget(tester, const LoadingIndicator(size: 60));

      // Verify the spinner is rendered
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.getSize(find.byType(CircularProgressIndicator)),
        const Size.square(60),
      );
    });

    testWidgets('renders with message', (tester) async {
      await pumpAppWidget(
        tester,
        const LoadingIndicator(message: 'Loading...'),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(findText('Loading...'), findsOneWidget);
    });

    testWidgets('renders without message', (tester) async {
      await pumpAppWidget(tester, const LoadingIndicator());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      verifyNotFound(findText('Loading...'));
    });

    testWidgets('renders centered', (tester) async {
      await pumpAppWidget(tester, const LoadingIndicator());

      // Verify the widget is wrapped in a Center
      expect(find.byType(Center), findsOneWidget);
    });

    testWidgets('renders message with default style', (tester) async {
      await pumpAppWidget(
        tester,
        const LoadingIndicator(message: 'Please wait'),
      );

      expect(findText('Please wait'), findsOneWidget);
    });

    testWidgets('renders message with custom style', (tester) async {
      await pumpAppWidget(
        tester,
        const LoadingIndicator(
          message: 'Custom Style',
          messageStyle: TextStyle(fontSize: 20, color: Colors.red),
        ),
      );

      expect(findText('Custom Style'), findsOneWidget);
      expect(
        tester.widget<Text>(findText('Custom Style')).style,
        const TextStyle(fontSize: 20, color: Colors.red),
      );
    });
  });

  group('LoadingSpinner', () {
    testWidgets('renders small spinner', (tester) async {
      await pumpAppWidget(tester, const LoadingSpinner());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });

    testWidgets('renders with default size', (tester) async {
      await pumpAppWidget(tester, const LoadingSpinner());

      final spinner = tester.widget<CircularProgressIndicator>(
        find.byType(CircularProgressIndicator),
      );

      // Default size is 16
      expect(spinner.strokeWidth, equals(2));
    });

    testWidgets('renders with custom size', (tester) async {
      await pumpAppWidget(tester, const Center(child: LoadingSpinner(size: 24)));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
        tester.getSize(find.byType(CircularProgressIndicator)),
        const Size.square(24),
      );
    });

    testWidgets('renders in the accent colour by default', (tester) async {
      await pumpAppWidget(tester, const LoadingSpinner());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_spinnerColor(tester), MonoPulseColors.accentOrange);
    });

    testWidgets('renders with custom color', (tester) async {
      await pumpAppWidget(tester, const LoadingSpinner(color: Colors.red));

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(_spinnerColor(tester), Colors.red);
    });
  });
}
