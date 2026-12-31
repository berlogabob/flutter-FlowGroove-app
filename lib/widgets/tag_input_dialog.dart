import 'package:material_ui/material_ui.dart';

import '../theme/mono_pulse_theme.dart';
import 'app_sheet.dart';
import 'custom_button.dart';
import 'custom_text_field.dart';

class TagInputDialog extends StatefulWidget {
  const TagInputDialog({
    super.key,
    this.initialTags = const [],
    this.title = 'Edit Tags',
    this.hintText = 'Enter tag',
    this.suggestions,
  });
  final List<String> initialTags;
  final String title;
  final String hintText;
  final List<String>? suggestions;

  static Future<List<String>?> show(
    BuildContext context, {
    List<String> initialTags = const [],
    String title = 'Edit Tags',
    String hintText = 'Enter tag',
    List<String>? suggestions,
  }) {
    return showAppSheet<List<String>>(
      context: context,
      showClose: false, // The title row has one.
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: TagInputDialog(
          initialTags: initialTags,
          title: title,
          hintText: hintText,
          suggestions: suggestions,
        ),
      ),
    );
  }

  @override
  State<TagInputDialog> createState() => _TagInputDialogState();
}

class _TagInputDialogState extends State<TagInputDialog> {
  late List<String> _tags;
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _tags = List<String>.from(widget.initialTags);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _addTag(String tag) {
    final trimmed = tag.trim().toLowerCase();
    if (trimmed.isNotEmpty && !_tags.contains(trimmed)) {
      setState(() {
        _tags.add(trimmed);
      });
    }
    _controller.clear();
  }

  /// Save keeps the tag still being typed.
  void _save() {
    _addTag(_controller.text);
    Navigator.pop(context, _tags);
  }

  void _removeTag(String tag) {
    setState(() {
      _tags.remove(tag);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(
        left: MonoPulseSpacing.xl,
        right: MonoPulseSpacing.xl,
        bottom: MonoPulseSpacing.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(widget.title, style: MonoPulseTypography.titleMedium),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focusNode,
                  decoration: InputDecoration(
                    hintText: widget.hintText,
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: MonoPulseSpacing.md,
                      vertical: MonoPulseSpacing.sm,
                    ),
                  ),
                  textInputAction: TextInputAction.done,
                  onSubmitted: _addTag,
                ).namedByHint,
              ),
              const SizedBox(width: MonoPulseSpacing.sm),
              IconButton(
                tooltip: 'Add tag',
                icon: const Icon(Icons.add),
                onPressed: () => _addTag(_controller.text),
              ),
            ],
          ),
          if (widget.suggestions != null && widget.suggestions!.isNotEmpty) ...[
            const SizedBox(height: MonoPulseSpacing.md),
            const Text('Suggestions:', style: MonoPulseTypography.labelSmall),
            const SizedBox(height: MonoPulseSpacing.sm),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: widget.suggestions!
                  .where((s) => !_tags.contains(s.toLowerCase()))
                  .map(
                    (s) => SizedBox(
                      height: 48,
                      child: ActionChip(
                        label: Text(s),
                        onPressed: () => _addTag(s),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: MonoPulseSpacing.lg),
          if (_tags.isNotEmpty) ...[
            const Text('Your tags:', style: MonoPulseTypography.labelSmall),
            const SizedBox(height: MonoPulseSpacing.sm),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _tags
                  .map(
                    (tag) => Chip(
                      label: Text(tag),
                      deleteIcon: const Icon(Icons.close, size: 18),
                      onDeleted: () => _removeTag(tag),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: MonoPulseSpacing.xl),
          SizedBox(
            width: double.infinity,
            child: CustomButton(onPressed: _save, label: 'Save'),
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
        ],
      ),
    );
  }
}
