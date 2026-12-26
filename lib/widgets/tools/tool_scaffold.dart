import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../theme/mono_pulse_theme.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/bottom_nav_or_action_bar.dart';
import '../../widgets/demo_mode_banner.dart';
import '../../widgets/offline_indicator.dart';

/// Responsive breakpoint system for tool screens.
enum ToolBreakpoint {
  compact, // < 375px (small phones)
  medium, // 375-599px (standard phones)
  expanded, // 600-1023px (tablets)
  desktop; // >= 1024px (desktop)

  static ToolBreakpoint fromWidth(double width) {
    if (width < 375) return compact;
    if (width < 600) return medium;
    if (width < 1024) return expanded;
    return desktop;
  }

  static ToolBreakpoint of(BuildContext context) {
    return fromWidth(MediaQuery.of(context).size.width);
  }
}

/// Spacing values adapted to breakpoint.
class ToolSpacing {
  static double xs(BuildContext context) => _forBreakpoint(context, 4, 4, 4, 4);
  static double sm(BuildContext context) => _forBreakpoint(context, 8, 8, 8, 8);
  static double md(BuildContext context) =>
      _forBreakpoint(context, 12, 12, 12, 16);
  static double lg(BuildContext context) =>
      _forBreakpoint(context, 16, 16, 20, 24);
  static double xl(BuildContext context) =>
      _forBreakpoint(context, 20, 24, 28, 32);
  static double xxl(BuildContext context) =>
      _forBreakpoint(context, 24, 32, 40, 48);
  static double xxxl(BuildContext context) =>
      _forBreakpoint(context, 32, 40, 48, 64);

  static double _forBreakpoint(
    BuildContext context,
    double compact,
    double medium,
    double expanded,
    double desktop,
  ) {
    final breakpoint = ToolBreakpoint.of(context);
    switch (breakpoint) {
      case ToolBreakpoint.compact:
        return compact;
      case ToolBreakpoint.medium:
        return medium;
      case ToolBreakpoint.expanded:
        return expanded;
      case ToolBreakpoint.desktop:
        return desktop;
    }
  }
}

/// Touch target sizes adapted to breakpoint.
class ToolTouchTarget {
  static double small(BuildContext context) =>
      _forBreakpoint(context, 40, 44, 48, 56);
  static double medium(BuildContext context) =>
      _forBreakpoint(context, 44, 48, 56, 64);
  static double large(BuildContext context) =>
      _forBreakpoint(context, 48, 56, 64, 72);

  static double _forBreakpoint(
    BuildContext context,
    double compact,
    double medium,
    double expanded,
    double desktop,
  ) {
    final breakpoint = ToolBreakpoint.of(context);
    switch (breakpoint) {
      case ToolBreakpoint.compact:
        return compact;
      case ToolBreakpoint.medium:
        return medium;
      case ToolBreakpoint.expanded:
        return expanded;
      case ToolBreakpoint.desktop:
        return desktop;
    }
  }
}

/// Base scaffold for all tool screens (Metronome/Tuner/Practice).
///
/// Tools are pushed on the ROOT navigator (outside the shell), so the shell's
/// bottom bar isn't there — this scaffold renders its own pushed-mode bar:
/// `[← Back] [title] [⋮ Menu]` ([AppBottomBar.actions]). Back pops with a
/// `/main/home` fallback (deep-link cold start); Menu opens the app menu
/// sheet with [menuItems] and is hidden when there are none. There is no top
/// app bar — [title] is shown only in the bottom bar's center slot.
///
/// Usage:
/// ```dart
/// ToolScreenScaffold(
///   title: 'Metronome',
///   menuItems: [AppMenuItem(...), ...],
///   mainWidget: CentralTempoCircle(),
///   bottomWidget: BottomTransportBar(),
/// )
/// ```
class ToolScreenScaffold extends StatelessWidget {
  const ToolScreenScaffold({
    required this.title,
    required this.mainWidget,
    super.key,
    this.secondaryWidget,
    this.bottomWidget,
    this.menuItems,
    this.showOfflineIndicator = true,
  });

  /// Screen title displayed in the bottom bar's center slot.
  final String title;

  /// Main tool widget (takes most of the screen).
  final Widget mainWidget;

  /// Optional widget below main widget (e.g., fine adjustment buttons).
  final Widget? secondaryWidget;

  /// Optional bottom widget (e.g., transport bar).
  final Widget? bottomWidget;

  /// Contextual actions for the bottom bar's Menu sheet.
  final List<AppMenuItem>? menuItems;

  /// Whether to show offline indicator.
  final bool showOfflineIndicator;

  @override
  Widget build(BuildContext context) {
    final items = menuItems ?? const <AppMenuItem>[];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: Theme.of(context).brightness == Brightness.dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: context.mp.black,
        body: SafeArea(
          // The bottom bar has its own SafeArea for the home-indicator inset.
          bottom: false,
          child: Column(
            children: [
              if (showOfflineIndicator) const OfflineIndicator.banner(),
              // Main tool widget (expandable). Tools sit on the root
              // navigator, above the shell's demo banner: show it here too
              // so demo users know nothing is saved.
              Expanded(child: DemoModeBanner(child: mainWidget)),
              // Secondary widget (optional, fixed height)
              if (secondaryWidget != null) ...[
                const SizedBox(height: MonoPulseSpacing.sm),
                secondaryWidget!,
              ],
              // Bottom widget (optional, fixed height)
              if (bottomWidget != null) ...[
                const SizedBox(height: MonoPulseSpacing.sm),
                bottomWidget!,
              ],
            ],
          ),
        ),
        bottomNavigationBar: AppBottomBar.actions(
          onBack: () {
            if (context.canPop()) {
              // Tools are pushed on the root navigator on top of the shell,
              // so there's a shell screen underneath to return to.
              context.pop();
            } else {
              // Reached via go()/deep link that replaced the stack — nothing
              // to pop, fall back home instead of a dead button.
              context.go('/main/home');
            }
          },
          title: title,
          // Every tool footer shows a Menu (UX audit F-017: Recorder/Practice
          // used to hide it). Screens with their own items show those; screens
          // without fall back to the Profile/Settings rows.
          onMenu: () => showAppMenuSheet(
            context,
            title: title,
            items: items,
            showProfileRow: items.isEmpty,
          ),
        ),
      ),
    );
  }
}

/// Responsive layout for tool blocks.
///
/// Automatically rearranges blocks based on orientation:
/// - Portrait: Vertical stack
/// - Landscape: Side-by-side (when width allows)
///
/// Usage:
/// ```dart
/// ToolResponsiveLayout(
///   portraitBlocks: [block1, block2, block3],
///   landscapeBlocks: [
///     Row(children: [block1, block2]),
///     block3,
///   ],
/// )
/// ```
class ToolResponsiveLayout extends StatelessWidget {
  const ToolResponsiveLayout({
    required this.portraitBlocks,
    required this.landscapeBlocks,
    super.key,
    this.landscapeBreakpoint = 600,
  });

  /// Blocks to show in portrait mode (vertical stack).
  final List<Widget> portraitBlocks;

  /// Blocks to show in landscape mode (can use Row).
  final List<Widget> landscapeBlocks;

  /// Minimum width for landscape layout (default 600px).
  final double landscapeBreakpoint;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final useLandscape = width >= landscapeBreakpoint;

        final blocks = useLandscape ? landscapeBlocks : portraitBlocks;

        if (useLandscape) {
          return Column(children: blocks);
        } else {
          return Column(children: portraitBlocks);
        }
      },
    );
  }
}

/// Modular tool block container.
///
/// Provides consistent styling for tool blocks:
/// - Optional card background
/// - Consistent padding
/// - Optional header
///
/// Usage:
/// ```dart
/// ToolBlock(
///   header: 'Time Signature',
///   child: TimeSignatureControls(),
/// )
/// ```
class ToolBlock extends StatelessWidget {
  const ToolBlock({
    required this.child,
    super.key,
    this.showCard = false,
    this.header,
    this.padding,
  });

  /// Block content.
  final Widget child;

  /// Optional header text.
  final String? header;

  /// Whether to show card background.
  final bool showCard;

  /// Custom padding.
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final effectivePadding = padding ?? EdgeInsets.all(ToolSpacing.lg(context));

    final childWidget = Padding(padding: effectivePadding, child: child);

    if (showCard) {
      return Card(
        color: context.mp.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (header != null) ...[
              Padding(
                padding: EdgeInsets.fromLTRB(
                  ToolSpacing.lg(context),
                  ToolSpacing.lg(context),
                  ToolSpacing.lg(context),
                  ToolSpacing.md(context),
                ),
                child: Text(
                  header!,
                  style: MonoPulseTypography.labelLarge.copyWith(
                    color: context.mp.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Divider(height: 1, color: context.mp.borderSubtle),
            ],
            childWidget,
          ],
        ),
      );
    }

    return childWidget;
  }
}
