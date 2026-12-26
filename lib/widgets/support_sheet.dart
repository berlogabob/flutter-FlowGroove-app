import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/analytics_service.dart';
import '../services/telegram_service.dart';
import '../utils/snackbar.dart';
import 'app_sheet.dart';

/// Opens a support chat, and says so when the device cannot.
Future<void> _openSupport(BuildContext context, String name, Uri url) async {
  var opened = false;
  try {
    opened = await launchUrl(url, mode: LaunchMode.externalApplication);
  } catch (e) {
    debugPrint('Support link failed: $e');
  }
  if (!opened && context.mounted) {
    showAppSnackBar(context, 'Could not open $name.', error: true);
  }
}

/// Support contact menu. One-way links only — no backend, no cost.
/// Extend by adding another ListTile (e.g. Email, GitHub issue).
void showSupportSheet(BuildContext context, {String? appVersion}) {
  final greeting =
      'Hi FlowGroove support 👋'
      '${appVersion != null ? '\n\n(App version: $appVersion)' : ''}\n\n';

  showAppSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.telegram),
            title: const Text('Telegram'),
            subtitle: const Text('Chat with our support bot'),
            onTap: () {
              Navigator.pop(sheetContext);
              AnalyticsService.logSupportContacted(channel: 'telegram');
              _openSupport(
                context,
                'Telegram',
                Uri.parse(TelegramService.botLink()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.chat_bubble_outline),
            title: const Text('WhatsApp'),
            subtitle: const Text('Message us on WhatsApp'),
            onTap: () {
              Navigator.pop(sheetContext);
              AnalyticsService.logSupportContacted(channel: 'whatsapp');
              _openSupport(
                context,
                'WhatsApp',
                Uri.parse(
                  'https://wa.me/351913436987?text=${Uri.encodeComponent(greeting)}',
                ),
              );
            },
          ),
        ],
      ),
    ),
  );
}
