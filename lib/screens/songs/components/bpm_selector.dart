import 'package:material_ui/material_ui.dart';

import '../../../models/song.dart';
import '../../../theme/mono_pulse_theme.dart';
import '../../../widgets/custom_text_field.dart';
import '../../../widgets/stable_slot_text.dart';

/// A widget for entering BPM (Beats Per Minute) value.
///
/// This widget provides a text field specifically designed for
/// entering tempo values with numeric keyboard and validation.
class BpmSelector extends StatelessWidget {
  const BpmSelector({
    required this.controller,
    this.label,
    this.hintText,
    this.onChanged,
    super.key,
  });

  /// Controller for the BPM text field.
  final TextEditingController controller;

  /// Optional label displayed above the field.
  final String? label;

  /// Hint text shown when field is empty.
  final String? hintText;

  /// Callback when BPM value changes.
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return CustomTextField(
      label: label ?? 'BPM',
      controller: controller,
      hint: hintText,
      isDense: true,
      keyboardType: TextInputType.number,
      onChanged: onChanged,
    );
  }
}

/// A compact, column-aligned grid for the Original and Our key + BPM together.
/// Both rows share the same columns (note · accidental · BPM) so they line up as
/// a clear grid — used inside a single "Key & BPM" collapsible bubble.
class KeyBpmGrid extends StatelessWidget {
  const KeyBpmGrid({
    required this.originalBase,
    required this.originalModifier,
    required this.originalBpmController,
    required this.onOriginalKeyChanged,
    required this.ourBase,
    required this.ourModifier,
    required this.ourBpmController,
    required this.onOurKeyChanged,
    required this.capo,
    required this.onCapoChanged,
    super.key,
    this.keyBases = const ['', 'C', 'D', 'E', 'F', 'G', 'A', 'B'],
    // '#m' and 'bm' are required, not decorative: a single mutually-exclusive
    // modifier slot cannot express Abm / Bbm / C#m, so those keys either crashed
    // the dropdown or lost their accidental on round trip.
    this.keyModifiers = const ['', '#', 'b', 'm', '#m', 'bm'],
  });

  final String originalBase;
  final String originalModifier;
  final TextEditingController originalBpmController;
  final void Function(String base, String modifier) onOriginalKeyChanged;

  final String ourBase;
  final String ourModifier;
  final TextEditingController ourBpmController;
  final void Function(String base, String modifier) onOurKeyChanged;

  /// The fret the capo sits on; 0 without one.
  final int capo;
  final ValueChanged<int> onCapoChanged;

  final List<String> keyBases;
  final List<String> keyModifiers;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(
          context,
          'Original version',
          originalBase,
          originalModifier,
          originalBpmController,
          onOriginalKeyChanged,
        ),
        const SizedBox(height: MonoPulseSpacing.sm),
        _row(
          context,
          'Our version',
          ourBase,
          ourModifier,
          ourBpmController,
          onOurKeyChanged,
        ),
        const SizedBox(height: MonoPulseSpacing.sm),
        Row(
          children: [
            const Text('Capo', style: MonoPulseTypography.labelLarge),
            const Spacer(),
            IconButton(
              onPressed: capo > 0 ? () => onCapoChanged(capo - 1) : null,
              icon: const Icon(Icons.remove),
              tooltip: 'Capo down',
            ),
            StableSlotText(
              capo > 0 ? 'Fret $capo' : 'No capo',
              sample: 'No capo',
              style: MonoPulseTypography.labelLarge,
            ),
            IconButton(
              onPressed: capo < maxCapoFret
                  ? () => onCapoChanged(capo + 1)
                  : null,
              icon: const Icon(Icons.add),
              tooltip: 'Capo up',
            ),
          ],
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String base,
    String modifier,
    TextEditingController bpm,
    void Function(String, String) onKey,
  ) {
    return KeyBpmRow(
      label: label,
      base: base,
      modifier: modifier,
      bpmController: bpm,
      onKeyChanged: onKey,
      keyBases: keyBases,
      keyModifiers: keyModifiers,
    );
  }
}

/// One labelled row of the key grid: root · accidental/quality · BPM. Used
/// twice by [KeyBpmGrid] and alone by the per-gig override sheet (P1-4).
class KeyBpmRow extends StatelessWidget {
  const KeyBpmRow({
    required this.label,
    required this.base,
    required this.modifier,
    required this.bpmController,
    required this.onKeyChanged,
    super.key,
    this.keyBases = const ['', 'C', 'D', 'E', 'F', 'G', 'A', 'B'],
    this.keyModifiers = const ['', '#', 'b', 'm', '#m', 'bm'],
  });

  final String label;
  final String base;
  final String modifier;
  final TextEditingController bpmController;
  final void Function(String base, String modifier) onKeyChanged;
  final List<String> keyBases;
  final List<String> keyModifiers;

  @override
  Widget build(BuildContext context) {
    final bpm = bpmController;
    final onKey = onKeyChanged;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: MonoPulseTypography.labelMedium),
        const SizedBox(height: MonoPulseSpacing.xs),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Root', style: MonoPulseTypography.labelMedium),
                  const SizedBox(height: MonoPulseSpacing.xs),
                  _keyMiniDropdown(
                    context,
                    base,
                    keyBases,
                    (v) => onKey(v ?? '', modifier),
                  ),
                ],
              ),
            ),
            const SizedBox(width: MonoPulseSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Accidental / quality',
                    style: MonoPulseTypography.labelMedium,
                  ),
                  const SizedBox(height: MonoPulseSpacing.xs),
                  _keyMiniDropdown(
                    context,
                    modifier,
                    keyModifiers,
                    (v) => onKey(base, v ?? ''),
                  ),
                ],
              ),
            ),
            const SizedBox(width: MonoPulseSpacing.xs),
            Expanded(
              child: CustomTextField(
                label: 'BPM',
                controller: bpm,
                isDense: true,
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Shared compact note/accidental dropdown used by the key grid.
Widget _keyMiniDropdown(
  BuildContext context,
  String value,
  List<String> items,
  ValueChanged<String?> onChanged,
) {
  return Container(
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.sm),
    decoration: BoxDecoration(
      color: context.mp.surfaceRaised,
      borderRadius: BorderRadius.circular(MonoPulseRadius.small),
      border: Border.all(color: context.mp.borderDefault),
    ),
    child: DropdownButton<String>(
      // DropdownButton asserts that `value` matches exactly one item, so an
      // unexpected value is a crash, not a cosmetic glitch. Imports can deliver
      // anything, so fall back to unset rather than take the app down. null is
      // used rather than '' because a caller may pass an item list without it.
      value: items.contains(value) ? value : null,
      isExpanded: true,
      underline: const SizedBox(),
      dropdownColor: context.mp.surfaceRaised,
      borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
      iconEnabledColor: context.mp.textSecondary,
      items: items
          .map(
            (k) => DropdownMenuItem(
              value: k,
              child: Text(
                k.isEmpty ? '-' : k,
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textPrimary,
                ),
              ),
            ),
          )
          .toList(),
      onChanged: onChanged,
    ),
  );
}
