import 'package:flowgroove/widgets/custom_text_field.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_helpers.dart';

void main() {
  group('CustomTextField', () {
    testWidgets('renders text field without label', (tester) async {
      await pumpAppWidget(tester, const CustomTextField(hint: 'Enter text'));

      expect(findText('Enter text'), findsOneWidget);
      expect(find.byType(TextFormField), findsOneWidget);
    });

    testWidgets('renders text field with label', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomTextField(label: 'Name', hint: 'Enter your name'),
      );

      // Label is rendered as RichText, TextFormField is present
      expect(find.byType(RichText), findsNWidgets(2)); // Label + hint
      expect(find.byType(TextFormField), findsOneWidget);
    });

    testWidgets('renders required field indicator', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomTextField(label: 'Email', required: true),
      );

      // Label with required indicator is rendered as RichText
      expect(find.byType(RichText), findsOneWidget);
      // Verify the RichText contains the required indicator by checking the widget tree
      final richText = tester.widget<RichText>(find.byType(RichText));
      expect(richText.text.toPlainText(), contains('*'));
    });

    testWidgets('renders prefix icon', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomTextField(prefixIcon: Icons.email),
      );

      expect(findIcon(Icons.email), findsOneWidget);
    });

    testWidgets('renders suffix widget', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomTextField(suffix: Icon(Icons.visibility)),
      );

      expect(findIcon(Icons.visibility), findsOneWidget);
    });

    testWidgets('allows entering text', (tester) async {
      await pumpAppWidget(tester, const CustomTextField(hint: 'Enter text'));

      await tester.enterText(find.byType(TextFormField), 'Hello World');
      await tester.pump();

      expect(findText('Hello World'), findsOneWidget);
    });

    testWidgets('calls onChanged when text changes', (tester) async {
      String? changedValue;

      await pumpAppWidget(
        tester,
        CustomTextField(
          hint: 'Enter text',
          onChanged: (value) => changedValue = value,
        ),
      );

      await tester.enterText(find.byType(TextFormField), 'Test');
      await tester.pump();

      expect(changedValue, equals('Test'));
    });

    testWidgets('calls onSubmitted when user submits', (tester) async {
      String? submittedValue;

      await pumpAppWidget(
        tester,
        CustomTextField(
          hint: 'Enter text',
          onSubmitted: (value) => submittedValue = value,
        ),
      );

      await tester.enterText(find.byType(TextFormField), 'Submitted');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(submittedValue, equals('Submitted'));
    });

    testWidgets('validates input with validator', (tester) async {
      final formKey = GlobalKey<FormState>();
      await pumpAppWidget(
        tester,
        Form(
          key: formKey,
          child: CustomTextField(
            label: 'Email',
            validator: (value) {
              if (value == null || value.isEmpty) {
                return 'Field is required';
              }
              return null;
            },
          ),
        ),
      );

      final formField = find.byType(TextFormField);
      expect(formKey.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('Field is required'), findsOneWidget);
      expect(formField, findsOneWidget);
    });

    testWidgets('renders email keyboard', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomTextField(keyboardType: TextInputType.emailAddress),
      );

      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.keyboardType, equals(TextInputType.emailAddress));
    });

    testWidgets('renders number keyboard', (tester) async {
      await pumpAppWidget(
        tester,
        const CustomTextField(keyboardType: TextInputType.number),
      );

      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.keyboardType, equals(TextInputType.number));
    });

    testWidgets('obscures text for password', (tester) async {
      await pumpAppWidget(tester, const CustomTextField(obscureText: true));

      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.obscureText, isTrue);
    });

    testWidgets('renders multi-line text field', (tester) async {
      await pumpAppWidget(tester, const CustomTextField(maxLines: 3));

      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.maxLines, equals(3));
    });

    testWidgets('renders read-only text field', (tester) async {
      await pumpAppWidget(tester, const CustomTextField(readOnly: true));

      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.readOnly, isTrue);
    });

    testWidgets('applies input formatters', (tester) async {
      await pumpAppWidget(
        tester,
        CustomTextField(
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
      );

      final textField = tester.widget<TextField>(find.byType(TextField));
      expect(textField.inputFormatters, isNotEmpty);
    });

    testWidgets('calls onFocus when field gains focus', (tester) async {
      bool wasFocused = false;

      await pumpAppWidget(
        tester,
        CustomTextField(onFocus: () => wasFocused = true),
      );

      await tester.tap(find.byType(TextFormField));
      await tester.pump();

      expect(wasFocused, isTrue);
    });

    testWidgets('displays controller text', (tester) async {
      final controller = TextEditingController(text: 'Initial Value');

      await pumpAppWidget(tester, CustomTextField(controller: controller));

      expect(findText('Initial Value'), findsOneWidget);

      controller.dispose();
    });
  });

  testWidgets('a field with only a hint keeps its name once filled', (
    tester,
  ) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    await pumpAppWidget(
      tester,
      CustomTextField(hint: 'Search songs', controller: text),
    );
    String label() => tester.getSemantics(find.byType(EditableText)).label;
    expect(label(), 'Search songs');
    text.text = 'Harbour';
    await tester.pumpAndSettle();
    expect(label(), 'Search songs');
  });

  testWidgets('a plain field named by its hint keeps the name once filled', (
    tester,
  ) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    await pumpAppWidget(
      tester,
      Scaffold(
        body: TextField(
          controller: text,
          decoration: const InputDecoration(hintText: 'Tag name'),
        ).namedByHint,
      ),
    );
    String label() => tester.getSemantics(find.byType(EditableText)).label;
    expect(label(), 'Tag name');
    text.text = 'slow';
    await tester.pumpAndSettle();
    expect(label(), 'Tag name');
  });
}
