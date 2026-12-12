import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/tuner_provider.dart';
import '../../theme/mono_pulse_theme.dart';
import '../section_header.dart';

class TunerSettingsSheet extends ConsumerWidget {
  const TunerSettingsSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(tunerProvider);
    final notifier = ref.read(tunerProvider.notifier);

    // Material, not a decorated Container: the SwitchListTiles paint ink on it (F92).
    return Material(
      color: context.mp.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(MonoPulseRadius.large),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                MonoPulseSpacing.xl,
                MonoPulseSpacing.lg,
                MonoPulseSpacing.md,
                0,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Tuner Settings',
                      style: MonoPulseTypography.titleMedium.copyWith(
                        color: context.mp.textHighEmphasis,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    color: context.mp.textSecondary,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  MonoPulseSpacing.xl,
                  MonoPulseSpacing.md,
                  MonoPulseSpacing.xl,
                  MonoPulseSpacing.xxl,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (state.selectedInstrument != null) ...[
                      const _SectionLabel('Current Preset'),
                      const SizedBox(height: MonoPulseSpacing.sm),
                      _PresetSummary(
                        instrument: state.selectedInstrument!.name,
                        tuning: state.selectedTuning?.name ?? 'Chromatic',
                      ),
                      const SizedBox(height: MonoPulseSpacing.xl),
                    ],
                    _SettingSlider(
                      label: 'A4 Reference',
                      valueLabel: '${state.referenceA4.round()} Hz',
                      value: state.referenceA4,
                      min: 415,
                      max: 466,
                      divisions: 51,
                      onChanged: notifier.setReferenceA4,
                    ),
                    _SettingSlider(
                      label: 'In-Tune Tolerance',
                      valueLabel: '±${state.centsTolerance} cents',
                      value: state.centsTolerance.toDouble(),
                      min: 1,
                      max: 20,
                      divisions: 19,
                      onChanged: notifier.setCentsTolerance,
                    ),
                    _SettingSlider(
                      label: 'Input Sensitivity',
                      valueLabel: '${state.sensitivity.round()}%',
                      value: state.sensitivity,
                      min: 0,
                      max: 100,
                      divisions: 20,
                      onChanged: notifier.setSensitivity,
                    ),
                    const _SectionLabel('Transposition'),
                    const SizedBox(height: MonoPulseSpacing.sm),
                    _TranspositionSelector(
                      value: state.transpositionSemitones,
                      onChanged: notifier.setTransposition,
                    ),
                    const SizedBox(height: MonoPulseSpacing.xs),
                    Text(
                      'Show detected notes as written pitch for transposing instruments.',
                      style: MonoPulseTypography.bodySmall.copyWith(
                        color: context.mp.textTertiary,
                      ),
                    ),
                    const SizedBox(height: MonoPulseSpacing.lg),
                    _SettingSwitch(
                      title: 'Haptic Feedback',
                      subtitle:
                          'Confirm when the note becomes stable and in tune',
                      value: state.hapticEnabled,
                      onChanged: (_) => notifier.toggleHapticFeedback(),
                    ),
                    _SettingSwitch(
                      title: 'Stage Mode',
                      subtitle: 'Show a simplified full-screen tuning display',
                      value: state.stageModeEnabled,
                      onChanged: (_) => notifier.toggleStageModeEnabled(),
                    ),
                    const SizedBox(height: MonoPulseSpacing.lg),
                    Divider(color: context.mp.borderSubtle),
                    const SizedBox(height: MonoPulseSpacing.md),
                    Text(
                      'Microphone privacy',
                      style: MonoPulseTypography.labelMedium.copyWith(
                        color: context.mp.textSecondary,
                      ),
                    ),
                    const SizedBox(height: MonoPulseSpacing.sm),
                    Text(
                      'Pitch detection runs locally. Raw microphone audio is never stored or sent to FlowGroove servers.',
                      style: MonoPulseTypography.bodySmall.copyWith(
                        color: context.mp.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => SectionHeader(
    text,
    style: SectionHeaderStyle.label,
    padding: EdgeInsets.zero,
  );
}

class _PresetSummary extends StatelessWidget {
  const _PresetSummary({required this.instrument, required this.tuning});

  final String instrument;
  final String tuning;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(MonoPulseSpacing.md),
      decoration: BoxDecoration(
        color: context.mp.surfaceRaised,
        borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
        border: Border.all(color: context.mp.borderSubtle),
      ),
      child: Text(
        '$instrument · $tuning',
        style: MonoPulseTypography.bodyMedium.copyWith(
          color: context.mp.textHighEmphasis,
        ),
      ),
    );
  }
}

class _TranspositionSelector extends StatelessWidget {
  const _TranspositionSelector({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  // Standard transposing instruments: written C sounds a concert pitch this
  // many semitones LOWER, so displayed names shift UP by the same amount.
  static const _options = <(String, int)>[
    ('C', 0), // concert pitch
    ('Bb', 2), // trumpet, clarinet, tenor/soprano sax
    ('F', 7), // french horn, english horn
    ('Eb', 9), // alto/baritone sax
  ];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final (label, semitones) in _options) ...[
          Expanded(
            child: _TranspositionChip(
              label: label,
              selected: value == semitones,
              onTap: () => onChanged(semitones),
            ),
          ),
          if (semitones != _options.last.$2)
            const SizedBox(width: MonoPulseSpacing.sm),
        ],
      ],
    );
  }
}

class _TranspositionChip extends StatelessWidget {
  const _TranspositionChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.sm),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? MonoPulseColors.stone : context.mp.surfaceRaised,
          borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
          border: Border.all(
            color: selected ? context.mp.borderStrong : context.mp.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: MonoPulseTypography.bodyMedium.copyWith(
            color: selected
                ? MonoPulseColors.charcoal
                : context.mp.textSecondary,
            fontWeight: MonoPulseTypography.medium,
          ),
        ),
      ),
    );
  }
}

class _SettingSlider extends StatelessWidget {
  const _SettingSlider({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MonoPulseSpacing.lg),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(child: _SectionLabel(label)),
              Text(
                valueLabel,
                style: MonoPulseTypography.bodyMedium.copyWith(
                  color: context.mp.textHighEmphasis,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            activeColor: MonoPulseColors.accentOrange,
            inactiveColor: context.mp.borderSubtle,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _SettingSwitch extends StatelessWidget {
  const _SettingSwitch({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        title,
        style: MonoPulseTypography.labelMedium.copyWith(
          color: context.mp.textSecondary,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: MonoPulseTypography.bodySmall.copyWith(
          color: context.mp.textTertiary,
        ),
      ),
      value: value,
      onChanged: onChanged,
    );
  }
}
