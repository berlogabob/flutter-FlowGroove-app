import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/mono_pulse_theme.dart';

/// Static Tick Marks widget for Tuner dial
///
/// Displays tick marks around the central circle:
/// - 12 major tick marks (every 30 degrees)
/// - No labels: the inner dial covers that ring
/// - Thin lines
/// - Length: 8-12px for tick marks
///
/// This is a STATIC widget (Stage 1 - no interactivity).
class TickMarks extends StatelessWidget {
  const TickMarks({required this.size, super.key});
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _TickMarksPainter(size: size, palette: context.mp),
      ),
    );
  }
}

class _TickMarksPainter extends CustomPainter {
  _TickMarksPainter({required this.size, required this.palette});
  final double size;
  final MonoPulsePalette palette;

  @override
  void paint(Canvas canvas, Size canvasSize) {
    final center = Offset(canvasSize.width / 2, canvasSize.height / 2);
    final radius = canvasSize.width / 2;

    // Tick mark paint - thin lines
    final tickPaint = Paint()
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;

    // Static tick marks (12 positions), longer at A, E and D.
    const tickData = [
      (angle: -90.0, isMajor: true), // Top (12 o'clock)
      (angle: -60.0, isMajor: false),
      (angle: -30.0, isMajor: false),
      (angle: 0.0, isMajor: false), // 3 o'clock
      (angle: 30.0, isMajor: false),
      (angle: 60.0, isMajor: false),
      (angle: 90.0, isMajor: true), // Bottom (6 o'clock)
      (angle: 120.0, isMajor: false),
      (angle: 150.0, isMajor: false),
      (angle: 180.0, isMajor: false), // 9 o'clock
      (angle: 210.0, isMajor: false),
      (angle: 240.0, isMajor: true),
    ];

    for (final tick in tickData) {
      final angleRad = tick.angle * (math.pi / 180);

      // Tick mark dimensions
      final tickLength = tick.isMajor ? size * 0.035 : size * 0.025;
      final tickStartRadius = radius - tickLength;

      // Calculate tick endpoints
      final x1 = center.dx + tickStartRadius * math.cos(angleRad);
      final y1 = center.dy + tickStartRadius * math.sin(angleRad);
      final x2 = center.dx + radius * math.cos(angleRad);
      final y2 = center.dy + radius * math.sin(angleRad);

      // Draw tick mark
      canvas.drawLine(
        Offset(x1, y1),
        Offset(x2, y2),
        tickPaint..color = palette.textSecondary,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TickMarksPainter oldDelegate) =>
      oldDelegate.size != size || oldDelegate.palette != palette;
}
