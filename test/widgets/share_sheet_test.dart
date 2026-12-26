import 'dart:async';

import 'package:flowgroove/widgets/share_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

class _FakeShare extends SharePlatform {
  Future<ShareResult> Function() onShare = () async => ShareResult.unavailable;

  @override
  Future<ShareResult> share(ShareParams params) => onShare();
}

void main() {
  const message = 'Join me live & loud: https://example.com/?a=1';
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');
  final share = _FakeShare();
  // SharePlus keeps the platform it saw first, so all tests share one.
  setUpAll(() => SharePlatform.instance = share);

  late List<String> launched;
  late Future<bool> Function() onLaunch;
  String? copied;

  setUp(() {
    launched = [];
    copied = null;
    onLaunch = () async => true;
    share.onShare = () async => ShareResult.unavailable;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      if (call.method != 'launch') return true;
      launched.add((call.arguments as Map)['url'] as String);
      return onLaunch();
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(launcher, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
  });

  Future<void> openSheet(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showShareSheet(context, message, subject: 'Live + session'),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> expectFailureThenCopy(WidgetTester tester, String text) async {
    expect(find.text(text), findsOneWidget);
    await tester.tap(find.text('Copy to clipboard'));
    await tester.pumpAndSettle();
    expect(copied, message);
    expect(find.text('Copied to clipboard!'), findsOneWidget);
    expect(find.text('Copy to clipboard'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  for (final app in ['Email', 'Telegram', 'WhatsApp']) {
    testWidgets('$app that does not open shows a message and Copy', (
      tester,
    ) async {
      onLaunch = () async => false;
      await openSheet(tester);
      await tester.tap(find.text(app));
      await tester.pumpAndSettle();
      expect(launched, hasLength(1));
      await expectFailureThenCopy(
        tester,
        'Could not open $app. Copy the text instead.',
      );
    });
  }

  testWidgets('a launch error shows a message and Copy', (tester) async {
    onLaunch = () async => throw PlatformException(code: 'NO_ACTIVITY');
    await openSheet(tester);
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
    await expectFailureThenCopy(
      tester,
      'Could not open Email. Copy the text instead.',
    );
  });

  testWidgets('a failed native share shows a message and Copy', (tester) async {
    share.onShare = () async => throw Exception('no share');
    await openSheet(tester);
    await tester.tap(find.text('Share via...'));
    await tester.pumpAndSettle();
    await expectFailureThenCopy(
      tester,
      'Could not share. Copy the text instead.',
    );
  });

  testWidgets('a share that works closes the sheet without a message', (
    tester,
  ) async {
    for (final option in ['Share via...', 'Telegram']) {
      await openSheet(tester);
      await tester.tap(find.text(option));
      await tester.pumpAndSettle();
      expect(find.text('Copy to clipboard'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    }
  });

  testWidgets('a second tap while an app opens closes only the sheet', (
    tester,
  ) async {
    final opened = Completer<bool>();
    onLaunch = () => opened.future;
    await openSheet(tester);
    final telegram = tester.getCenter(find.text('Telegram'));
    await tester.tapAt(telegram);
    await tester.tapAt(telegram);
    opened.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Copy to clipboard'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('the mail link keeps spaces and signs readable', (tester) async {
    await openSheet(tester);
    await tester.tap(find.text('Email'));
    await tester.pumpAndSettle();
    final link = launched.single;
    expect(link, startsWith('mailto:?subject=Live%20%2B%20session&body='));
    expect(link, contains('Join%20me%20live%20%26%20loud'));
    expect(link, isNot(contains('+')));
  });
}
