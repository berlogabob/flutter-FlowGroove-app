import 'package:material_ui/material_ui.dart';

import '../theme/mono_pulse_theme.dart';
import 'custom_button.dart';

/// A confirmation dialog widget.
///
/// This widget provides a consistent confirmation dialog for destructive
/// actions like deletions or irreversible operations.
class ConfirmationDialog extends StatelessWidget {
  const ConfirmationDialog({
    required this.title,
    required this.message,
    this.confirmLabel = 'Confirm',
    this.cancelLabel = 'Cancel',
    this.icon,
    this.isDestructive = true,
    super.key,
  });

  /// The title of the dialog.
  final String title;

  /// The message explaining what will be confirmed.
  final String message;

  /// The label for the confirm button.
  final String confirmLabel;

  /// The label for the cancel button; none for a message with one button.
  final String? cancelLabel;

  /// The icon to display in the dialog.
  final IconData? icon;

  /// Whether the action is destructive (e.g., delete).
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      backgroundColor: context.mp.surface,
      icon: Icon(
        icon ?? (isDestructive ? Icons.warning_amber : Icons.info_outline),
        color: isDestructive
            ? MonoPulseColors.error
            : MonoPulseColors.accentOrange,
        size: 48,
      ),
      title: Text(
        title,
        textAlign: TextAlign.center,
        style: TextStyle(color: context.mp.textPrimary),
      ),
      content: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(color: context.mp.textSecondary),
      ),
      actions: [
        if (cancelLabel case final label?)
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: context.mp.textSecondary,
            ),
            onPressed: () => Navigator.pop(context, false),
            child: Text(label),
          ),
        CustomButton(
          onPressed: () => Navigator.pop(context, true),
          label: confirmLabel,
          variant: isDestructive ? ButtonVariant.danger : ButtonVariant.primary,
        ),
      ],
    );
  }

  /// Show a delete confirmation dialog.
  static Future<bool> showDeleteDialog(
    BuildContext context, {
    String title = 'Delete Item',
    String message = 'Are you sure you want to delete this item?',
    String confirmLabel = 'Delete',
    String cancelLabel = 'Cancel',
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => ConfirmationDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
      ),
    ).then((value) => value ?? false);
  }

  /// Show a generic confirmation dialog.
  static Future<bool> showConfirmDialog(
    BuildContext context, {
    required String title,
    required String message,
    String confirmLabel = 'Confirm',
    String? cancelLabel = 'Cancel',
    IconData? icon,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => ConfirmationDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        isDestructive: false,
        icon: icon,
      ),
    ).then((value) => value ?? false);
  }
}
