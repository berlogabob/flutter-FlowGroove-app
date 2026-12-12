import 'package:material_ui/material_ui.dart';

import '../../../theme/mono_pulse_theme.dart';
import '../../../widgets/custom_button.dart';

/// Batch actions for the songs picked in the Songs list (UX audit P3-11).
/// An action is left out when its callback is null.
class SongSelectionBar extends StatelessWidget {
  const SongSelectionBar({
    required this.count,
    required this.onDone,
    super.key,
    this.onAddToBand,
    this.onTag,
    this.onDelete,
  });

  final int count;
  final VoidCallback onDone;
  final VoidCallback? onAddToBand;
  final VoidCallback? onTag;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final none = count == 0;
    return Padding(
      padding: const EdgeInsets.only(
        left: MonoPulseSpacing.lg,
        right: MonoPulseSpacing.sm,
        bottom: MonoPulseSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                '$count selected',
                style: MonoPulseTypography.titleMedium.copyWith(
                  color: context.mp.textPrimary,
                ),
              ),
            ),
          ),
          if (onAddToBand != null)
            IconButton(
              tooltip: 'Add to band',
              icon: const Icon(Icons.group_add_outlined),
              onPressed: none ? null : onAddToBand,
            ),
          if (onTag != null)
            IconButton(
              tooltip: 'Add tags',
              icon: const Icon(Icons.label_outline),
              onPressed: none ? null : onTag,
            ),
          if (onDelete != null)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              color: MonoPulseColors.error,
              onPressed: none ? null : onDelete,
            ),
          CustomButton(
            label: 'Done',
            variant: ButtonVariant.text,
            size: ButtonSize.small,
            onPressed: onDone,
          ),
        ],
      ),
    );
  }
}
