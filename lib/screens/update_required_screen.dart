import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/min_version.dart';
import '../theme/mono_pulse_theme.dart';
import '../widgets/custom_button.dart';
import '../widgets/empty_state.dart';

/// The same address the band invite gives for downloading the app.
final _downloadUrl = Uri.parse('https://flowgroove.app');

/// Shows [UpdateRequiredScreen] instead of an app that is too old. The app
/// stays alive underneath, so what was typed is still there if the block lifts.
class UpdateGate extends ConsumerWidget {
  const UpdateGate({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final blocked = ref.watch(updateRequiredProvider);
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: blocked,
          child: ExcludeFocus(excluding: blocked, child: child),
        ),
        if (blocked) const UpdateRequiredScreen(),
      ],
    );
  }
}

class UpdateRequiredScreen extends ConsumerWidget {
  const UpdateRequiredScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(MonoPulseSpacing.lg),
            child: Column(
              children: [
                const EmptyState(
                  icon: Icons.system_update,
                  message: 'Please update FlowGroove',
                  hint: kIsWeb
                      ? 'Reload this page to get the new version.'
                      : 'This version is too old to save your work.',
                ),
                const SizedBox(height: MonoPulseSpacing.xxl),
                if (!kIsWeb) ...[
                  CustomButton(
                    label: 'Get the new version',
                    onPressed: () => launchUrl(
                      _downloadUrl,
                      mode: LaunchMode.externalApplication,
                    ),
                  ),
                  const SizedBox(height: MonoPulseSpacing.sm),
                ],
                CustomButton(
                  label: 'Check again',
                  variant: ButtonVariant.outline,
                  isLoading: ref.watch(minVersionProvider).isLoading,
                  onPressed: () => ref.invalidate(minVersionProvider),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
