import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../../../models/section.dart';
import '../../../../theme/mono_pulse_theme.dart';
import '../../../../utils/snackbar.dart';
import '../../../../widgets/app_sheet.dart';
import '../../../../widgets/custom_button.dart';
import 'widgets/edit_section_dialog.dart';
import 'widgets/section_card.dart';
import 'widgets/section_picker.dart';

/// The song's sections as a list to add to, edit and delete from.
///
/// The collapsible section around it gives the header and the preview.
class SongConstructor extends StatefulWidget {
  const SongConstructor({super.key, this.initialSections, this.onChange});

  /// Callback when the structure changes.
  final void Function(List<Section>)? onChange;

  /// Initial sections (optional).
  final List<Section>? initialSections;

  @override
  State<SongConstructor> createState() => _SongConstructorState();
}

class _SongConstructorState extends State<SongConstructor> {
  late List<Section> _sections;
  final _uuid = const Uuid();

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

  /// Puts what the edit sheet returned into [section]. The list may have
  /// changed while the sheet was open, so the section is found by its id; one
  /// that is gone by then stays gone.
  void _applyEdit(Section section, Map<String, dynamic> result) {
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
      showDragHandle: false,
      builder: (context) => EditSectionDialog(section: section),
    );

    if (result != null && mounted) _applyEdit(section, result);
  }

  void _deleteSection(Section section) {
    // ponytail: single-level undo via snackbar; editor undo stack only if beta asks
    // Not by id: older songs can hold two sections with the same one.
    final index = _sections.indexWhere((s) => identical(s, section));
    if (index == -1) return;

    final deletedSection = _sections[index];
    setState(() {
      _sections = [..._sections]..removeAt(index);
    });
    _notifyChange();

    // Show snackbar with undo action
    showAppSnackBar(
      context,
      'Section "${deletedSection.name}" deleted',
      actionLabel: 'Undo',
      analyticsAction: 'section_delete',
      onAction: () {
        if (!mounted) return;
        setState(() {
          // Others may have been deleted since.
          _sections = [..._sections]
            ..insert(index.clamp(0, _sections.length), deletedSection);
        });
        _notifyChange();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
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
                      // Swipe right edits, and the card stays.
                      confirmDismiss: (direction) async {
                        if (direction == DismissDirection.endToStart) {
                          return true;
                        }
                        _editSection(section);
                        return false;
                      },
                      onDismissed: (_) => _deleteSection(section),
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
}
