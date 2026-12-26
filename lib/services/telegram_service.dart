import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

/// Links to the Telegram bot. The app never talks to the Bot API itself:
/// privileged actions go through backend/functions.
class TelegramService {
  static const String botUsername = 'flowgroovebot';

  /// t.me is DNS-blocked on some networks; telegram.me serves the same pages.
  static const String webDomain = 'telegram.me';

  /// Web link to the bot chat, optionally with a /start payload.
  static String botLink([String? startParam]) =>
      'https://$webDomain/$botUsername'
      '${startParam != null ? '?start=$startParam' : ''}';

  /// Web link for Telegram's share dialog.
  static String shareLink(String message) =>
      'https://$webDomain/share/url?url=${Uri.encodeComponent(message)}';

  /// Mints a short-lived single-use link token (proof of account ownership).
  static Future<String> createLinkToken() async {
    final result = await FirebaseFunctions.instance
        .httpsCallable('createTelegramLinkToken')
        .call<Map<String, dynamic>>();
    return result.data['token'] as String;
  }

  /// Opens Telegram chat with the bot; [linkToken] comes from [createLinkToken].
  Future<bool> openBotChat(String? linkToken) async {
    try {
      final startParam = linkToken != null ? 'link_$linkToken' : 'link';

      // Try native Telegram app first with tg:// scheme
      final nativeUrl = Uri.parse(
        'tg://resolve?domain=$botUsername&start=$startParam',
      );

      if (await canLaunchUrl(nativeUrl)) {
        return await launchUrl(nativeUrl, mode: LaunchMode.externalApplication);
      }

      // Fallback to web/Telegram TV
      final webUrl = Uri.parse(botLink(startParam));
      if (await canLaunchUrl(webUrl)) {
        return await launchUrl(webUrl, mode: LaunchMode.externalApplication);
      }

      return false;
    } catch (e) {
      debugPrint('Error opening Telegram: $e');
      return false;
    }
  }
}
