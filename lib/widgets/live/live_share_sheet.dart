import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../theme/mono_pulse_theme.dart';
import '../../utils/event_share_url.dart';
import '../../utils/snackbar.dart';
import '../custom_button.dart';
import '../share_sheet.dart';

/// "Go live" sheet: QR + link so anyone signed in can follow the host's song.
Future<void> showLiveShareSheet(
  BuildContext context, {
  required String sessionId,
  required VoidCallback onStop,
}) {
  final link = liveSessionUrl(sessionId);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      final text = Theme.of(sheetContext).textTheme;
      return SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            MonoPulseSpacing.xxl,
            MonoPulseSpacing.sm,
            MonoPulseSpacing.xxl,
            MonoPulseSpacing.xxl,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Go live',
                style: text.headlineMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              Text(
                'Anyone signed in with this link follows your song: sections, chords and beat.',
                style: text.bodyMedium?.copyWith(
                  color: sheetContext.mp.textSecondary,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              Container(
                padding: const EdgeInsets.all(MonoPulseSpacing.lg),
                decoration: BoxDecoration(
                  color: MonoPulseColors.white,
                  borderRadius: BorderRadius.circular(MonoPulseRadius.large),
                ),
                child: QrImageView(data: link, size: 176),
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              SelectableText(
                link,
                style: text.bodySmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: CustomButton(
                      label: 'Copy link',
                      icon: Icons.copy,
                      variant: ButtonVariant.tonal,
                      fullWidth: true,
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: link));
                        showAppSnackBar(sheetContext, 'Live link copied');
                      },
                    ),
                  ),
                  const SizedBox(width: MonoPulseSpacing.md),
                  Expanded(
                    child: CustomButton(
                      label: 'Share',
                      icon: Icons.share,
                      fullWidth: true,
                      onPressed: () => showShareSheet(
                        sheetContext,
                        'Follow my song live on FlowGroove: $link',
                        subject: 'FlowGroove live session',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
              CustomButton(
                label: 'Stop session',
                variant: ButtonVariant.text,
                onPressed: () {
                  Navigator.pop(sheetContext);
                  onStop();
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}
