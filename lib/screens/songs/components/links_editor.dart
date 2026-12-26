import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../models/link.dart';
import '../../../theme/mono_pulse_theme.dart';
import '../../../widgets/app_dropdown_field.dart';
import '../../../widgets/custom_button.dart';
import '../../../widgets/custom_text_field.dart';

/// A widget for managing a collection of links.
///
/// Existing links are chips that can be removed; a dialog adds one.
class LinksEditor extends StatelessWidget {
  const LinksEditor({
    required this.links,
    required this.onAddLink,
    required this.onRemoveLink,
    this.embedded = false,
    super.key,
  });

  /// The current list of links.
  final List<Link> links;

  /// Callback when a link is added.
  final void Function(Link link) onAddLink;

  /// Callback when a link is removed.
  final void Function(int index) onRemoveLink;

  /// When true, render only the chips + an "Add link" button (no own header),
  /// for embedding inside a [CollapsibleSection] that supplies the title.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    if (embedded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (links.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              children: links
                  .asMap()
                  .entries
                  .map(
                    (e) => _LinkChip(
                      link: e.value,
                      index: e.key,
                      onDeleted: () => onRemoveLink(e.key),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: MonoPulseSpacing.sm),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _showAddLinkDialog(context),
              icon: const Icon(Icons.add),
              label: const Text('Add link'),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Links', style: TextStyle(fontWeight: FontWeight.bold)),
            TextButton.icon(
              onPressed: () => _showAddLinkDialog(context),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            ),
          ],
        ),
        if (links.isNotEmpty) ...[
          const SizedBox(height: MonoPulseSpacing.sm),
          Wrap(
            spacing: 8,
            children: links
                .asMap()
                .entries
                .map(
                  (e) => _LinkChip(
                    link: e.value,
                    index: e.key,
                    onDeleted: () => onRemoveLink(e.key),
                  ),
                )
                .toList(),
          ),
        ],
      ],
    );
  }

  void _showAddLinkDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => _AddLinkDialog(onAddLink: onAddLink),
    );
  }
}

/// [text] as the address to save, with https:// when it names no scheme, or
/// null when it is not a web address.
String? _webAddress(String text) {
  var url = text.trim();
  if (!RegExp('^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(url)) {
    url = 'https://$url';
  }
  final uri = Uri.tryParse(url);
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
    return null;
  }
  final host = uri.host.split('.');
  final named = host.length > 1 && host.every((part) => part.isNotEmpty);
  final spaced = url.contains(RegExp(r'\s'));
  return named && !spaced && uri.userInfo.isEmpty ? url : null;
}

class _AddLinkDialog extends StatefulWidget {
  const _AddLinkDialog({required this.onAddLink});

  final void Function(Link link) onAddLink;

  @override
  State<_AddLinkDialog> createState() => _AddLinkDialogState();
}

class _AddLinkDialogState extends State<_AddLinkDialog> {
  final _urlController = TextEditingController();
  String _type = Link.typeYoutubeOriginal;
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void _add() {
    final url = _webAddress(_urlController.text);
    if (url == null) {
      setState(() => _error = 'Enter a web address');
      return;
    }
    widget.onAddLink(Link(type: _type, url: url));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add Link'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppDropdownField<String>(
            initialValue: _type,
            items: const [
              DropdownMenuItem(value: Link.typeSpotify, child: Text('Spotify')),
              DropdownMenuItem(
                value: Link.typeYoutubeOriginal,
                child: Text('YouTube Original'),
              ),
              DropdownMenuItem(
                value: Link.typeYoutubeCover,
                child: Text('YouTube Cover'),
              ),
              DropdownMenuItem(
                value: Link.typeTabs,
                child: Text('Tabs/Chords'),
              ),
              DropdownMenuItem(value: Link.typeDrums, child: Text('Drums')),
              DropdownMenuItem(value: Link.typeOther, child: Text('Other')),
            ],
            onChanged: (value) => _type = value!,
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          CustomTextField(
            label: 'URL',
            controller: _urlController,
            keyboardType: TextInputType.url,
            errorText: _error,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        CustomButton(onPressed: _add, label: 'Add'),
      ],
    );
  }
}

/// Internal chip widget for displaying a single link.
class _LinkChip extends StatelessWidget {
  const _LinkChip({
    required this.link,
    required this.index,
    required this.onDeleted,
  });
  final Link link;
  final int index;
  final VoidCallback onDeleted;

  /// Open the link's URL externally (new tab on web). Best-effort — shows a
  /// snackbar if it can't be launched, mirroring the app's other launch sites.
  Future<void> _open(BuildContext context) async {
    final url = link.url.trim();
    if (url.isEmpty) return;
    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      );
    } else if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open: $url')));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Show the service name (title) when present, else the humanised type.
    final label = link.title ?? link.type.replaceAll('_', ' ');
    return RawChip(
      // RawChip carries both a tap (open) and a delete action.
      onPressed: link.url.trim().isEmpty ? null : () => _open(context),
      label: Text(
        label,
        style: MonoPulseTypography.labelSmall.copyWith(
          color: context.mp.textPrimary,
        ),
      ),
      deleteIcon: Icon(Icons.close, size: 16, color: context.mp.textSecondary),
      onDeleted: onDeleted,
      backgroundColor: context.mp.surfaceOverlay,
    );
  }
}
