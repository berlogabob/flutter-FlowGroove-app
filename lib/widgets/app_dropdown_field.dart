import 'package:material_ui/material_ui.dart';

import '../theme/mono_pulse_theme.dart';

/// Dropdown form field for the white-filled input (design system `input`).
///
/// The closed field is dark on white in both themes; the open list is the
/// theme's menu surface. `style` styles the list, so the selected value gets
/// its dark ink from `selectedItemBuilder`.
class AppDropdownField<T> extends StatelessWidget {
  const AppDropdownField({
    super.key,
    required this.items,
    required this.onChanged,
    this.initialValue,
    this.decoration,
    this.hint,
    this.isExpanded = false,
  });

  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final T? initialValue;
  final InputDecoration? decoration;
  final Widget? hint;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) {
    final ink = onChanged == null
        ? MonoPulseColors.textDisabled
        : MonoPulseColors.charcoal;
    return Theme(
      data: Theme.of(context)
          .copyWith(disabledColor: MonoPulseColors.textDisabled),
      child: DropdownButtonFormField<T>(
        initialValue: initialValue,
        items: items,
        onChanged: onChanged,
        decoration: decoration ?? const InputDecoration(),
        hint: hint,
        isExpanded: isExpanded,
        style: MonoPulseTypography.bodyLarge.copyWith(
          color: context.mp.textPrimary,
        ),
        selectedItemBuilder: (context) => [
          for (final item in items)
            DropdownMenuItem<T>(
              value: item.value,
              alignment: item.alignment,
              child: IconTheme.merge(
                data: IconThemeData(color: ink),
                child: DefaultTextStyle.merge(
                  style: MonoPulseTypography.bodyLarge.copyWith(color: ink),
                  child: item.child,
                ),
              ),
            ),
        ],
        dropdownColor: context.mp.surfaceRaised,
        borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
        iconEnabledColor: MonoPulseColors.charcoal,
        iconDisabledColor: MonoPulseColors.textDisabled,
      ),
    );
  }
}
