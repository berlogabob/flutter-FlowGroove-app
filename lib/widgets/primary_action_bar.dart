import 'package:material_ui/material_ui.dart';
import '../theme/mono_pulse_theme.dart';
import 'custom_button.dart';
import 'menu_items_scope.dart';

/// A persistent bottom action bar for form screens.
///
/// Pins a full-width primary action button to the bottom of the screen
/// with safe area awareness, suitable for Create/Edit form screens.
///
/// The action bar is always visible and doesn't scroll with content.
///
/// Usage:
/// ```dart
/// Scaffold(
///   appBar: AppBar(title: const Text('Create Item')),
///   body: SingleChildScrollView(
///     child: Column(
///       children: [
///         // Form fields
///       ],
///     ),
///   ),
///   bottomNavigationBar: PrimaryActionBar(
///     label: 'Create',
///     onPressed: _handleCreate,
///     isLoading: _isLoading,
///   ),
/// )
/// ```
class PrimaryActionBar extends StatelessWidget {
  const PrimaryActionBar({
    required this.label,
    super.key,
    this.isLoading = false,
    this.variant = ButtonVariant.primary,
    this.size = ButtonSize.large,
    this.backgroundColor,
    this.elevation = 8,
    this.onPressed,
    this.icon,
    this.secondaryAction,
  });

  /// Text displayed on the action button
  final String label;

  /// Callback when the action button is pressed
  final VoidCallback? onPressed;

  /// Whether the button is in a loading state
  final bool isLoading;

  /// The visual variant of the button (defaults to primary)
  final ButtonVariant variant;

  /// The size of the button (defaults to large for prominence)
  final ButtonSize size;

  /// Optional icon to display before the label
  final IconData? icon;

  /// Optional secondary action button (e.g., "Cancel")
  final ({String label, VoidCallback onPressed})? secondaryAction;

  /// Background color of the action bar
  final Color? backgroundColor;

  /// Elevation/shadow of the action bar
  final double elevation;

  /// Whether the shell shows this screen's action for it (UX audit P1-8,
  /// P3-12): inside the shell, Save sits in the shell's own bar (the middle
  /// slot of `[Back] [Save] [Menu]` in portrait, the top bar beside the rail
  /// in landscape), so the screen drops this bar and there is one bar, not
  /// two stacked. Outside the shell (an imperative push, a bare widget test)
  /// nothing else would show Save, so this bar stays.
  static bool shownByShell(BuildContext context) =>
      CurrentBranchScope.indexOf(context) != null;

  /// This bar where the shell doesn't show [shellAction], else null. Pass it
  /// as the screen's `bottomNavigationBar`.
  PrimaryActionBar? unlessShownByShell(BuildContext context) =>
      shownByShell(context) ? null : this;

  /// The same action as a compact button for the shell bar slot. Publish it
  /// as `MenuScopeData.primaryAction`.
  Widget shellAction() {
    return CustomButton(
      label: label,
      onPressed: onPressed,
      variant: variant,
      isLoading: isLoading,
      icon: icon,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor ?? context.mp.surface,
      elevation: elevation,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          child: secondaryAction != null
              ? Row(
                  children: [
                    Expanded(
                      child: CustomButton(
                        label: secondaryAction!.label,
                        onPressed: secondaryAction!.onPressed,
                        variant: ButtonVariant.outline,
                        size: size,
                        fullWidth: true,
                      ),
                    ),
                    const SizedBox(width: MonoPulseSpacing.md),
                    Expanded(
                      child: CustomButton(
                        label: label,
                        onPressed: onPressed,
                        variant: variant,
                        size: size,
                        isLoading: isLoading,
                        icon: icon,
                        fullWidth: true,
                      ),
                    ),
                  ],
                )
              : CustomButton(
                  label: label,
                  onPressed: onPressed,
                  variant: variant,
                  size: size,
                  isLoading: isLoading,
                  icon: icon,
                  fullWidth: true,
                ),
        ),
      ),
    );
  }
}
