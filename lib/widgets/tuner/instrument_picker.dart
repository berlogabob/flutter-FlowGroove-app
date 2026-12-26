import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/instrument.dart';
import '../../models/tuner_preset.dart';
import '../../providers/permissions_provider.dart';
import '../../providers/tuner_provider.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../app_sheet.dart';
import '../confirmation_dialog.dart';

/// Instrument Picker - Bottom sheet for selecting instrument and tuning.
///
/// Shows a list of available instruments with their icon and origin.
/// Tapping an instrument expands to show its available tunings.
class InstrumentPicker extends ConsumerWidget implements SheetWithClose {
  const InstrumentPicker({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(tunerProvider);
    final notifier = ref.read(tunerProvider.notifier);

    // Material, not a decorated Container: the ListTiles paint ink on it (F92).
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.only(
                left: MonoPulseSpacing.xl,
                right: MonoPulseSpacing.xl,
                bottom: MonoPulseSpacing.md,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Select Instrument',
                    style: MonoPulseTypography.headlineSmall.copyWith(
                      color: context.mp.textHighEmphasis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close, size: 24),
                    color: context.mp.textSecondary,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            Divider(height: 1, color: context.mp.borderSubtle),

            // Instrument list
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(
                  vertical: MonoPulseSpacing.sm,
                ),
                itemCount: state.instruments.length,
                itemBuilder: (context, index) {
                  final instrument = state.instruments[index];
                  final isSelected =
                      state.selectedInstrument?.id == instrument.id;

                  return _InstrumentTile(
                    instrument: instrument,
                    tunings: isSelected
                        ? state.availableTunings
                        : instrument.tunings,
                    isSelected: isSelected,
                    isExpanded: isSelected,
                    selectedTuningId: state.selectedTuning?.id,
                    // A member who may only view gets no delete on band ones.
                    deletableIds: {
                      for (final t in state.customTunings)
                        if (switch (notifier.presetBandId(t.id)) {
                          final bandId? => ref.watch(
                            canEditBandProvider(bandId),
                          ),
                          null => true,
                        })
                          t.id,
                    },
                    onDelete: (tuning) => _delete(
                      context,
                      notifier,
                      tuning,
                      scope: state.customTuningScopes[tuning.id],
                    ),
                    onTap: () {
                      HapticFeedback.mediumImpact();
                      notifier.selectInstrument(instrument);
                    },
                    onTuningSelected: (tuning) {
                      HapticFeedback.lightImpact();
                      notifier.selectTuning(tuning);
                      Navigator.of(context).pop();
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _delete(
  BuildContext context,
  TunerNotifier notifier,
  Tuning tuning, {
  TunerPresetScope? scope,
}) async {
  final confirmed = await ConfirmationDialog.showDeleteDialog(
    context,
    title: 'Delete tuning',
    message: scope == TunerPresetScope.band
        ? 'Delete "${tuning.name}" for the whole band?'
        : 'Delete "${tuning.name}"?',
  );
  if (!confirmed) return;
  try {
    await notifier.removeCustomTuning(tuning.id);
  } catch (error) {
    debugPrint('Unable to delete a tuner preset: $error');
    // A snackbar would show behind the sheet, so the sheet closes first.
    if (context.mounted) Navigator.of(context).pop();
    showGlobalSnackBar('The tuning could not be deleted.', error: true);
  }
}

class _InstrumentTile extends StatelessWidget {
  const _InstrumentTile({
    required this.instrument,
    required this.tunings,
    required this.isSelected,
    required this.isExpanded,
    required this.onTap,
    required this.onTuningSelected,
    required this.selectedTuningId,
    required this.deletableIds,
    required this.onDelete,
  });
  final Instrument instrument;
  final List<Tuning> tunings;
  final bool isSelected;
  final bool isExpanded;
  final VoidCallback onTap;
  final void Function(Tuning) onTuningSelected;
  final String? selectedTuningId;
  final Set<String> deletableIds;
  final void Function(Tuning) onDelete;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Instrument row
        ListTile(
          selected: isSelected,
          selectedTileColor: MonoPulseColors.stone,
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: isSelected
                  ? MonoPulseColors.stone
                  : context.mp.surfaceRaised,
              borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
            ),
            child: Icon(
              _iconDataFromString(icon: instrument.icon),
              color: isSelected
                  ? MonoPulseColors.charcoal
                  : context.mp.textSecondary,
              size: 22,
            ),
          ),
          title: Text(
            instrument.name,
            style: MonoPulseTypography.bodyLarge.copyWith(
              color: isSelected
                  ? MonoPulseColors.charcoal
                  : context.mp.textHighEmphasis,
              fontWeight: MonoPulseTypography.semibold,
            ),
          ),
          subtitle: Text(
            instrument.subtitle,
            style: MonoPulseTypography.bodySmall.copyWith(
              color: isSelected
                  ? MonoPulseColors.charcoal
                  : context.mp.textTertiary,
            ),
          ),
          trailing: Icon(
            isExpanded ? Icons.expand_less : Icons.expand_more,
            color: isSelected
                ? MonoPulseColors.charcoal
                : context.mp.textTertiary,
            size: 20,
          ),
          onTap: onTap,
        ),

        // Expanded tunings
        if (isExpanded)
          AnimatedSize(
            duration: MonoPulseAnimation.durationMedium,
            curve: MonoPulseAnimation.curveCustom,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: tunings
                  .map(
                    (tuning) => Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: MonoPulseSpacing.xxxl,
                        vertical: MonoPulseSpacing.xs,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _TuningChip(
                              tuning: tuning,
                              selected: tuning.id == selectedTuningId,
                              onTap: () => onTuningSelected(tuning),
                            ),
                          ),
                          if (deletableIds.contains(tuning.id))
                            IconButton(
                              tooltip: 'Delete ${tuning.name}',
                              icon: const Icon(Icons.delete_outline),
                              color: context.mp.textTertiary,
                              onPressed: () => onDelete(tuning),
                            ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
      ],
    );
  }

  IconData _iconDataFromString({required String icon}) {
    switch (icon.toLowerCase()) {
      case 'music_note':
        return Icons.music_note_outlined;
      case 'star':
        return Icons.star_outline;
      case 'ac_unit':
        return Icons.ac_unit;
      case 'wb_sunny':
        return Icons.wb_sunny_outlined;
      case 'auto_awesome':
        return Icons.auto_awesome;
      case 'mic':
        return Icons.mic_none;
      case 'graphic_eq':
        return Icons.graphic_eq;
      default:
        return Icons.piano_outlined;
    }
  }
}

class _TuningChip extends StatelessWidget {
  const _TuningChip({
    required this.tuning,
    required this.selected,
    required this.onTap,
  });
  final Tuning tuning;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: MonoPulseSpacing.lg,
            vertical: MonoPulseSpacing.md,
          ),
          decoration: BoxDecoration(
            color: context.mp.surfaceRaised,
            borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
            border: Border.all(color: context.mp.borderSubtle),
          ),
          child: Row(
            children: [
              Icon(
                Icons.tune_outlined,
                color: context.mp.textTertiary,
                size: 18,
              ),
              const SizedBox(width: MonoPulseSpacing.md),
              Expanded(
                child: Text(
                  tuning.name,
                  style: MonoPulseTypography.bodyMedium.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: MonoPulseSpacing.sm),
              // Leave enough room for tuning names beside the notes.
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * 0.4,
                  ),
                  child: Text(
                    tuning.notes.join(' · '),
                    textAlign: TextAlign.end,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: MonoPulseTypography.labelSmall.copyWith(
                      color: context.mp.textTertiary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
