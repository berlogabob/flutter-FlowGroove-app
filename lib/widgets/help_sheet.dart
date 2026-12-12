import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../theme/mono_pulse_theme.dart';
import '../utils/responsive_breakpoints.dart';
import 'wiki_panel.dart';

/// Whether the desktop wiki panel is beside the app. The app column's own
/// MediaQuery is narrowed to phone width there, so read the window instead.
bool wikiPanelShown(BuildContext context) {
  final view = View.of(context);
  final width = view.physicalSize.width / view.devicePixelRatio;
  return getBreakpoint(width) == ScreenBreakpoint.desktop;
}

/// Help on phones and tablets (UX audit P3-10): the wiki page for the screen
/// under the sheet, the same page the desktop panel shows beside the app.
Future<void> showHelpSheet(BuildContext context) {
  final path = GoRouter.maybeOf(context)
      ?.routerDelegate
      .currentConfiguration
      .uri
      .path;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    clipBehavior: Clip.antiAlias,
    backgroundColor: context.mp.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(MonoPulseRadius.xlarge),
      ),
    ),
    builder: (sheetContext) => FractionallySizedBox(
      heightFactor: _helpHeight,
      child: WikiPanel(path: path),
    ),
  );
}

/// Share of the screen the help sheet covers.
const double _helpHeight = 0.85;
