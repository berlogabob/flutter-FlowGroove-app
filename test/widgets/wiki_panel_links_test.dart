import 'package:flowgroove/widgets/wiki_panel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');
  late List<String> launched;
  late bool opens;

  setUp(() {
    launched = [];
    opens = true;
    rootBundle.clear();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      if (call.method != 'launch') return true;
      launched.add((call.arguments as Map)['url'] as String);
      return opens;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
  });

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: WikiPanel(path: '/main/home')),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }

  Future<void> tapLink(WidgetTester tester, String href) async {
    tester.widget<Markdown>(find.byType(Markdown)).onTapLink!('link', href, '');
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a link out of the help opens on the public site', (
    tester,
  ) async {
    await pump(tester);
    await tapLink(tester, '/blog/concert-mode/');
    expect(launched, ['https://flowgroove.app/blog/concert-mode/']);
  });

  testWidgets('a link that cannot be opened says so', (tester) async {
    await pump(tester);
    opens = false;
    await tapLink(tester, '/blog/concert-mode/');
    expect(find.text('Could not open this link.'), findsOneWidget);
  });

  testWidgets('a page that cannot be loaded says so', (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (_) async => null);
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    await pump(tester);
    expect(find.text('Could not load this help page.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
