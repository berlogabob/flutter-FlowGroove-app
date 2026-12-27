import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/wiki_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('on a desktop the help stands beside the app, not beside the '
      'pages a guest opens by a link', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/main/home',
      routes: [
        for (final path in [
          '/main/home',
          '/login',
          '/event',
          '/live',
          '/join',
          '/join-welcome',
        ])
          GoRoute(
            path: path,
            builder: (_, _) => Scaffold(body: Text(path)),
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        theme: MonoPulseTheme.theme,
        routerConfig: router,
        builder: (_, child) => DesktopWiki(app: child!, router: router),
      ),
    );
    await tester.pump();
    final app = tester.state(find.byType(Navigator).first);

    for (final (path, help) in [
      ('/main/home', findsOneWidget),
      ('/event?t=1', findsNothing),
      ('/login', findsOneWidget),
      ('/live?s=1', findsNothing),
      ('/join-welcome?code=1', findsNothing),
      ('/main/home', findsOneWidget),
    ]) {
      router.go(path);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(WikiPanel), help, reason: path);
      expect(tester.getSize(find.byType(Navigator).first).width, 480);
      if (help == findsNothing) {
        expect(tester.getCenter(find.byType(Navigator).first).dx, 720);
      }
      expect(tester.state(find.byType(Navigator).first), same(app));
    }
  });
}
