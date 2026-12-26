import 'package:firebase_core/firebase_core.dart';
// Firebase Core's installed test mocks; no production dependency is needed.
// ignore: depend_on_referenced_packages
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flowgroove/screens/settings/api_access_screen.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _functions = BasicMessageChannel<Object?>(
  'dev.flutter.pigeon.cloud_functions_platform_interface.CloudFunctionsHostApi.call',
  StandardMessageCodec(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(Firebase.initializeApp);

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void answer(Object? Function() reply) => messenger
      .setMockDecodedMessageHandler<Object?>(_functions, (_) async => reply());
  tearDown(
    () => messenger.setMockDecodedMessageHandler<Object?>(_functions, null),
  );

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 3600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: MonoPulseTheme.theme, home: const ApiAccessScreen()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('keys that fail to load show the error and Retry', (
    tester,
  ) async {
    answer(() => ['unavailable', 'secret internals', null]);
    await open(tester);

    expect(find.textContaining('No keys yet'), findsNothing);
    expect(find.textContaining('Could not load your keys.'), findsOneWidget);
    expect(find.textContaining('secret internals'), findsNothing);

    answer(
      () => [
        {
          'keys': [
            {'id': 'k', 'scope': 'read', 'label': 'Laptop', 'prefix': 'fg_1'},
          ],
        },
      ],
    );
    await tester.ensureVisible(find.text('Retry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Laptop'), findsOneWidget);
    expect(find.byTooltip('Revoke'), findsOneWidget);
    expect(find.textContaining('Could not load'), findsNothing);
  });

  testWidgets('an account without keys still reads "No keys yet"', (
    tester,
  ) async {
    answer(
      () => [
        {'keys': <Object?>[]},
      ],
    );
    await open(tester);
    expect(find.textContaining('No keys yet'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('the setup is steps a musician can follow', (tester) async {
    answer(
      () => [
        {'keys': <Object?>[]},
      ],
    );
    await open(tester);
    for (final jargon in [
      'README',
      'FLOWGROOVE_',
      'server',
      'cloudfunctions',
    ]) {
      expect(find.textContaining(jargon), findsNothing, reason: jargon);
    }
    expect(find.text('https://app.flowgroove.app/mcp'), findsOneWidget);
    expect(find.text('Help and developer details'), findsOneWidget);
  });
}
