import 'package:material_ui/material_ui.dart';

import '../config/config_validator.dart';
import '../theme/mono_pulse_theme.dart';

/// Widget displayed when configuration validation fails
///
/// Shows user-friendly error messages and troubleshooting steps
class ConfigErrorWidget extends StatelessWidget {
  const ConfigErrorWidget({required this.exception, super.key, this.onRetry});

  final ConfigValidationException exception;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
            child: MaxWidthBox(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Error icon
                  Icon(
                    Icons.error_outline,
                    size: 80,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: MonoPulseSpacing.xxl),

                  // Title
                  Text(
                    'Configuration Error',
                    style: Theme.of(context).textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: MonoPulseSpacing.lg),

                  // Subtitle
                  Text(
                    'The app could not start due to configuration issues.',
                    style: Theme.of(context).textTheme.bodyLarge
                        ?.copyWith(color: context.mp.textPrimary),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: MonoPulseSpacing.xxxl),

                  // Error cards
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(
                        MonoPulseRadius.large,
                      ),
                    ),
                    padding: const EdgeInsets.all(MonoPulseSpacing.lg),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Errors:',
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onErrorContainer,
                              ),
                        ),
                        const SizedBox(height: MonoPulseSpacing.sm),
                        ...exception.errors.map(
                          (error) => Padding(
                            padding: const EdgeInsets.only(
                              bottom: MonoPulseSpacing.sm,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  Icons.close,
                                  size: 16,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onErrorContainer,
                                ),
                                const SizedBox(width: MonoPulseSpacing.sm),
                                Expanded(
                                  child: Text(
                                    error,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onErrorContainer,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Warnings (if any)
                  if (exception.warnings.isNotEmpty) ...[
                    const SizedBox(height: MonoPulseSpacing.lg),
                    Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(
                          MonoPulseRadius.large,
                        ),
                      ),
                      padding: const EdgeInsets.all(MonoPulseSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Warnings:',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: MonoPulseSpacing.sm),
                          ...exception.warnings.map(
                            (warning) => Padding(
                              padding: const EdgeInsets.only(
                                bottom: MonoPulseSpacing.sm,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Icon(
                                    Icons.warning_amber,
                                    size: 16,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                  const SizedBox(width: MonoPulseSpacing.sm),
                                  Expanded(
                                    child: Text(
                                      warning,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: MonoPulseSpacing.xxxl),

                  // Troubleshooting section
                  _buildTroubleshootingSection(context),

                  const SizedBox(height: MonoPulseSpacing.xxl),

                  // Retry button
                  if (onRetry != null)
                    FilledButton.icon(
                      onPressed: onRetry,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTroubleshootingSection(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(MonoPulseRadius.large),
      ),
      padding: const EdgeInsets.all(MonoPulseSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Troubleshooting:',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: MonoPulseSpacing.md),
          _buildTroubleshootingStep(
            context,
            '1',
            'Check your internet connection',
          ),
          _buildTroubleshootingStep(
            context,
            '2',
            'Clear browser cache and reload',
          ),
          _buildTroubleshootingStep(
            context,
            '3',
            'Contact support if the problem persists',
          ),
        ],
      ),
    );
  }

  Widget _buildTroubleshootingStep(
    BuildContext context,
    String step,
    String text,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MonoPulseSpacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primary,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              step,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onPrimary,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: MonoPulseSpacing.md),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: MonoPulseSpacing.xxs),
              child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
            ),
          ),
        ],
      ),
    );
  }
}

/// Constrains content to a maximum width for better readability
class MaxWidthBox extends StatelessWidget {
  const MaxWidthBox({required this.child, super.key, this.maxWidth = 600});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: child,
    );
  }
}
