import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../router/app_router.dart' show appRouter;
import '../theme/mono_pulse_theme.dart';
import '../utils/responsive_breakpoints.dart';
import '../utils/snackbar.dart';
import 'wiki_content.dart';

/// Pages for people who came by a link: help about the band's own screens says
/// nothing to them.
const _guestPaths = {'/event', '/live', '/join', '/join-welcome'};

/// On desktop, render the app in a phone-width column ([desktopAppWidth]) with the
/// wiki panel on the right. [app] is the root navigator (the builder's
/// `child`), so all its dialogs/menus/overlays stay inside the left column.
/// Guest pages have no panel: the column stands in the middle.
class DesktopWiki extends StatefulWidget {
  const DesktopWiki({required this.app, super.key, this.router});

  final Widget app;

  /// The app's router, unless a test brings its own.
  final GoRouter? router;

  @override
  State<DesktopWiki> createState() => _DesktopWikiState();
}

class _DesktopWikiState extends State<DesktopWiki> {
  late final _router = widget.router ?? appRouter;
  late bool _panel = _wanted;

  /// Nothing yet on the first frame of a cold start: no page is open.
  bool get _wanted =>
      _router.routerDelegate.currentConfiguration.isNotEmpty &&
      !_guestPaths.contains(_router.state.uri.path);

  @override
  void initState() {
    super.initState();
    _router.routerDelegate.addListener(_onPage);
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_onPage);
    super.dispose();
  }

  // The router also reports while the tree is being built.
  void _onPage() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _panel != _wanted) setState(() => _panel = _wanted);
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (getBreakpoint(constraints.maxWidth) != ScreenBreakpoint.desktop) {
        return widget.app;
      }
      final mq = MediaQuery.of(context);
      return ColoredBox(
        color: context.mp.surface,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            // First with and without the panel, so the app keeps its state.
            SizedBox(
              width: desktopAppWidth,
              child: MediaQuery(
                data: mq.copyWith(size: Size(desktopAppWidth, mq.size.height)),
                child: widget.app,
              ),
            ),
            if (_panel) ...[
              Container(width: 1, color: context.mp.borderSubtle),
              Expanded(child: WikiPanel(router: widget.router)),
            ],
          ],
        ),
      );
    },
  );
}

/// Desktop-only right panel showing the wiki page that matches the current app
/// screen. Lives OUTSIDE the app navigator (a sibling of `child` in
/// `MaterialApp.router`'s builder), so dialog barriers never dim it. Reads the
/// current location from the global [appRouter] and renders the bundled
/// markdown that doubles as the Hugo wiki source.
class WikiPanel extends StatefulWidget {
  const WikiPanel({super.key, this.path, this.router});

  /// Show the page for this app path and stay on it (the phone help sheet).
  /// Null: follow the app's current screen (the desktop panel).
  final String? path;

  /// The app's router, unless a test brings its own.
  final GoRouter? router;

  @override
  State<WikiPanel> createState() => _WikiPanelState();
}

class _WikiPanelState extends State<WikiPanel> {
  GoRouter get _router => widget.router ?? appRouter;
  Listenable? _location;
  String _key = '';
  Future<String>? _content;

  /// When pinned, the panel stays on the user-chosen page and stops following
  /// app screen changes. Auto-enabled when the user taps an internal wiki link.
  bool _pinned = false;

  @override
  void initState() {
    super.initState();
    if (widget.path == null) {
      _location = _router.routeInformationProvider
        ..addListener(_onRouteChanged);
    }
    _sync();
  }

  @override
  void dispose() {
    _location?.removeListener(_onRouteChanged);
    super.dispose();
  }

  void _onRouteChanged() {
    if (_pinned) return; // user is reading a pinned page; don't yank it away
    setState(_sync);
  }

  void _togglePin() {
    setState(() {
      _pinned = !_pinned;
      if (!_pinned) _sync(); // back to mirroring: resync to the current screen
    });
  }

  void _sync() {
    // Use go_router's RESOLVED location, not the raw platform URI. Under the
    // default hash strategy the raw `routeInformationProvider.value.uri` is the
    // whole browser URL (`/app/#/main/home`) whose `.path` is `/app/`, so the
    // mapping always fell back to `_index`. `appRouter.state.uri` is `/main/home`.
    final path = widget.path ?? _router.state.uri.path;
    final key = wikiKeyForPath(path);
    if (key == _key && _content != null) return;
    _key = key;
    _content = _load(key);
  }

  Future<String> _load(String key) async {
    try {
      return stripFrontMatter(
        await rootBundle.loadString(wikiAssetForKey(key)),
      );
    } catch (_) {
      // Fall back to the index if a screen has no dedicated page yet.
      return stripFrontMatter(
        await rootBundle.loadString(wikiAssetForKey('_index')),
      );
    }
  }

  Future<void> _open(BuildContext context, Uri url) async {
    var opened = false;
    try {
      opened = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('Help link failed: $e');
    }
    if (!opened && context.mounted) {
      showAppSnackBar(context, 'Could not open this link.', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Material ancestor: the panel is a sibling of the app navigator (see
    // [DesktopWiki]), so it has no Scaffold/Material of its own —
    // the toolbar button would assert without this.
    return Material(
      color: context.mp.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.path == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                MonoPulseSpacing.lg,
                MonoPulseSpacing.sm,
                MonoPulseSpacing.sm,
                0, // ds-allow: existing zero top inset, only re-indented
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: _togglePin,
                    icon: Icon(
                      _pinned ? Icons.push_pin : Icons.push_pin_outlined,
                      size: 16,
                    ),
                    label: Text(_pinned ? 'Pinned' : 'Following app'),
                    style: TextButton.styleFrom(
                      foregroundColor: _pinned
                          ? MonoPulseColors.accentOrange
                          : context.mp.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: FutureBuilder<String>(
              future: _content,
              builder: (context, snap) {
                if (snap.hasError) {
                  return Center(
                    child: Text(
                      'Could not load this help page.',
                      style: MonoPulseTypography.bodyMedium.copyWith(
                        color: context.mp.textSecondary,
                      ),
                    ),
                  );
                }
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                return Markdown(
                  data: snap.data!,
                  padding: const EdgeInsets.all(MonoPulseSpacing.xl),
                  styleSheet: MarkdownStyleSheet(
                    h1: MonoPulseTypography.headlineSmall.copyWith(
                      color: context.mp.textPrimary,
                    ),
                    p: MonoPulseTypography.bodyMedium.copyWith(
                      color: context.mp.textSecondary,
                    ),
                    listBullet: MonoPulseTypography.bodyMedium.copyWith(
                      color: context.mp.textSecondary,
                    ),
                    a: const TextStyle(color: MonoPulseColors.accentOrange),
                  ),
                  onTapLink: (text, href, title) {
                    if (href == null) return;
                    final key = wikiKeyForHref(href);
                    if (key != null) {
                      // Internal wiki link → swap panel content in place and pin
                      // so changing app screens won't yank the page away.
                      setState(() {
                        _pinned = true;
                        _key = key;
                        _content = _load(key);
                      });
                    } else {
                      // Everything else opens on the public site.
                      _open(context, siteUrlForHref(href, from: _key));
                    }
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
