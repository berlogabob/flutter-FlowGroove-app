import 'package:material_ui/material_ui.dart';

import '../../theme/mono_pulse_theme.dart';

/// Sort options for unified lists
enum SortOption {
  manual('Manual order'),
  alphabetical('Alphabetical'),
  dateAdded('Date Added'),
  dateModified('Date Modified');

  const SortOption(this.label);
  final String label;
}

/// Filter and sort widget for unified item lists
class UnifiedFilterSortWidget extends StatefulWidget {
  const UnifiedFilterSortWidget({
    required this.currentSort,
    required this.onSortChanged,
    required this.onFilterChanged,
    super.key,
    this.filterText,
    this.hintText = 'Search...',
  });

  final SortOption currentSort;
  final ValueChanged<SortOption?> onSortChanged;
  final String? filterText;
  final ValueChanged<String?> onFilterChanged;
  final String hintText;

  @override
  State<UnifiedFilterSortWidget> createState() =>
      _UnifiedFilterSortWidgetState();
}

class _UnifiedFilterSortWidgetState extends State<UnifiedFilterSortWidget> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.filterText);
  }

  @override
  void didUpdateWidget(UnifiedFilterSortWidget old) {
    super.didUpdateWidget(old);
    // Cleared from outside ("Clear All Filters"): the box must follow.
    final text = widget.filterText ?? '';
    if (widget.filterText != old.filterText && text != _controller.text) {
      _controller.text = text;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // With large text the sort control leaves the search field no room beside it.
    final stacked = MediaQuery.textScalerOf(context).scale(1) > 1.5;
    return Flex(
      direction: stacked ? Axis.vertical : Axis.horizontal,
      mainAxisSize: stacked ? MainAxisSize.min : MainAxisSize.max,
      crossAxisAlignment: stacked
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.center,
      children: [
        // Filter input
        Flexible(
          flex: stacked ? 0 : 1,
          fit: FlexFit.tight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(MonoPulseRadius.small),
              border: Border.all(
                color: Theme.of(context).colorScheme.outline,
                width: 0.5,
              ),
            ),
            child: Semantics(
              label: widget.hintText,
              child: Semantics(
                label: widget.hintText == 'Search bands...'
                    ? 'Search bands'
                    : null,
                child: Semantics(
                  label: widget.hintText,
                  child: TextField(
                    decoration: InputDecoration(
                      hintText: widget.hintText,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: MonoPulseSpacing.lg,
                        vertical: MonoPulseSpacing.sm,
                      ),
                    ),
                    controller: _controller,
                    onChanged: widget.onFilterChanged,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox.square(dimension: MonoPulseSpacing.sm),

        // Sort dropdown
        Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(MonoPulseRadius.small),
            border: Border.all(
              color: Theme.of(context).colorScheme.outline,
              width: 0.5,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.sm),
          child: DropdownButton<SortOption>(
            value: widget.currentSort,
            onChanged: widget.onSortChanged,
            dropdownColor: context.mp.surfaceRaised,
            borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
            items: SortOption.values.map((option) {
              return DropdownMenuItem<SortOption>(
                value: option,
                child: Text(
                  option.label,
                  style: const TextStyle(
                    fontFamily: MonoPulseTypography.fontFamilyControl,
                  ),
                ),
              );
            }).toList(),
            underline: Container(),
            icon: Icon(Icons.sort, size: 20, color: context.mp.textSecondary),
          ),
        ),
      ],
    );
  }
}
