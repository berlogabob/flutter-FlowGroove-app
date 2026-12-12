import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../theme/mono_pulse_theme.dart';
import 'tool_scaffold.dart';

/// Transport bar for audio tools (Metronome, Tuner, etc.).
///
/// Features:
/// - Play/Pause button (primary action)
/// - Optional navigation buttons (Previous/Next)
/// - Optional settings button
/// - Consistent styling across all tools
/// - Haptic feedback on tap
///
/// Usage:
/// ```dart
/// ToolTransportBar(
///   isPlaying: true,
///   onPlayPause: () => togglePlay(),
///   onPrevious: () => previousPreset(),
///   onNext: () => nextPreset(),
/// )
/// ```
class ToolTransportBar extends StatelessWidget {
  const ToolTransportBar({
    required this.isPlaying,
    required this.onPlayPause,
    super.key,
    this.onPrevious,
    this.onNext,
    this.onSettings,
    this.showNavigation = false,
    this.showSettings = false,
    this.margin,
  });

  /// Whether currently playing.
  final bool isPlaying;

  /// Callback for play/pause button.
  final VoidCallback onPlayPause;

  /// Callback for previous button (optional).
  final VoidCallback? onPrevious;

  /// Callback for next button (optional).
  final VoidCallback? onNext;

  /// Callback for settings button (optional).
  final VoidCallback? onSettings;

  /// Whether to show navigation buttons.
  final bool showNavigation;

  /// Whether to show settings button.
  final bool showSettings;

  /// Optional outer margin override.
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final touchSize = ToolTouchTarget.large(context);

    return Container(
      height: 80,
      margin:
          margin ??
          EdgeInsets.symmetric(
            horizontal: ToolSpacing.xxxl(context),
            vertical: ToolSpacing.lg(context),
          ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // Previous button
          if (showNavigation)
            _TransportButton(
              icon: Icons.skip_previous,
              label: 'Previous',
              onTap: onPrevious,
              size: touchSize,
            ),

          // Play/Pause button (primary)
          _PlayPauseButton(
            isPlaying: isPlaying,
            onTap: onPlayPause,
            size: touchSize * 1.2,
          ),

          // Next button
          if (showNavigation)
            _TransportButton(
              icon: Icons.skip_next,
              label: 'Next',
              onTap: onNext,
              size: touchSize,
            ),

          // Settings button
          if (showSettings && onSettings != null)
            _TransportButton(
              icon: Icons.settings,
              label: 'Settings',
              onTap: onSettings,
              size: touchSize,
            ),
        ],
      ),
    );
  }
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({
    required this.isPlaying,
    required this.onTap,
    required this.size,
  });

  final bool isPlaying;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: isPlaying ? 'Pause' : 'Play',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () {
            HapticFeedback.mediumImpact();
            onTap();
          },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: MonoPulseColors.accentOrange,
              // Orange glow — brighter while playing (Mono Pulse transport).
              boxShadow: [
                BoxShadow(
                  color: MonoPulseColors.accentOrange.withValues(
                    alpha: isPlaying ? 0.55 : 0.35,
                  ),
                  blurRadius: isPlaying ? 30 : 18,
                ),
              ],
            ),
            child: Icon(
              isPlaying ? Icons.pause : Icons.play_arrow,
              color: context.mp.black,
              size: size * 0.5,
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportButton extends StatelessWidget {
  const _TransportButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.size,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () {
            if (!enabled) return;
            HapticFeedback.lightImpact();
            onTap!();
          },
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.mp.surfaceRaised,
              border: Border.all(color: context.mp.borderSubtle),
            ),
            child: Icon(
              icon,
              color: enabled
                  ? context.mp.textSecondary
                  : context.mp.textDisabled,
              size: size * 0.4,
            ),
          ),
        ),
      ),
    );
  }
}
