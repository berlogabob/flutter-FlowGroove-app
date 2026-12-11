import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/mono_pulse_theme.dart';
import 'custom_button.dart';

/// Full-screen "could not open this" state for routes that resolve their
/// data by id (band, setlist, song). Replaces an endless spinner when the
/// stream errored or the id no longer exists.
class RouteLoadError extends StatelessWidget {
  const RouteLoadError({
    required this.message,
    this.onRetry,
    this.title = 'Error',
    super.key,
  });

  final String message;
  final String title;

  /// Shown as a Retry button when set (stream errors); a missing id has
  /// nothing to retry.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: MonoPulseSpacing.lg),
              if (onRetry != null) ...[
                CustomButton(
                  onPressed: onRetry,
                  icon: Icons.refresh,
                  label: 'Retry',
                ),
                const SizedBox(height: MonoPulseSpacing.md),
              ],
              CustomButton(
                // This screen can be the first history entry (direct URL /
                // browser-restored), where pop() would throw.
                onPressed: () =>
                    context.canPop() ? context.pop() : context.go('/main/home'),
                label: 'Go Back',
                variant: onRetry != null
                    ? ButtonVariant.outline
                    : ButtonVariant.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
