import 'package:material_ui/material_ui.dart';

/// Single floating action button with consistent styling.
///
/// Features:
/// - Standard 56x56px size
/// - Hero tag for smooth transitions
/// - MonoPulse theme colors
///
/// Usage:
/// ```dart
/// SingleFab(
///   icon: Icons.add,
///   onPressed: _createItem,
///   heroTag: 'items_fab',
/// )
/// ```
class SingleFab extends StatelessWidget {
  const SingleFab({
    required this.icon,
    required this.onPressed,
    super.key,
    this.tooltip,
    this.heroTag,
  });

  /// Icon to display.
  final IconData icon;

  /// Callback when button is pressed.
  final VoidCallback onPressed;

  /// Hero tag for animation (optional).
  final String? heroTag;

  /// Tooltip text (optional).
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton(
      heroTag: heroTag,
      onPressed: onPressed,
      tooltip: tooltip,
      child: Icon(icon, semanticLabel: tooltip),
    );
  }
}
