import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../providers/data/data_providers.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/event_share_url.dart';
import '../../utils/snackbar.dart';
import '../custom_button.dart';
import '../share_sheet.dart';
import 'live_roster.dart';

/// "Go live" sheet: QR + link so anyone signed in can follow the host's song.
/// A jam (no song) adds the host's part and who plays what.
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
              Consumer(
                builder: (context, ref, _) {
                  final jam =
                      ref.watch(liveSessionProvider(sessionId)).value?.isJam ??
                      false;
                  return Column(
                    children: [
                      Text(
                        jam ? 'Jam session' : 'Go live',
                        style: text.headlineMedium,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: MonoPulseSpacing.lg),
                      Text(
                        jam
                            ? 'Anyone signed in with this link joins the jam: tempo, beat and who plays what.'
                            : 'Anyone signed in with this link follows your song: sections, chords and beat.',
                        style: text.bodyMedium?.copyWith(
                          color: sheetContext.mp.textSecondary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  );
                },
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
                        'Join me live on FlowGroove: $link',
                        subject: 'FlowGroove live session',
                      ),
                    ),
                  ),
                ],
              ),
              Consumer(
                builder: (context, ref, _) {
                  final jam =
                      ref.watch(liveSessionProvider(sessionId)).value?.isJam ??
                      false;
                  if (!jam) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: MonoPulseSpacing.xxl),
                    child: LiveRoster(sessionId: sessionId, host: true),
                  );
                },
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
