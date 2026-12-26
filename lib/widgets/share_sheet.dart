import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/telegram_service.dart';
import '../utils/snackbar.dart';
import 'app_sheet.dart';

/// Where the system share sheet points from; iPad does not open it without one.
Rect? shareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  return box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
}

/// Curated share sheet: Copy / Share via… / Email / Telegram / WhatsApp.
///
/// One home for the share modal that used to be inlined per-screen. The
/// explicit WhatsApp/Telegram tiles use web links (`wa.me` / `t.me`) so they
/// work on web too, where the native `share_plus` sheet may be unavailable.
void showShareSheet(BuildContext context, String message, {String? subject}) {
  showAppSheet<void>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.copy),
            title: const Text('Copy to clipboard'),
            onTap: () {
              Clipboard.setData(ClipboardData(text: message));
              Navigator.pop(sheetContext);
              // The opener may be a sheet itself, which would hide a message
              // sent to the page below it.
              showAppSnackBar(
                context.mounted ? context : sheetContext,
                'Copied to clipboard!',
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.share),
            title: const Text('Share via...'),
            onTap: () => _shareThenClose(
              sheetContext,
              'Could not share.',
              () async {
                // Throws when it fails; a dismissed share is the user's choice.
                await SharePlus.instance.share(
                  ShareParams(
                    text: message,
                    subject: subject,
                    sharePositionOrigin: shareOrigin(sheetContext),
                  ),
                );
                return true;
              },
            ),
          ),
          ListTile(
            leading: const Icon(Icons.email),
            title: const Text('Email'),
            onTap: () => _shareThenClose(
              sheetContext,
              'Could not open Email.',
              () => launchUrl(_mailUri(message, subject)),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.telegram),
            title: const Text('Telegram'),
            onTap: () => _shareThenClose(
              sheetContext,
              'Could not open Telegram.',
              () => launchUrl(
                Uri.parse(TelegramService.shareLink(message)),
                mode: LaunchMode.externalApplication,
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.link),
            title: const Text('WhatsApp'),
            onTap: () => _shareThenClose(
              sheetContext,
              'Could not open WhatsApp.',
              () => launchUrl(
                Uri.parse(
                  'https://wa.me/?text=${Uri.encodeComponent(message)}',
                ),
                mode: LaunchMode.externalApplication,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Runs [share] and closes the sheet once it worked. When it fails the sheet
/// stays open under the message, so "Copy to clipboard" is one tap away.
Future<void> _shareThenClose(
  BuildContext sheetContext,
  String failure,
  Future<bool> Function() share,
) async {
  var shared = false;
  try {
    shared = await share();
  } catch (_) {
    // Reported below, like a launch that returns false.
  }
  if (!sheetContext.mounted) {
    if (!shared) showGlobalSnackBar(failure, error: true);
    return;
  }
  if (!shared) {
    showAppSnackBar(
      sheetContext,
      '$failure Copy the text instead.',
      error: true,
    );
  } else if (ModalRoute.of(sheetContext)?.isCurrent ?? false) {
    // Not when it is already closing: that would pop the page below.
    Navigator.pop(sheetContext);
  }
}

/// Mail apps show the `+` that `queryParameters` writes for a space, so each
/// value is encoded on its own.
Uri _mailUri(String message, String? subject) => Uri(
  scheme: 'mailto',
  query: [
    if (subject != null) 'subject=${Uri.encodeComponent(subject)}',
    'body=${Uri.encodeComponent(message)}',
  ].join('&'),
);
