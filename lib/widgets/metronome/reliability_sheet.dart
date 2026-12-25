import 'package:material_ui/material_ui.dart';

import '../../services/power_reliability.dart';
import '../../theme/mono_pulse_theme.dart';
import '../app_sheet.dart';
import '../custom_button.dart';

Future<void> showReliabilitySheet(
  BuildContext context, {
  PowerReliability? power,
  String? notice,
}) async {
  final reliability = power ?? PowerReliability();
  final family = await reliability.family();
  if (!context.mounted) return;

  await showAppSheet<void>(
    context: context,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(
          left: MonoPulseSpacing.lg,
          right: MonoPulseSpacing.lg,
          bottom: MonoPulseSpacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Keep timing reliable',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            if (notice != null) ...[
              const SizedBox(height: MonoPulseSpacing.md),
              Text(
                notice,
                key: const Key('reliability-notice'),
                style: const TextStyle(color: MonoPulseColors.accentOrange),
              ),
            ],
            const SizedBox(height: MonoPulseSpacing.md),
            const Text(
              'Some phones stop audio apps when the screen turns off. Concerts need exact timing.',
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            Text(PowerReliability.steps(family)),
            const SizedBox(height: MonoPulseSpacing.lg),
            FilledButton(
              onPressed: reliability.requestIgnoreOptimizations,
              child: const Text('Allow unrestricted battery'),
            ),
            CustomButton(
              onPressed: reliability.openVendorSettings,
              label: 'Open phone battery settings',
              variant: ButtonVariant.outline,
            ),
            TextButton(
              onPressed: () async {
                await reliability.markSetupSeen();
                if (context.mounted) Navigator.of(context).pop();
              },
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    ),
  );
}
