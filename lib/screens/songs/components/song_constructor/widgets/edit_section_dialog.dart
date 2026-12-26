import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../../models/section.dart';
import '../../../../../theme/mono_pulse_theme.dart';
import '../../../../../utils/snackbar.dart';
import '../../../../../widgets/app_sheet.dart';
import '../../../../../widgets/chord_chart_view.dart';
import '../../../../../widgets/confirmation_dialog.dart';
import '../../../../../widgets/app_dropdown_field.dart';
import '../../../../../widgets/custom_button.dart';
import '../../../../../widgets/custom_text_field.dart';

/// Dialog for editing a section's name, duration, and notes. It draws its own
/// handle: show it with `showDragHandle: false`.
class EditSectionDialog extends StatefulWidget {
  const EditSectionDialog({required this.section, super.key});
  final Section section;

  @override
  State<EditSectionDialog> createState() => _EditSectionDialogState();
}

class _EditSectionDialogState extends State<EditSectionDialog> {
  late TextEditingController _nameController;
  late TextEditingController _notesController;
  late TextEditingController _chordController;
  late TextEditingController _customDurationController;
  late int _duration;
  String? _selectedTemplate;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.section.name);
    _notesController = TextEditingController(text: widget.section.notes);
    _chordController = TextEditingController(
      text: widget.section.chordChart ?? '',
    );
    _duration = widget.section.duration;
    _customDurationController = TextEditingController(
      text: _duration > 4 ? '$_duration' : '',
    );
    _selectedTemplate = Section.templates.contains(widget.section.name)
        ? widget.section.name
        : null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _notesController.dispose();
    _chordController.dispose();
    _customDurationController.dispose();
    super.dispose();
  }

  bool get _changed =>
      _nameController.text != widget.section.name ||
      _notesController.text != widget.section.notes ||
      _chordController.text != (widget.section.chordChart ?? '') ||
      _duration != widget.section.duration;

  Future<void> _confirmDiscard() async {
    final discard = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Discard changes?',
      message: 'What you changed in this section is not saved yet.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
    );
    if (discard && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    // A tap outside, Back and Close ask the route first. A swipe down does
    // not, so the sheet takes the drag itself while something is changed.
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: _changed ? (_) {} : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetHandle(),
            Flexible(child: _content(context)),
          ],
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(
                left: MonoPulseSpacing.lg,
                right: MonoPulseSpacing.lg,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Edit Section',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: MonoPulseSpacing.lg),
                  // Template dropdown
                  Text(
                    'Section Type:',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: MonoPulseSpacing.sm),
                  AppDropdownField<String>(
                    initialValue: _selectedTemplate,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: MonoPulseSpacing.md,
                      ),
                    ),
                    hint: const Text('Select template'),
                    items: Section.templates.map((template) {
                      return DropdownMenuItem(
                        value: template,
                        child: Text(template),
                      );
                    }).toList(),
                    onChanged: (value) {
                      setState(() {
                        _selectedTemplate = value;
                        if (value != null) {
                          _nameController.text = value;
                        }
                      });
                    },
                  ),
                  const SizedBox(height: MonoPulseSpacing.lg),
                  // Name field (for custom names)
                  CustomTextField(
                    label: 'Custom Name',
                    controller: _nameController,
                    onChanged: (value) {
                      setState(() {
                        _selectedTemplate = Section.templates.contains(value)
                            ? value
                            : null;
                      });
                    },
                  ),
                  const SizedBox(height: MonoPulseSpacing.lg),
                  // Duration field with helper buttons
                  Text(
                    'Duration (phrases):',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: MonoPulseSpacing.sm),
                  Row(
                    children: [
                      for (int i = 1; i <= 4; i++)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(
                              right: MonoPulseSpacing.xs,
                            ),
                            child: ElevatedButton(
                              onPressed: () {
                                _customDurationController.clear();
                                setState(() {
                                  _duration = i;
                                });
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _duration == i
                                    ? Theme.of(context).colorScheme.primary
                                    : null,
                                foregroundColor: _duration == i
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : null,
                              ),
                              child: Text('$i'),
                            ),
                          ),
                        ),
                      const SizedBox(width: MonoPulseSpacing.xs),
                      SizedBox(
                        // ds-allow: unchanged width of the custom-duration field, only re-indented
                        width: 60,
                        child: CustomTextField(
                          controller: _customDurationController,
                          hint: 'Custom',
                          semanticsLabel: 'Custom',
                          keyboardType: TextInputType.number,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: MonoPulseSpacing.sm,
                          ),
                          onChanged: (value) {
                            final parsed = int.tryParse(value);
                            if (parsed != null && parsed > 0) {
                              setState(() {
                                _duration = parsed;
                              });
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: MonoPulseSpacing.lg),
                  // Notes field
                  CustomTextField(
                    label: 'Notes (e.g., guitar chords)',
                    controller: _notesController,
                    onChanged: (_) => setState(() {}),
                    maxLines: 3,
                    maxLength: 100,
                    hint: 'Am C G',
                  ),
                  const SizedBox(height: MonoPulseSpacing.lg),
                  // Lyrics + chords (ChordPro) field with live preview
                  CustomTextField(
                    label: 'Lyrics & chords (ChordPro)',
                    controller: _chordController,
                    maxLines: 5,
                    minLines: 2,
                    onChanged: (_) => setState(() {}),
                    hint: '[Am]Twinkle [F]little [C]star',
                    helperText:
                        'Put a chord in [brackets] before its syllable.',
                  ),
                  if (_chordController.text.trim().isNotEmpty) ...[
                    const SizedBox(height: MonoPulseSpacing.md),
                    Text(
                      'Preview:',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: MonoPulseSpacing.xs),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(MonoPulseSpacing.md),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                        ),
                        borderRadius: BorderRadius.circular(
                          MonoPulseRadius.small,
                        ),
                      ),
                      child: ChordChartView(chart: _chordController.text),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(MonoPulseSpacing.lg),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                CustomButton(
                  onPressed: () {
                    if (_nameController.text.trim().isEmpty) {
                      showAppSnackBar(context, 'Section name cannot be empty');
                      return;
                    }
                    Navigator.pop(context, {
                      'name': _nameController.text.trim(),
                      'notes': _notesController.text.trim(),
                      'duration': _duration,
                      'chordChart': _chordController.text.trim(),
                    });
                  },
                  label: 'Save',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
