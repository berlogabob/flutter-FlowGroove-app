import 'package:flowgroove/screens/auth/forgot_password_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Enter in the email field submits the form', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: ForgotPasswordScreen())),
    );
    await tester.enterText(find.byType(TextFormField), 'not-an-email');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    // Submitting runs the form validator, the same as the button does.
    expect(find.text('Please enter a valid email'), findsOneWidget);
  });
}
