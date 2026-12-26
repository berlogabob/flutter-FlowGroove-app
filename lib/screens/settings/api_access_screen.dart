import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../services/mcp_api_key_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/async_list.dart';
import '../../widgets/bottom_nav_or_action_bar.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/empty_state.dart';

/// API keys for the user's own AI: create (shown once), list, revoke, and steps.
class ApiAccessScreen extends StatefulWidget {
  const ApiAccessScreen({super.key});

  @override
  State<ApiAccessScreen> createState() => _ApiAccessScreenState();
}

class _ApiAccessScreenState extends State<ApiAccessScreen> {
  final _service = McpApiKeyService();
  late Future<List<ApiKeyInfo>> _keys;

  @override
  void initState() {
    super.initState();
    _keys = _service.listKeys();
  }

  void _reload() => setState(() {
    _keys = _service.listKeys();
  });

  Future<void> _createKey() async {
    final spec = await showAppSheet<({String scope, String label})>(
      context: context,
      builder: (_) => const _CreateKeySheet(),
    );
    if (spec == null || !mounted) return;
    try {
      final token = await _service.createKey(
        scope: spec.scope,
        label: spec.label,
      );
      if (!mounted) return;
      await _showTokenDialog(token);
      _reload();
    } catch (e, stack) {
      _snack(
        userMessage(e, what: 'Could not create the key.', stackTrace: stack),
      );
    }
  }

  Future<void> _showTokenDialog(String token) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Your API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Copy it now — it is shown only once and cannot be recovered.',
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            SelectableText(
              token,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: token));
              if (context.mounted) Navigator.pop(context);
              _snack('Key copied');
            },
            child: const Text('Copy & close'),
          ),
        ],
      ),
    );
  }

  Future<void> _revoke(ApiKeyInfo key) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => ConfirmationDialog(
        title: 'Revoke key',
        message: 'Revoke ${key.prefix}…? Any AI using it loses access.',
        confirmLabel: 'Revoke',
        icon: Icons.delete_outline,
      ),
    );
    if (ok != true) return;
    try {
      await _service.revokeKey(key.id);
      _reload();
    } catch (e, stack) {
      _snack(
        userMessage(e, what: 'Could not revoke the key.', stackTrace: stack),
      );
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    showAppSnackBar(context, m);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // Pushed imperatively from Profile (Navigator.push), so it lives
      // outside go_router and the shell's bottom bar can't serve it — this
      // screen renders its own pushed-mode bar with an explicit back button.
      // There is no top app bar.
      bottomNavigationBar: AppBottomBar.actions(
        onBack: () => Navigator.of(context).pop(),
        title: 'AI access (MCP)',
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createKey,
        icon: const Icon(Icons.add),
        label: const Text('New key'),
      ),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg)
              .copyWith(bottom: MonoPulseSpacing.fabClearance),
          children: [
            Text(
              'Let your own AI app, such as Claude or ChatGPT, read and add songs '
              'in FlowGroove. It runs on your AI plan.',
              style: MonoPulseTypography.bodyMedium.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
            const SizedBox(height: MonoPulseSpacing.lg),
            const _GuideCard(),
            const SizedBox(height: MonoPulseSpacing.lg),
            const Text('Your keys', style: MonoPulseTypography.titleMedium),
            const SizedBox(height: MonoPulseSpacing.sm),
            FutureBuilder<List<ApiKeyInfo>>(
              future: _keys,
              builder: (context, snap) => AsyncList<ApiKeyInfo>(
                value: snap.connectionState == ConnectionState.waiting
                    ? const AsyncValue.loading()
                    : snap.hasError
                    ? AsyncValue.error(
                        snap.error!,
                        snap.stackTrace ?? StackTrace.empty,
                      )
                    : AsyncValue.data(snap.requireData),
                failedMessage: 'Could not load your keys.',
                onRetry: _reload,
                empty: const EmptyState(
                  icon: Icons.key,
                  message: 'No keys yet',
                  hint: 'You only need one if your AI app asks for a key',
                ),
                builder: (keys) => Column(
                  children: [
                    for (final k in keys)
                      ListTile(
                        leading: Icon(
                          k.scope == 'write' ? Icons.edit : Icons.visibility,
                          color: MonoPulseColors.accentOrange,
                        ),
                        title: Text('${k.prefix}…  ·  ${k.scope}'),
                        subtitle: Text(k.label.isEmpty ? 'No label' : k.label),
                        trailing: IconButton(
                          tooltip: 'Revoke',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _revoke(k),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard();

  static const _connectorUrl = 'https://app.flowgroove.app/mcp';
  static final _helpUrl = Uri.parse(
    'https://flowgroove.app/wiki/ai-and-import/',
  );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(MonoPulseSpacing.md),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(MonoPulseRadius.small),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('How to connect', style: MonoPulseTypography.titleMedium),
          const SizedBox(height: MonoPulseSpacing.sm),
          const Text(
            '1. In your AI app, open Settings, then Connectors. In ChatGPT, turn '
            'on Developer mode there first. Some apps need a paid plan.',
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
          const Text('2. Add a custom connector with this address:'),
          const SelectableText(
            _connectorUrl,
            style: MonoPulseTypography.titleMedium,
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
          const Text(
            '3. Connect, and sign in with the Google account you use in '
            'FlowGroove.',
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
          const Text('4. Ask it: "List my FlowGroove songs."'),
          const SizedBox(height: MonoPulseSpacing.md),
          const Text(
            'This needs no key. Create a key only for a tool that asks for one.',
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
          CustomButton(
            label: 'Help and developer details',
            icon: Icons.open_in_new,
            variant: ButtonVariant.outline,
            onPressed: () =>
                launchUrl(_helpUrl, mode: LaunchMode.externalApplication),
          ),
        ],
      ),
    );
  }
}

class _CreateKeySheet extends StatefulWidget {
  const _CreateKeySheet();
  @override
  State<_CreateKeySheet> createState() => _CreateKeySheetState();
}

class _CreateKeySheetState extends State<_CreateKeySheet> {
  final _label = TextEditingController();
  String _scope = 'read';

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: MonoPulseSpacing.lg,
        right: MonoPulseSpacing.lg,
        bottom: MediaQuery.of(context).viewInsets.bottom + MonoPulseSpacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('New API key', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: MonoPulseSpacing.lg),
          CustomTextField(
            label: 'Label (e.g. "Claude Desktop")',
            controller: _label,
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(
                value: 'read',
                label: Text('Read only'),
                icon: Icon(Icons.visibility),
              ),
              ButtonSegment(
                value: 'write',
                label: Text('Read + write'),
                icon: Icon(Icons.edit),
              ),
            ],
            selected: {_scope},
            onSelectionChanged: (s) => setState(() => _scope = s.first),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, (
                scope: _scope,
                label: _label.text.trim(),
              )),
              child: const Text('Create'),
            ),
          ),
        ],
      ),
    );
  }
}
