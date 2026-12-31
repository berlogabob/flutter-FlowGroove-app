import 'package:material_ui/material_ui.dart';

import '../../../../../models/section.dart';
import '../../../../../theme/mono_pulse_theme.dart';
import '../../../../../utils/snackbar.dart' show showGlobalSnackBar;
import '../../../../../widgets/custom_button.dart';
import '../../../../../widgets/custom_text_field.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/section_color_manager.dart';
import 'color_picker_dialog.dart';

/// Bottom sheet dialog for selecting or creating a section with 2 tabs:
/// - Parts: Section type matrix
/// - Colors: Color assignment matrix
class SectionPicker extends StatefulWidget {
  const SectionPicker({required this.onSectionSelected, super.key});
  final void Function(String) onSectionSelected;

  @override
  State<SectionPicker> createState() => _SectionPickerState();
}

class _SectionPickerState extends State<SectionPicker>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _customController = TextEditingController();
  final _colorManager = SectionColorManager();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    _customController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Container(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Add Section',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close, size: 28),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: MonoPulseSpacing.xl),
            _buildTabBar(context),
            const SizedBox(height: MonoPulseSpacing.xl),
            SizedBox(
              height: AppDimensions.pickerTabHeight,
              child: TabBarView(
                controller: _tabController,
                children: [_buildPartsTab(context), _buildColorsTab(context)],
              ),
            ),
            const SizedBox(height: MonoPulseSpacing.xl),
            Divider(
              color: Theme.of(context).colorScheme.outline
                  .withValues(alpha: 0.3),
              thickness: 1.5,
            ),
            const SizedBox(height: MonoPulseSpacing.lg),
            Text(
              'Or create custom:',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            _buildCustomInputRow(context),
            const SizedBox(height: MonoPulseSpacing.sm),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(MonoPulseRadius.large),
      ),
      child: TabBar(
        controller: _tabController,
        labelColor: Theme.of(context).colorScheme.onSurface,
        unselectedLabelColor: Theme.of(context).colorScheme.onSurfaceVariant,
        indicator: BoxDecoration(
          // Same selected-pill treatment as role_picker_widget.dart: a low-alpha
          // orange tint keeps contrast with onSurface label text in both themes.
          // The previous grey 300 was near-invisible against the
          // near-white label color in the app's default dark theme.
          color: MonoPulseColors.accentOrange10,
          borderRadius: BorderRadius.circular(MonoPulseRadius.large),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        labelStyle: MonoPulseTypography.labelLarge.copyWith(
          fontWeight: MonoPulseTypography.semibold,
        ),
        tabs: const [
          Tab(icon: Icon(Icons.grid_view, size: 24), text: 'Parts'),
          Tab(icon: Icon(Icons.palette, size: 24), text: 'Colors'),
        ],
      ),
    );
  }

  Widget _buildCustomInputRow(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _customController,
            decoration: const InputDecoration(
              hintText: 'Custom name',
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(
                horizontal: MonoPulseSpacing.lg,
                vertical: MonoPulseSpacing.md,
              ),
            ),
            onSubmitted: (value) {
              if (value.trim().isNotEmpty) {
                widget.onSectionSelected(value.trim());
              }
            },
          ).namedByHint,
        ),
        const SizedBox(width: MonoPulseSpacing.md),
        CustomButton(
          onPressed: () {
            if (_customController.text.trim().isNotEmpty) {
              widget.onSectionSelected(_customController.text.trim());
            }
          },
          label: 'Add',
        ),
      ],
    );
  }

  Widget _buildPartsTab(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.all(MonoPulseSpacing.xs),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: AppDimensions.gridSpacing,
        mainAxisSpacing: AppDimensions.gridSpacing,
      ),
      itemCount: Section.templates.length,
      itemBuilder: (context, index) {
        final template = Section.templates[index];
        return _buildSectionButton(context, template, null, keySuffix: 'parts');
      },
    );
  }

  Widget _buildColorsTab(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.all(MonoPulseSpacing.xs),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: AppDimensions.gridSpacing,
        mainAxisSpacing: AppDimensions.gridSpacing,
      ),
      itemCount: Section.templates.length,
      itemBuilder: (context, index) {
        final template = Section.templates[index];
        final color = _colorManager.getColorForName(template);
        return _buildSectionButton(
          context,
          template,
          color,
          keySuffix: 'colors',
        );
      },
    );
  }

  Widget _buildSectionButton(
    BuildContext context,
    String template,
    Color? color, {
    required String keySuffix,
  }) {
    return GestureDetector(
      key: Key('section_picker_${keySuffix}_$template'),
      onTap: () {
        if (color != null) {
          _showColorPicker(context, template, color);
        } else {
          // Just notify parent, don't pop - parent will handle closing
          widget.onSectionSelected(template);
        }
      },
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color ?? Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(AppDimensions.cardBorderRadius),
          border: Border.all(
            color: color != null
                ? MonoPulseColors.white.withValues(alpha: 0.5)
                : Theme.of(context).colorScheme.outline.withValues(alpha: 0.3),
            width: 1.5,
          ),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: MonoPulseSpacing.sm,
              vertical: MonoPulseSpacing.md,
            ),
            // One line, scaled down: long names ("Instrumental", "Pre-Chorus")
            // used to break mid-word in the 3-column grid.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                template,
                maxLines: 1,
                textAlign: TextAlign.center,
                style: MonoPulseTypography.labelLarge.copyWith(
                  fontWeight: FontWeight.w700,
                  color: color != null
                      ? SectionColorPalette.getContrastingTextColor(color)
                      : Theme.of(context).colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showColorPicker(
    BuildContext context,
    String sectionName,
    Color currentColor,
  ) async {
    final newColor = await showDialog<Color>(
      context: context,
      builder: (context) => Dialog(
        child: ColorPickerDialog(
          sectionName: sectionName,
          initialColor: currentColor,
        ),
      ),
    );
    if (newColor == null) return;

    final saved = await _colorManager.setColorForName(sectionName, newColor);
    if (mounted) setState(() {});
    // Root messenger: the picker dialog is still open and would cover a local one.
    showGlobalSnackBar(
      saved
          ? 'Color for "$sectionName" updated'
          : 'Could not save the color for "$sectionName"',
      error: !saved,
      backgroundColor: saved ? newColor : null,
      duration: const Duration(seconds: 2),
    );
  }
}
