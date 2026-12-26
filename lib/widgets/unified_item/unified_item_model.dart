import 'package:material_ui/material_ui.dart';

import '../../theme/mono_pulse_theme.dart';

/// Base interface for all unified items (Song, Band, Setlist)
abstract class UnifiedItemModel {
  String get id;
  String get title;
  String? get subtitle;
  String? get description;
  List<String> get tags;
  DateTime get createdAt;
  DateTime? get updatedAt;

  // Common action callbacks
  VoidCallback? get onEdit;
  VoidCallback? get onDelete;
  VoidCallback? get onTap;

  // Custom trailing actions
  List<UnifiedItemAction> get customActions => [];
}

/// Base action interface
abstract class UnifiedItemAction {
  Widget build(BuildContext context);
}

/// Generic trailing icon action.
class IconAction implements UnifiedItemAction {
  IconAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
    this.semanticLabel,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon, size: 20, color: color, semanticLabel: semanticLabel),
      onPressed: onPressed,
      tooltip: tooltip,
    );
  }
}

/// 3-dots overflow menu of (label, icon, callback) entries.
class OverflowMenuAction implements UnifiedItemAction {
  OverflowMenuAction({
    required this.entries,
    this.semanticLabel,
    this.tooltip = 'More',
    this.destructiveLast = false,
  });

  final List<(String, IconData, VoidCallback)> entries;

  /// The last entry deletes something: a divider sets it apart.
  final bool destructiveLast;
  final String? semanticLabel;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      icon: Icon(Icons.more_vert, size: 20, semanticLabel: semanticLabel),
      tooltip: tooltip,
      onSelected: (i) => entries[i].$3(),
      itemBuilder: (context) => [
        for (var i = 0; i < entries.length; i++) ...[
          if (destructiveLast && i > 0 && i == entries.length - 1)
            const PopupMenuDivider(),
          PopupMenuItem<int>(
            value: i,
            child: Row(
              children: [
                Icon(entries[i].$2, size: 20),
                const SizedBox(width: MonoPulseSpacing.md),
                Expanded(
                  child: Text(entries[i].$1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
