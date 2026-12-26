import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../services/connectivity_service.dart';
import '../services/save_state.dart';
import '../theme/mono_pulse_theme.dart';
import '../utils/snackbar.dart';
import 'app_badge.dart';
import 'error_banner.dart';

/// Offline Indicator Widget - Shows connectivity status
///
/// Three variants:
/// - banner: Full-width banner at top (shows when offline, while a change is
///   on this phone only, and when one was refused: see [Saves])
/// - chip: Small chip indicator (only shows when offline)
/// - minimal: Icon-only indicator (only shows when offline)
class OfflineIndicator extends ConsumerWidget {
  const OfflineIndicator.banner({super.key})
    : variant = OfflineIndicatorVariant.banner;

  const OfflineIndicator.chip({super.key})
    : variant = OfflineIndicatorVariant.chip;

  const OfflineIndicator.minimal({super.key})
    : variant = OfflineIndicatorVariant.minimal;
  final OfflineIndicatorVariant variant;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOffline = ref.watch(offlineProvider);

    if (variant == OfflineIndicatorVariant.banner) {
      final saves = ref.watch(savesProvider);
      if (saves.unsaved.isNotEmpty) return _UnsavedBar(saves.unsaved);
      if (saves.waiting.isNotEmpty) {
        return _buildBanner(
          context,
          icon: Icons.cloud_upload_outlined,
          text: 'Saved on this phone, not synced yet',
        );
      }
    }

    // Don't show anything when online
    if (!isOffline) {
      return const SizedBox.shrink();
    }

    switch (variant) {
      case OfflineIndicatorVariant.banner:
        return _buildBanner(context);
      case OfflineIndicatorVariant.chip:
        return _buildChip(context);
      case OfflineIndicatorVariant.minimal:
        return _buildMinimal(context);
    }
  }

  Widget _buildBanner(
    BuildContext context, {
    IconData icon = Icons.wifi_off,
    String text = 'Offline - Some features may be limited',
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(MonoPulseSpacing.sm),
      decoration: BoxDecoration(
        color: MonoPulseColors.accentOrange10,
        border: Border.all(color: MonoPulseColors.accentOrange),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: MonoPulseColors.accentOrange, size: 20),
          const SizedBox(width: MonoPulseSpacing.sm),
          Flexible(
            child: Text(
              text,
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChip(BuildContext context) {
    return const AppBadge(
      label: 'Offline',
      icon: Icons.wifi_off,
      outlined: true,
    );
  }

  Widget _buildMinimal(BuildContext context) {
    return const Icon(
      Icons.wifi_off,
      color: MonoPulseColors.accentOrange,
      size: 20,
    );
  }
}

enum OfflineIndicatorVariant { banner, chip, minimal }

/// The texts the server refused, one at a time: copy it, try again or delete.
class _UnsavedBar extends ConsumerStatefulWidget {
  const _UnsavedBar(this.items);

  final List<UnsavedText> items;

  @override
  ConsumerState<_UnsavedBar> createState() => _UnsavedBarState();
}

class _UnsavedBarState extends ConsumerState<_UnsavedBar> {
  bool _retrying = false;

  Future<void> _copy(UnsavedText item) async {
    await Clipboard.setData(ClipboardData(text: item.text));
    if (mounted) showAppSnackBar(context, 'Copied');
  }

  Future<void> _retry(UnsavedText item) async {
    setState(() => _retrying = true);
    await ref.read(savesProvider.notifier).retry(item);
    if (mounted) setState(() => _retrying = false);
  }

  Future<void> _delete(UnsavedText item) async {
    final saves = ref.read(savesProvider.notifier);
    showAppSnackBar(
      context,
      'Unsaved text deleted',
      actionLabel: 'Undo',
      onAction: () => saves.restore(item),
    );
    await saves.remove(item);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.items.first;
    final more = widget.items.length - 1;
    final canRetry = ref.read(savesProvider.notifier).canRetry(item);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: MonoPulseSpacing.md,
        vertical: MonoPulseSpacing.xs,
      ),
      color: MonoPulseColors.error10,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ErrorBanner(
            message: 'Not saved: ${item.what}${more > 0 ? ' (+$more)' : ''}',
            style: ErrorBannerStyle.inline,
          ),
          Wrap(
            children: [
              TextButton(
                onPressed: () => _copy(item),
                child: const Text('Copy'),
              ),
              if (canRetry)
                TextButton(
                  onPressed: _retrying ? null : () => _retry(item),
                  child: const Text('Try again'),
                ),
              TextButton(
                onPressed: _retrying ? null : () => _delete(item),
                child: const Text('Delete'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
