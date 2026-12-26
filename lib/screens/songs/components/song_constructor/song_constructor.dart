import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../models/section.dart';
import '../../../../theme/mono_pulse_theme.dart';
import '../../../../utils/snackbar.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/custom_button.dart';
import 'widgets/edit_section_dialog.dart';
import 'widgets/pill_view.dart';
import 'widgets/section_card.dart';
import 'widgets/section_picker.dart';

/// Main widget for the Song Structure Constructor.
/// Supports collapsed (pill visualization) and expanded (vertical list) states.
class SongConstructor extends StatefulWidget {
  const SongConstructor({
    super.key,
    this.initialSections,
    this.onChange,
    this.embedded = false,
  });

  /// Callback when the structure changes.
  final void Function(List<Section>)? onChange;

  /// Initial sections (optional).
  final List<Section>? initialSections;

  /// When true, render only the editable section list (no own header/pill), for
  /// embedding inside a [CollapsibleSection] that provides the header + preview.
  final bool embedded;

  @override
  State<SongConstructor> createState() => _SongConstructorState();
}

class _SongConstructorState extends State<SongConstructor> {
  late List<Section> _sections;
  bool _expanded = false;
  final _uuid = const Uuid();
  final _random = math.Random();

  @override
  void initState() {
    super.initState();
    _sections = List<Section>.from(widget.initialSections ?? const []);
  }

  @override
  void didUpdateWidget(SongConstructor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The host form loads the song's sections one frame after first build
    // (provider init is deferred to a post-frame callback). Adopt the incoming
    // sections when they actually change, so previously-saved song maps are not
    // stuck on the empty snapshot captured in initState. Section equality is by
    // id, so in-progress content edits (rename/duration/colour) won't clobber.
    final incoming = widget.initialSections ?? const <Section>[];
    final previous = oldWidget.initialSections ?? const <Section>[];
    if (!listEquals(previous, incoming) && !listEquals(_sections, incoming)) {
      setState(() {
        _sections = List<Section>.from(incoming);
      });
    }
  }

  void _notifyChange() {
    widget.onChange?.call(_sections);
  }

  void _toggleExpanded() {
    setState(() {
      _expanded = !_expanded;
    });
  }

  void _showSectionPicker() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Container(
          padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
          child: SectionPicker(
            onSectionSelected: (name) {
              setState(() {
                // Create new list instead of mutating
                _sections = [
                  ..._sections,
                  Section(id: _uuid.v4(), name: name, duration: 2),
                ];
              });
              _notifyChange();
              Navigator.pop(dialogContext);
            },
          ),
        ),
      ),
    );
  }

  Future<void> _editSection(Section section) async {
    final result = await showAppSheet<Map<String, dynamic>>(
      context: context,
      builder: (context) => EditSectionDialog(section: section),
    );

    if (result != null && mounted) {
      setState(() {
        // Use indexWhere with ID comparison for reliable lookup
        final index = _sections.indexWhere((s) => s.id == section.id);
        if (index != -1) {
          _sections[index] = section.copyWith(
            name: result['name'] as String?,
            notes: result['notes'] as String?,
            duration: result['duration'] as int?,
            chordChart: result['chordChart'] as String?,
          );
        }
      });
      _notifyChange();
    }
  }

  void _deleteSection(Section section) {
    // ponytail: single-level undo via snackbar; editor undo stack only if beta asks
    final index = _sections.indexWhere((s) => s.id == section.id);
    if (index == -1) return;

    final deletedSection = _sections[index];
    setState(() {
      _sections = _sections.where((s) => s.id != section.id).toList();
    });
    _notifyChange();

    // Show snackbar with undo action
    showAppSnackBar(
      context,
      'Section "${deletedSection.name}" deleted',
      actionLabel: 'Undo',
      analyticsAction: 'section_delete',
      onAction: () {
        setState(() {
          _sections.insert(index, deletedSection);
        });
        _notifyChange();
      },
    );
  }

  void _autoGenerate() {
    const templates = Section.templates;
    final sectionCount = _random.nextInt(5) + 3; // 3-7 sections

    setState(() {
      _sections = List.generate(sectionCount, (index) {
        final template = templates[_random.nextInt(templates.length)];
        return Section(
          id: _uuid.v4(),
          name: template,
          duration: _random.nextInt(4) + 1, // 1-4 phrases
        );
      });
    });
    _notifyChange();

    // Export to console for debugging
    debugPrint('Auto-generated structure:');
    debugPrint(_sections.map((s) => s.toJson()).toString());
  }

  @override
  Widget build(BuildContext context) {
    // Embedded: no own header/pill — the host CollapsibleSection supplies those.
    if (widget.embedded) return _buildExpandedState();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.mp.surface,
        borderRadius: BorderRadius.circular(MonoPulseRadius.large),
        border: Border.all(color: context.mp.borderDefault),
      ),
      child: Column(
        children: [
          // Header
          InkWell(
            key: const Key('song_constructor_toggle'),
            onTap: _toggleExpanded,
            borderRadius: BorderRadius.circular(MonoPulseRadius.large),
            child: Container(
              padding: const EdgeInsets.all(MonoPulseSpacing.lg),
              child: Row(
                children: [
                  // Expand/collapse icon
                  AnimatedRotation(
                    turns: _expanded ? 0 : -0.25,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.keyboard_arrow_down,
                      color: context.mp.textSecondary,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: MonoPulseSpacing.sm),
                  // Title
                  Expanded(
                    child: Text(
                      'Song Structure',
                      style: MonoPulseTypography.titleMedium.copyWith(
                        fontWeight: FontWeight.w700,
                        color: context.mp.textPrimary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // Auto-Generate button (always rendered, just hidden when collapsed)
                  Padding(
                    padding: const EdgeInsets.only(left: MonoPulseSpacing.sm),
                    child: IgnorePointer(
                      ignoring: !_expanded,
                      child: AnimatedOpacity(
                        opacity: _expanded ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 200),
                        child: TextButton.icon(
                          key: const Key('song_constructor_auto_generate'),
                          onPressed: _autoGenerate,
                          icon: const Icon(Icons.auto_awesome, size: 16),
                          label: Text(
                            'Auto',
                            style: MonoPulseTypography.labelMedium.copyWith(
                              fontWeight: MonoPulseTypography.semibold,
                            ),
                          ),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: MonoPulseSpacing.xs,
                              vertical: MonoPulseSpacing.xs,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Content based on state
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: Visibility(
              visible: _expanded,
              maintainState: true,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: MonoPulseSpacing.lg,
                  vertical: MonoPulseSpacing.sm,
                ),
                child: _buildExpandedState(),
              ),
            ),
          ),
          // Pill view when collapsed
          if (!_expanded)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MonoPulseSpacing.lg,
                vertical: MonoPulseSpacing.sm,
              ),
              child: SizedBox(height: 36, child: PillView(sections: _sections)),
            ),
        ],
      ),
    );
  }

  Widget _buildExpandedState() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Section list with constrained height
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.5,
          ),
          child: _sections.isEmpty
              ? const SizedBox.shrink()
              : ListView.builder(
                  shrinkWrap: true,
                  physics: const ClampingScrollPhysics(),
                  itemCount: _sections.length,
                  itemBuilder: (context, index) {
                    final section = _sections[index];
                    return Dismissible(
                      key: ValueKey(section.id),
                      background: Container(
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.only(
                          left: MonoPulseSpacing.xl,
                        ),
                        color: MonoPulseColors.accentOrange,
                        child: Row(
                          children: [
                            Icon(Icons.edit, color: context.mp.textPrimary),
                            const SizedBox(width: MonoPulseSpacing.sm),
                            Text(
                              'Edit',
                              style: TextStyle(
                                color: context.mp.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      secondaryBackground: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(
                          right: MonoPulseSpacing.xl,
                        ),
                        color: MonoPulseColors.error,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              'Delete',
                              style: TextStyle(
                                color: context.mp.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: MonoPulseSpacing.sm),
                            Icon(Icons.delete, color: context.mp.textPrimary),
                          ],
                        ),
                      ),
                      confirmDismiss: (direction) async {
                        if (direction == DismissDirection.endToStart) {
                          // Swipe left - delete with undo snackbar
                          final sectionIndex = _sections.indexWhere(
                            (s) => s.id == section.id,
                          );
                          if (sectionIndex != -1) {
                            final deletedSection = _sections[sectionIndex];
                            setState(() {
                              _sections = _sections
                                  .where((s) => s.id != section.id)
                                  .toList();
                            });
                            _notifyChange();

                            if (mounted) {
                              showAppSnackBar(
                                context,
                                'Section "${deletedSection.name}" deleted',
                                actionLabel: 'Undo',
                                analyticsAction: 'section_delete',
                                onAction: () {
                                  setState(() {
                                    _sections.insert(
                                      sectionIndex,
                                      deletedSection,
                                    );
                                  });
                                  _notifyChange();
                                },
                              );
                            }
                          }
                          return true; // Dismiss the item
                        } else if (direction == DismissDirection.startToEnd) {
                          // Swipe right - edit
                          _editSection(section);
                          return false; // Don't dismiss
                        }
                        return false;
                      },
                      onDismissed: (direction) {
                        // Item was dismissed - already handled in confirmDismiss
                      },
                      child: SectionCard(
                        key: ValueKey(section.id),
                        section: section,
                        onTap: () => _editSection(section),
                        onDelete: () => _deleteSection(section),
                      ),
                    );
                  },
                ),
        ),
        // Empty state message
        if (_sections.isEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.lg),
            child: Text(
              'No sections yet',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: context.mp.textSecondary),
            ),
          ),
        ],
        // Add button
        const SizedBox(height: MonoPulseSpacing.sm),
        CustomButton(
          key: const Key('song_constructor_add_section'),
          onPressed: _showSectionPicker,
          icon: Icons.add,
          label: 'Add Section',
          variant: ButtonVariant.outline,
        ),
      ],
    );
  }

  /// Export sections as JSON string
  String exportToJson() {
    final jsonList = _sections.map((s) => s.toJson()).toList();
    return jsonList.toString();
  }

  /// Get current sections
  List<Section> get sections => List.unmodifiable(_sections);
}
