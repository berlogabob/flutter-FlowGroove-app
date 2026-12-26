/// Central tempo circle widget.
library;

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/mono_pulse_theme.dart';
import '../../models/metronome_tempo_range.dart';
import '../../providers/data/metronome_provider.dart';
import 'bpm_input_overlay.dart';
import 'tempo_dial_scale.dart';

/// Central tempo circle with bounded rotary BPM control.
class CentralTempoCircle extends ConsumerStatefulWidget {
  const CentralTempoCircle({super.key});

  @override
  ConsumerState<CentralTempoCircle> createState() => _CentralTempoCircleState();
}

class _CentralTempoCircleState extends ConsumerState<CentralTempoCircle> {
  @override
  Widget build(BuildContext context) {
    final state = ref.watch(metronomeProvider);
    final notifier = ref.read(metronomeProvider.notifier);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width;
        final maxHeight = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : maxWidth;
        final rawDiameter = math.min(maxWidth, maxHeight);
        final diameter = rawDiameter.clamp(120.0, 300.0);
        final dialSize = Size.square(diameter);

        return Center(
          child: Semantics(
            label: 'Tempo dial',
            value: '${state.bpm} BPM',
            increasedValue: '${MetronomeTempoRange.clamp(state.bpm + 1)} BPM',
            decreasedValue: '${MetronomeTempoRange.clamp(state.bpm - 1)} BPM',
            onIncrease: () => notifier.setBpm(state.bpm + 1),
            onDecrease: () => notifier.setBpm(state.bpm - 1),
            child: SizedBox.fromSize(
              key: _dialKey,
              size: dialSize,
              child: RawGestureDetector(
                key: const Key('tempo-dial'),
                behavior: HitTestBehavior.opaque,
                gestures: {
                  // Claims the touch at once, but only when it lands on the knob,
                  // so the dial wins over an ancestor scroll view for knob drags
                  // while every other touch (ring, gap) scrolls or does nothing.
                  _KnobRecognizer:
                      GestureRecognizerFactoryWithHandlers<_KnobRecognizer>(
                        () => _KnobRecognizer(
                          accepts: (global) => _onKnob(global, dialSize),
                          onMove: (global) =>
                              _updateTempoFromGlobal(global, dialSize),
                        ),
                        (_) {},
                      ),
                  TapGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        TapGestureRecognizer
                      >(TapGestureRecognizer.new, (recognizer) {
                        recognizer.onTapUp = (details) {
                          if (TempoDialScale.isCenterPosition(
                            details.localPosition,
                            dialSize,
                          )) {
                            showTempoInputSheet(context);
                          }
                        };
                      }),
                },
                child: CustomPaint(
                  painter: TempoDialPainter(
                    bpm: state.bpm.toDouble(),
                    isPlaying: state.isPlaying,
                    trackColor: context.mp.surfaceOverlay,
                  ),
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            state.bpm.toString(),
                            style: MonoPulseTypography.displayLarge.copyWith(
                              fontSize: 64,
                              fontWeight: FontWeight.w700,
                              color: context.mp.textPrimary,
                            ),
                          ),
                          Text(
                            state.bpm >= 240 ? 'BPM · double-time?' : 'BPM',
                            style: MonoPulseTypography.bodyLarge.copyWith(
                              color: context.mp.textSecondary.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  final _dialKey = GlobalKey();

  /// Where the drag is, as an angle from the start of the scale. It is not
  /// wrapped at a full turn, so going on through the gap stays at that end.
  double _dragAngle = 0;

  Offset? _toLocal(Offset global) {
    final box = _dialKey.currentContext?.findRenderObject() as RenderBox?;
    return box?.globalToLocal(global);
  }

  bool _onKnob(Offset global, Size dialSize) {
    final local = _toLocal(global);
    if (local == null) return false;
    final bpm = ref.read(metronomeProvider).bpm;
    if (!TempoDialScale.isNearKnob(local, dialSize, bpm)) return false;
    _dragAngle = TempoDialScale.bpmToAngle(bpm) - TempoDialScale.startAngle;
    return true;
  }

  void _updateTempoFromGlobal(Offset global, Size dialSize) {
    final local = _toLocal(global);
    if (local != null) _updateTempoFromPosition(local, dialSize);
  }

  void _updateTempoFromPosition(Offset localPosition, Size dialSize) {
    final delta = localPosition - dialSize.center(Offset.zero);
    var turn =
        (math.atan2(delta.dy, delta.dx) -
            TempoDialScale.startAngle -
            _dragAngle) %
        (2 * math.pi);
    if (turn > math.pi) turn -= 2 * math.pi;
    _dragAngle += turn;

    // Off the ring (centre, far outside, gap) the tempo does not move.
    if (TempoDialScale.positionToBpm(localPosition, dialSize) == null) return;
    final newBpm = MetronomeTempoRange.clamp(
      MetronomeTempoRange.maximum * _dragAngle / TempoDialScale.sweepAngle,
    );

    final oldBpm = ref.read(metronomeProvider).bpm;
    if (newBpm == oldBpm) return;

    ref.read(metronomeProvider.notifier).setBpm(newBpm);
    if (oldBpm ~/ 5 != newBpm ~/ 5) {
      HapticFeedback.selectionClick();
    }
  }
}

/// Simplified Mono Pulse tempo dial: a thick grey track with an orange
/// progress arc filling from the start of the gauge to the current BPM, and a
/// white knob (orange ring) at the arc head. No tick labels — the centred BPM
/// readout carries the number (audit A6: "simplified dial").
class TempoDialPainter extends CustomPainter {
  TempoDialPainter({
    required this.bpm,
    required this.isPlaying,
    required this.trackColor,
  });
  final double bpm;
  final bool isPlaying;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2 - 14;
    final stroke = (radius * 0.16).clamp(10.0, 18.0);
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Grey track (full gauge sweep).
    final trackPaint = Paint()
      ..color = trackColor
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawArc(
      rect,
      TempoDialScale.startAngle,
      TempoDialScale.sweepAngle,
      false,
      trackPaint,
    );

    // Orange progress arc from the gauge start to the current BPM.
    final currentAngle = TempoDialScale.bpmToAngle(bpm);
    final progressSweep = currentAngle - TempoDialScale.startAngle;
    final progressPaint = Paint()
      ..color = MonoPulseColors.accentOrange
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    if (progressSweep > 0) {
      canvas.drawArc(
        rect,
        TempoDialScale.startAngle,
        progressSweep,
        false,
        progressPaint,
      );
    }

    // White knob with an orange ring at the arc head.
    final knob =
        center +
        Offset(math.cos(currentAngle), math.sin(currentAngle)) * radius;
    canvas.drawCircle(
      knob,
      stroke * 0.62,
      Paint()
        ..color = MonoPulseColors.accentOrange
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      knob,
      stroke * 0.42,
      Paint()
        ..color = MonoPulseColors.white
        ..style = PaintingStyle.fill,
    );
  }

  @override
  bool shouldRepaint(TempoDialPainter oldDelegate) {
    return bpm != oldDelegate.bpm ||
        isPlaying != oldDelegate.isPlaying ||
        trackColor != oldDelegate.trackColor;
  }
}

/// Wins the gesture arena on pointer-down when the touch is on the tempo knob
/// and then reports every move; ignores touches anywhere else.
class _KnobRecognizer extends OneSequenceGestureRecognizer {
  _KnobRecognizer({required this.accepts, required this.onMove});

  final bool Function(Offset global) accepts;
  final void Function(Offset global) onMove;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (!accepts(event.position)) return;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      onMove(event.position);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'tempo knob';
}
