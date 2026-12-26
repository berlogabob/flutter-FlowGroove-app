import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../models/band.dart';
import '../../services/analytics_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/menu_items_scope.dart';
import '../../widgets/share_sheet.dart';

/// Invite/share screen: QR code + invite code with copy-link and native share.
class BandInviteScreen extends StatelessWidget {
  const BandInviteScreen({required this.band, super.key});

  final Band band;

  String get _inviteCode => band.inviteCode ?? '';
  String get _joinLink => 'https://flowgroove.app/join?code=$_inviteCode';

  String get _shareText =>
      'Join my band "${band.name}" on FlowGroove!\n\n'
      'Use invite code: $_inviteCode\n\n'
      'Or click the link: $_joinLink';

  void _copyLink(BuildContext context) {
    Clipboard.setData(ClipboardData(text: _joinLink));
    showAppSnackBar(context, 'Invite link copied to clipboard!');
  }

  Future<void> _share(BuildContext context) async {
    await SharePlus.instance.share(
      ShareParams(
        text: _shareText,
        subject: 'Join my band "${band.name}" on FlowGroove',
        sharePositionOrigin: shareOrigin(context),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasCode = _inviteCode.isNotEmpty;
    // Pushed branch child: title is published for the shell's bottom bar
    // ([← Back] [title] [⋮ Menu]); there is no top app bar.
    return MenuScopePublisher(
      data: MenuScopeData(title: 'Invite to ${band.name}'),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: hasCode
              ? SingleChildScrollView(
                  padding: const EdgeInsets.all(MonoPulseSpacing.xl),
                  child: Column(
                    children: [
                      // Once per visit: code, QR and link are all on screen.
                      _LogOnce(
                        () => AnalyticsService.logInviteGenerated(
                          bandId: band.id,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
                        decoration: BoxDecoration(
                          color: MonoPulseColors.white,
                          borderRadius: BorderRadius.circular(
                            MonoPulseRadius.large,
                          ),
                        ),
                        child: QrImageView(data: _joinLink, size: 220),
                      ),
                      const SizedBox(height: MonoPulseSpacing.xl),
                      Text(
                        'Invite code',
                        style: MonoPulseTypography.bodySmall.copyWith(
                          color: context.mp.textTertiary,
                        ),
                      ),
                      const SizedBox(height: MonoPulseSpacing.xs),
                      SelectableText(
                        _inviteCode,
                        style: MonoPulseTypography.headlineSmall.copyWith(
                          color: MonoPulseColors.accentOrange,
                          letterSpacing: 2,
                        ),
                      ),
                      const SizedBox(height: MonoPulseSpacing.md),
                      // The rule is in functions/src/bands.js.
                      Text(
                        'Anyone with this code can join and edit songs and '
                        'setlists. It works for up to 7 days, then the band '
                        'gets a new one. Removing a member also changes it.',
                        style: MonoPulseTypography.bodySmall.copyWith(
                          color: context.mp.textSecondary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: MonoPulseSpacing.xl),
                      Row(
                        children: [
                          Expanded(
                            child: CustomButton(
                              onPressed: () => _copyLink(context),
                              icon: Icons.link,
                              label: 'Copy link',
                              variant: ButtonVariant.outline,
                            ),
                          ),
                          const SizedBox(width: MonoPulseSpacing.md),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () => _share(context),
                              icon: const Icon(Icons.share),
                              label: const Text('Share'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                )
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(MonoPulseSpacing.xl),
                    child: Text(
                      'No invite code available for this band.',
                      style: TextStyle(color: context.mp.textSecondary),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Logs once when first built and takes no space. Build methods here run on
/// every rebuild, so logging in them counted one visit many times.
class _LogOnce extends StatefulWidget {
  const _LogOnce(this.log);

  final void Function() log;

  @override
  State<_LogOnce> createState() => _LogOnceState();
}

class _LogOnceState extends State<_LogOnce> {
  @override
  void initState() {
    super.initState();
    widget.log();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
