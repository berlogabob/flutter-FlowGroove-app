import 'package:flowgroove/widgets/app_sheet.dart';
import 'package:flowgroove/widgets/tag_input_dialog.dart';
import 'package:flowgroove/widgets/tuner/custom_tuning_editor.dart';
import 'package:flowgroove/widgets/tuner/instrument_picker.dart';
import 'package:flowgroove/widgets/tuner/settings_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    void Function(BuildContext context) show,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => show(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a sheet has a named Close button that closes it', (
    tester,
  ) async {
    await open(
      tester,
      (context) => showAppSheet<void>(
        context: context,
        builder: (_) => const Text('body'),
      ),
    );
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.text('body'), findsNothing);
  });

  testWidgets('Close asks a sheet that holds back closing', (tester) async {
    var asked = 0;
    await open(
      tester,
      (context) => showAppSheet<void>(
        context: context,
        builder: (_) => PopScope(
          canPop: false,
          onPopInvokedWithResult: (_, _) => asked++,
          child: const Text('body'),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(asked, 1);
    expect(find.text('body'), findsOneWidget);
  });

  testWidgets('a sheet with its own Close button gets no second one', (
    tester,
  ) async {
    await open(tester, TagInputDialog.show);
    expect(find.byTooltip('Close'), findsOneWidget);
  });

  for (final (name, content) in const <(String, Widget)>[
    ('instrument picker', InstrumentPicker()),
    ('tuner settings', TunerSettingsSheet()),
    ('custom tuning editor', CustomTuningEditor()),
  ]) {
    testWidgets('the $name has one Close button', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showAppSheet<void>(
                  context: context,
                  builder: (_) => content,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Close'), findsOneWidget);
    });
  }
}
