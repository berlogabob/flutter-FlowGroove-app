import 'package:flowgroove/providers/analytics_consent_provider.dart';
import 'package:flowgroove/providers/haptics_provider.dart';
import 'package:flowgroove/providers/keep_screen_on_provider.dart';
import 'package:flowgroove/providers/output_delay_provider.dart';
import 'package:flowgroove/providers/theme_mode_provider.dart';
import 'package:flowgroove/screens/settings/app_settings_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<ProviderContainer> pump(WidgetTester tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: AppSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('the footer link uses the Telegram address that resolves', (
    tester,
  ) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final launched = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      if (call.method == 'launch') {
        launched.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
    await pump(tester);
    await tester.scrollUntilVisible(
      find.text('berloga'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('berloga'));
    await tester.pump();

    expect(launched, ['https://telegram.me/berloga']);
  });

  testWidgets('the two battery rows have different names', (tester) async {
    await pump(tester);
    await tester.scrollUntilVisible(
      find.text('Battery exemption'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Battery exemption'), findsOneWidget);
    expect(find.text('Keep timing reliable'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('the Android battery setup row is only on Android', (
    tester,
  ) async {
    await pump(tester);
    await tester.scrollUntilVisible(
      find.text('Audio latency offset'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Keep timing reliable'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  Future<void> toDelay(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.text('Audio latency offset'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Audio latency offset'));
    await tester.pumpAndSettle();
  }

  testWidgets('the latency row sets the delay and opens its test', (
    tester,
  ) async {
    final container = await pump(tester);
    await toDelay(tester);
    await tester.tap(find.byTooltip('Increase latency'));
    await tester.pump();
    expect(find.text('10 ms'), findsOneWidget);
    expect(container.read(outputDelayProvider).delayMs, 10);

    await tester.tap(find.text('Audio latency offset'));
    await tester.pumpAndSettle();
    expect(find.text('Start the test'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('no delay test where the engine has one offset for all', (
    tester,
  ) async {
    await pump(tester);
    await toDelay(tester);
    await tester.tap(find.text('Audio latency offset'));
    await tester.pumpAndSettle();
    expect(find.text('Start the test'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  group('AppSettingsScreen (#129)', () {
    testWidgets('shows all v1 settings rows', (tester) async {
      await pump(tester);

      expect(find.text('Keep screen on'), findsOneWidget);
      expect(find.text('Haptics'), findsOneWidget);
      expect(find.text('Theme'), findsOneWidget);
      expect(find.text('Quick action on song cards'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Quick action on setlist cards'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Quick action on setlist cards'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Share usage analytics'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Share usage analytics'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('AI access (MCP)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('AI access (MCP)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Audio latency offset'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Audio latency offset'), findsOneWidget);
    });

    testWidgets('haptics switch flips the global provider', (tester) async {
      final container = await pump(tester);

      expect(container.read(hapticsEnabledProvider), isTrue);
      await tester.tap(find.widgetWithText(SwitchListTile, 'Haptics'));
      await tester.pumpAndSettle();
      expect(container.read(hapticsEnabledProvider), isFalse);
    });

    testWidgets('keep-screen-on and analytics switches flip providers', (
      tester,
    ) async {
      final container = await pump(tester);

      await tester.tap(find.widgetWithText(SwitchListTile, 'Keep screen on'));
      await tester.pumpAndSettle();
      expect(container.read(keepScreenOnProvider), isFalse);

      // Share-analytics moved below the fold once the Setlists section was
      // added — scroll it into view before tapping.
      await tester.scrollUntilVisible(
        find.widgetWithText(SwitchListTile, 'Share usage analytics'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(
        find.widgetWithText(SwitchListTile, 'Share usage analytics'),
      );
      await tester.pumpAndSettle();
      expect(container.read(analyticsConsentProvider), isFalse);
    });

    testWidgets('theme segmented switch sets themeModeProvider', (
      tester,
    ) async {
      final container = await pump(tester);

      expect(container.read(themeModeProvider), ThemeMode.light);
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(container.read(themeModeProvider), ThemeMode.dark);
    });

    testWidgets('back arrow is present and pops the route (web escape)', (
      tester,
    ) async {
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (_, _) => const Scaffold(body: Text('home-screen')),
          ),
          GoRoute(
            path: '/settings',
            name: 'settings',
            builder: (_, _) => const AppSettingsScreen(),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(child: MaterialApp.router(routerConfig: router)),
      );
      await tester.pumpAndSettle();
      router.pushNamed('settings');
      await tester.pumpAndSettle();

      expect(find.text('Keep screen on'), findsOneWidget);
      final back = find.byIcon(Icons.arrow_back);
      expect(back, findsOneWidget, reason: 'pushed screen must offer Back');

      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.text('home-screen'), findsOneWidget);
    });

    testWidgets('latency stepper adjusts and clamps', (tester) async {
      await pump(tester);
      await tester.scrollUntilVisible(
        find.byIcon(Icons.add),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      expect(find.text('10 ms'), findsOneWidget);

      await tester.ensureVisible(find.byIcon(Icons.remove));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.remove));
      await tester.pumpAndSettle();
      expect(find.text('0 ms'), findsOneWidget);
    });
  });
}
