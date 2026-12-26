import 'package:flowgroove/widgets/tag_input_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Save keeps the tag still in the field', (tester) async {
    List<String>? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await TagInputDialog.show(
                context,
                initialTags: ['rock'],
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' Live ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, ['rock', 'live']);
  });
}
