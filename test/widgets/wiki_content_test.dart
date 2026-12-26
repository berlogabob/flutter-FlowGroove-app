import 'dart:async';
import 'dart:io';

import 'package:flowgroove/widgets/help_sheet.dart';
import 'package:flowgroove/widgets/wiki_content.dart';
import 'package:flowgroove/widgets/wiki_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('stripFrontMatter', () {
    test('removes YAML front matter', () {
      const raw = '---\ntitle: "Home"\n---\n\n# Home\nbody';
      expect(stripFrontMatter(raw), '# Home\nbody');
    });
    test('removes TOML front matter', () {
      const raw = '+++\ntitle = "Home"\n+++\nBody only';
      expect(stripFrontMatter(raw), 'Body only');
    });
    test('returns input unchanged when no front matter', () {
      const raw = '# Home\nbody';
      expect(stripFrontMatter(raw), '# Home\nbody');
    });
  });

  group('wikiKeyForPath', () {
    test('maps a section path to its key', () {
      expect(wikiKeyForPath('/main/songs/123'), 'songs');
      expect(wikiKeyForPath('/main/home'), 'home');
      expect(wikiKeyForPath('/main/metronome'), 'metronome');
    });
    test('resolves even with a base-href/fragment prefix', () {
      // Regression: hash strategy leaked `/app/...` paths that broke startsWith.
      expect(wikiKeyForPath('/app/main/home'), 'home');
      expect(wikiKeyForPath('/app/main/songs/123'), 'songs');
    });
    test('falls back to _index for unknown paths', () {
      expect(wikiKeyForPath('/login'), '_index');
      expect(wikiKeyForPath('/'), '_index');
      expect(wikiKeyForPath('/app/'), '_index');
    });
  });

  testWidgets('help follows a page opened with pushNamed', (tester) async {
    final router = GoRouter(
      initialLocation: '/main/home',
      routes: [
        ShellRoute(
          builder: (_, _, child) => child,
          routes: [
            GoRoute(
              path: '/main/home',
              builder: (_, _) => const Scaffold(body: Text('home')),
            ),
          ],
        ),
        GoRoute(
          path: '/main/practice',
          name: 'practice',
          builder: (_, _) => const Scaffold(body: Text('practice page')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    unawaited(router.pushNamed('practice'));
    await tester.pumpAndSettle();

    unawaited(showHelpSheet(tester.element(find.text('practice page'))));
    await tester.pump();

    final panel = tester.widget<WikiPanel>(find.byType(WikiPanel));
    expect(wikiKeyForPath(panel.path!), 'practice');
  });

  test('wikiAssetForKey builds the asset path', () {
    expect(wikiAssetForKey('songs'), 'site/content/wiki/songs.md');
    expect(wikiAssetForKey('_index'), 'site/content/wiki/_index.md');
  });

  group('wikiKeyForHref', () {
    test('maps internal relative slugs to keys', () {
      expect(wikiKeyForHref('home/'), 'home');
      expect(wikiKeyForHref('songs.md'), 'songs');
      expect(wikiKeyForHref('concert-mode/'), 'concert-mode');
      expect(wikiKeyForHref('../rehearsals/'), 'rehearsals');
      expect(wikiKeyForHref('./tuner'), 'tuner');
    });
    test('strips query and fragment', () {
      expect(wikiKeyForHref('bands/?x=1#top'), 'bands');
    });
    test('index variants resolve to _index', () {
      expect(wikiKeyForHref('_index/'), '_index');
      expect(wikiKeyForHref('index.md'), '_index');
    });
    test('external and unknown links return null (open in new tab)', () {
      expect(wikiKeyForHref('https://flowgroove.app/faq/'), null);
      expect(wikiKeyForHref('mailto:hi@x.com'), null);
      expect(
        wikiKeyForHref('../faq/'),
        null,
      ); // valid Hugo page, but not a wiki key
      expect(wikiKeyForHref('nope/'), null);
      expect(wikiKeyForHref(''), null);
    });
  });

  test('every link inside the help pages leads to a page', () {
    final link = RegExp(r'\]\(([^)\s]+)\)');
    final slug = RegExp(r'^slug: (\S+)$', multiLine: true);
    final slugs = {
      for (final post in Directory('site/content/blog').listSync())
        if (post is File && post.path.endsWith('.md'))
          slug.firstMatch(post.readAsStringSync())?.group(1),
    };
    for (final file in Directory('site/content/wiki').listSync()) {
      final from = (file as File).uri.pathSegments.last.replaceAll('.md', '');
      for (final match in link.allMatches(file.readAsStringSync())) {
        final href = match.group(1)!;
        if (href.startsWith('http') || href.startsWith('mailto:')) continue;
        final key = wikiKeyForHref(href);
        if (key != null) {
          expect(File(wikiAssetForKey(key)).existsSync(), isTrue, reason: href);
          continue;
        }
        // A link out of the help opens on the public site.
        final url = siteUrlForHref(href, from: from);
        expect(url.origin, 'https://flowgroove.app', reason: href);
        final page = url.path.replaceAll(RegExp(r'^/|/$'), '');
        // A blog post takes its address from its `slug`, not its file name.
        final isPost =
            page.startsWith('blog/') && slugs.contains(page.substring(5));
        expect(
          isPost ||
              File('site/content/$page.md').existsSync() ||
              File('site/content/$page/_index.md').existsSync(),
          isTrue,
          reason: '$href in $from',
        );
      }
    }
  });
}
