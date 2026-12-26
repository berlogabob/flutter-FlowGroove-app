import 'package:flowgroove/widgets/support_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');

  Future<void> tapInSheet(
    WidgetTester tester,
    String row,
    Future<bool> Function() onLaunch,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      launcher,
      (call) async => call.method == 'launch' ? onLaunch() : true,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSupportSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(row));
    await tester.pumpAndSettle();
  }

  for (final row in ['Telegram', 'WhatsApp']) {
    testWidgets('$row says when nothing can open it', (tester) async {
      await tapInSheet(tester, row, () async => false);
      expect(find.text('Could not open $row.'), findsOneWidget);
    });

    testWidgets('$row says when opening it fails', (tester) async {
      await tapInSheet(
        tester,
        row,
        () async => throw PlatformException(code: 'no_handler'),
      );
      expect(find.text('Could not open $row.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
