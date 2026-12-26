import 'package:material_ui/material_ui.dart';

import '../../../../../theme/mono_pulse_theme.dart';
import '../../../../../widgets/custom_text_field.dart';
import '../core/theme/app_colors.dart';

/// Color picker dialog with 3 methods: theme colors, color wheel, hex input.
class ColorPickerDialog extends StatefulWidget {
  const ColorPickerDialog({
    required this.sectionName,
    required this.initialColor,
    super.key,
  });

  final String sectionName;
  final Color initialColor;

  @override
  State<ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<ColorPickerDialog>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late Color _selectedColor;
  final _hexController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _selectedColor = widget.initialColor;
    _hexController.text = SectionColorPalette.colorToHex(widget.initialColor);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _hexController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(context),
          const SizedBox(height: MonoPulseSpacing.lg),
          _buildTabBar(context),
          const SizedBox(height: MonoPulseSpacing.lg),
          SizedBox(
            height: AppDimensions.colorPickerHeight,
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildThemeTab(context),
                _buildWheelTab(context),
                _buildHexTab(context),
              ],
            ),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          _buildActionButtons(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            'Pick Color for "${widget.sectionName}"',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: _selectedColor,
            shape: BoxShape.circle,
            border: Border.all(
              color: MonoPulseColors.black.withValues(alpha: 0.26),
              width: 2,
            ),
          ),
        ),
        const SizedBox(width: MonoPulseSpacing.sm),
        IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }

  Widget _buildTabBar(BuildContext context) {
    return TabBar(
      controller: _tabController,
      labelColor: Theme.of(context).colorScheme.primary,
      unselectedLabelColor: Theme.of(context).colorScheme.onSurfaceVariant,
      // The default side padding cuts the labels on a narrow phone.
      labelPadding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.xs),
      tabs: const [
        Tab(text: 'Theme'),
        Tab(text: 'Wheel'),
        Tab(text: 'Hex'),
      ],
    );
  }

  Widget _buildActionButtons(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        const SizedBox(width: MonoPulseSpacing.sm),
        ElevatedButton(
          onPressed: () {
            Navigator.pop(context, _selectedColor);
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: _selectedColor,
            foregroundColor: SectionColorPalette.getContrastingTextColor(
              _selectedColor,
            ),
          ),
          child: const Text('Apply'),
        ),
      ],
    );
  }

  Widget _buildThemeTab(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _buildThemeColorsGrid(context),
          const SizedBox(height: MonoPulseSpacing.lg),
          _buildSuggestedColorsGrid(context),
        ],
      ),
    );
  }

  Widget _buildThemeColorsGrid(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final color in SectionColorPalette.sectionColors)
          _buildColorCircle(context, color),
      ],
    );
  }

  Widget _buildSuggestedColorsGrid(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Suggested for ${widget.sectionName}:',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: MonoPulseSpacing.sm),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final color in SectionColorPalette.getSuggestedColors(
              widget.sectionName,
            ))
              _buildColorCircle(context, color),
          ],
        ),
      ],
    );
  }

  /// Names a color swatch for screen readers.
  Widget _named(Color color, Widget swatch) => Semantics(
    container: true,
    button: true,
    selected: _selectedColor == color,
    label: 'Color #${SectionColorPalette.colorToHex(color)}',
    child: swatch,
  );

  Widget _buildColorCircle(BuildContext context, Color color) {
    final swatch = GestureDetector(
      onTap: () {
        setState(() {
          _selectedColor = color;
          _hexController.text = SectionColorPalette.colorToHex(color);
        });
      },
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: _selectedColor == color
                ? Theme.of(context).colorScheme.primary
                : MonoPulseColors.transparent,
            width: 3,
          ),
        ),
        child: _selectedColor == color
            ? const Icon(Icons.check, color: MonoPulseColors.white, size: 20)
            : null,
      ),
    );
    return _named(color, swatch);
  }

  Widget _buildWheelTab(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _buildHueSlider(context),
          const SizedBox(height: MonoPulseSpacing.sm),
          _buildSaturationSlider(context),
          const SizedBox(height: MonoPulseSpacing.sm),
          _buildBrightnessSlider(context),
          const SizedBox(height: MonoPulseSpacing.lg),
          _buildPaletteGrid(context),
        ],
      ),
    );
  }

  /// One control for a screen reader: the name, the value and the slider.
  Widget _namedSlider(String name, Widget slider) => MergeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: Theme.of(context).textTheme.bodyMedium),
        slider,
      ],
    ),
  );

  Widget _buildHueSlider(BuildContext context) {
    return _namedSlider(
      'Hue',
      SliderTheme(
        data: const SliderThemeData(
          trackHeight: 24,
          thumbShape: RoundSliderThumbShape(enabledThumbRadius: 12),
          overlayShape: RoundSliderOverlayShape(overlayRadius: 16),
        ),
        child: Slider(
          semanticFormatterCallback: (value) =>
              '${(value * 360).round()} degrees',
          value: HSVColor.fromColor(_selectedColor).hue / 360,
          onChanged: (value) {
            setState(() {
              _selectedColor = HSVColor.fromAHSV(
                1,
                value * 360,
                1,
                1,
              ).toColor();
              _hexController.text = SectionColorPalette.colorToHex(
                _selectedColor,
              );
            });
          },
        ),
      ),
    );
  }

  Widget _buildSaturationSlider(BuildContext context) {
    return _namedSlider(
      'Saturation',
      SliderTheme(
        data: const SliderThemeData(
          trackHeight: 16,
          thumbShape: RoundSliderThumbShape(),
        ),
        child: Slider(
          semanticFormatterCallback: (value) => '${(value * 100).round()}%',
          value: HSVColor.fromColor(_selectedColor).saturation,
          onChanged: (value) {
            setState(() {
              final hsv = HSVColor.fromColor(_selectedColor);
              _selectedColor = HSVColor.fromAHSV(
                1,
                hsv.hue,
                value,
                hsv.value,
              ).toColor();
              _hexController.text = SectionColorPalette.colorToHex(
                _selectedColor,
              );
            });
          },
        ),
      ),
    );
  }

  Widget _buildBrightnessSlider(BuildContext context) {
    return _namedSlider(
      'Brightness',
      SliderTheme(
        data: const SliderThemeData(
          trackHeight: 16,
          thumbShape: RoundSliderThumbShape(),
        ),
        child: Slider(
          semanticFormatterCallback: (value) => '${(value * 100).round()}%',
          value: HSVColor.fromColor(_selectedColor).value,
          onChanged: (value) {
            setState(() {
              final hsv = HSVColor.fromColor(_selectedColor);
              _selectedColor = HSVColor.fromAHSV(
                1,
                hsv.hue,
                hsv.saturation,
                value,
              ).toColor();
              _hexController.text = SectionColorPalette.colorToHex(
                _selectedColor,
              );
            });
          },
        ),
      ),
    );
  }

  Widget _buildPaletteGrid(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (int i = 0; i < SectionColorPalette.sectionColors.length; i++)
          _named(
            SectionColorPalette.sectionColors[i],
            SizedBox(
              width: kMinInteractiveDimension,
              height: kMinInteractiveDimension,
              child: GestureDetector(
                onTap: () {
                  setState(() {
                    _selectedColor = SectionColorPalette.sectionColors[i];
                    _hexController.text = SectionColorPalette.colorToHex(
                      _selectedColor,
                    );
                  });
                },
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: SectionColorPalette.sectionColors[i],
                    shape: BoxShape.circle,
                    border: Border.all(
                      color:
                          _selectedColor == SectionColorPalette.sectionColors[i]
                          ? Theme.of(context).colorScheme.primary
                          : MonoPulseColors.transparent,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildHexTab(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _buildHexInput(context),
          const SizedBox(height: MonoPulseSpacing.lg),
          _buildHexPresets(context),
        ],
      ),
    );
  }

  Widget _buildHexInput(BuildContext context) {
    return CustomTextField(
      label: 'Hex Color Code',
      controller: _hexController,
      maxLength: 6,
      textCapitalization: TextCapitalization.characters,
      onChanged: (value) {
        if (value.length == 6) {
          final color = SectionColorPalette.hexToColor(value);
          if (color != null) {
            setState(() {
              _selectedColor = color;
            });
          }
        }
      },
      hint: '#RRGGBB',
      prefixText: '#',
      helperText: 'Enter 6-digit hex code (e.g., FF5733)',
    );
  }

  Widget _buildHexPresets(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: SectionColorPalette.hexPresets.entries.map((entry) {
        return _HexPresetChip(
          color: Color(entry.value),
          hex: entry.key,
          selected: _selectedColor == Color(entry.value),
          onTap: (hex, color) {
            setState(() {
              _selectedColor = color;
              _hexController.text = hex;
            });
          },
        );
      }).toList(),
    );
  }
}

class _HexPresetChip extends StatelessWidget {
  const _HexPresetChip({
    required this.color,
    required this.hex,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String hex;
  final bool selected;
  final void Function(String, Color) onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: () => onTap(hex, color),
        behavior: HitTestBehavior.opaque,
        // The chip stays as drawn; only the area that takes a tap grows.
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: MonoPulseSpacing.sm,
                vertical: MonoPulseSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(MonoPulseRadius.large),
                border: Border.all(
                  color: MonoPulseColors.black.withValues(alpha: 0.26),
                ),
              ),
              child: Text(
                hex,
                style: MonoPulseTypography.labelSmall.copyWith(
                  fontWeight: MonoPulseTypography.bold,
                  color: color.computeLuminance() > 0.5
                      ? MonoPulseColors.black
                      : MonoPulseColors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
