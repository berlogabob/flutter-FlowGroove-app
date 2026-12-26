part of '../practice_regions_screen.dart';

/// The sheet that moves one boundary by milliseconds.
extension _FineTuneSheet on _PracticeRegionsScreenState {
  /// [loop] is the slice run whose join matters (default: the selection when
  /// it touches this marker, else the slice ending here).
  Future<void> _fineTune(int boundaryIndex, {(int, int)? loop}) async {
    if (!_canEdit) return;
    final pcm = await _ensurePcm();
    if (!mounted || !_canEdit) return;
    final grid = _entry.grid;
    var ms = _entry.regions[boundaryIndex].endMs;
    var dragMs = ms.toDouble();
    var snap = BoundarySnap.off;
    var beatMode = false;
    var jogAngle = 0.0;
    var jogPendingMs = 0.0;
    var detentAngle = 0.0;
    var previousAngle = 0.0;
    Duration? previousTime;
    final beatMs = grid == null ? null : grid.barMs / grid.beatsPerBar;
    int constrain(int value) =>
        moveBoundary(_entry.regions, boundaryIndex, value)[boundaryIndex].endMs;
    int snapped(int value) => constrain(switch (snap) {
      BoundarySnap.off => value,
      BoundarySnap.bar => grid!.snap(value, durationMs: _durationMs),
      BoundarySnap.beat => snapToBeat(grid!, value, durationMs: _durationMs),
      BoundarySnap.zeroCrossing => zeroCrossingNear(pcm!, 22050, value),
    });
    final selection = _selection;
    final seamLoop =
        loop ??
        (selection != null &&
                (selection.$2 == boundaryIndex ||
                    selection.$1 == boundaryIndex + 1)
            ? selection
            : (boundaryIndex, boundaryIndex));
    var seamOn = false;
    var seamMs = -1;
    Timer? seamDebounce;
    void playSeam() {
      final regions = moveBoundary(_entry.regions, boundaryIndex, ms);
      unawaited(
        _loopSeam(regions[seamLoop.$1].startMs, regions[seamLoop.$2].endMs),
      );
    }

    final result = await showAppSheet<int>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, sheetSetState) {
          // Re-loop the seam once the marker settles after a change.
          if (seamOn && ms != seamMs) {
            seamMs = ms;
            seamDebounce?.cancel();
            seamDebounce = Timer(const Duration(milliseconds: 250), playSeam);
          }
          void nudge(int delta) =>
              sheetSetState(() => ms = snapped(ms + delta));
          return Padding(
            padding: EdgeInsets.only(
              left: MonoPulseSpacing.lg,
              right: MonoPulseSpacing.lg,
              bottom:
                  MediaQuery.viewInsetsOf(context).bottom + MonoPulseSpacing.lg,
            ),
            child: SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Fine-tune M${boundaryIndex + 1}',
                      style: MonoPulseTypography.titleLarge,
                    ),
                    Text(
                      _preciseTime(ms),
                      style: MonoPulseTypography.titleMedium,
                    ),
                    if (pcm != null && pcm.isNotEmpty)
                      LayoutBuilder(
                        builder: (context, constraints) {
                          return GestureDetector(
                            onHorizontalDragStart: (_) =>
                                dragMs = ms.toDouble(),
                            onHorizontalDragUpdate: (details) =>
                                sheetSetState(() {
                                  dragMs +=
                                      details.delta.dx *
                                      2000 /
                                      constraints.maxWidth;
                                  ms = constrain(dragMs.round());
                                }),
                            onHorizontalDragEnd: (_) =>
                                sheetSetState(() => ms = snapped(ms)),
                            child: CustomPaint(
                              size: Size(constraints.maxWidth, 140),
                              painter: _BoundaryWaveformPainter(
                                pcm: pcm,
                                boundaryMs: ms,
                              ),
                            ),
                          );
                        },
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Semantics(
                          label: 'Jog wheel',
                          child: GestureDetector(
                            key: const ValueKey('marker-jog-wheel'),
                            behavior: HitTestBehavior.opaque,
                            onPanStart: (details) {
                              final offset =
                                  details.localPosition - const Offset(80, 80);
                              previousAngle = math.atan2(offset.dy, offset.dx);
                              previousTime = details.sourceTimeStamp;
                              jogPendingMs = 0;
                              detentAngle = 0;
                            },
                            onPanUpdate: (details) {
                              final offset =
                                  details.localPosition - const Offset(80, 80);
                              final angle = math.atan2(offset.dy, offset.dx);
                              final delta = math.atan2(
                                math.sin(angle - previousAngle),
                                math.cos(angle - previousAngle),
                              );
                              final time = details.sourceTimeStamp;
                              final elapsed =
                                  time != null && previousTime != null
                                  ? (time - previousTime!).inMicroseconds /
                                        1000000
                                  : 0.0;
                              previousAngle = angle;
                              previousTime = time;
                              sheetSetState(() {
                                jogAngle += delta;
                                jogPendingMs += jogDeltaMs(
                                  delta,
                                  elapsed > 0 ? delta / elapsed : 0,
                                  beatMode: beatMode,
                                  beatMs: beatMs,
                                );
                                final step = beatMode
                                    ? (jogPendingMs / beatMs!).truncate() *
                                          beatMs
                                    : jogPendingMs.roundToDouble();
                                jogPendingMs -= step;
                                ms = constrain(ms + step.round());
                                detentAngle += delta;
                                final detents = (detentAngle / (math.pi / 12))
                                    .truncate();
                                detentAngle -= detents * (math.pi / 12);
                                for (var i = 0; i < detents.abs(); i++) {
                                  unawaited(HapticFeedback.selectionClick());
                                }
                              });
                            },
                            onPanEnd: (_) {
                              sheetSetState(() => ms = snapped(ms));
                              if (_loaded && !seamOn) {
                                unawaited(
                                  _audition(ms, preRollMs: 0, windowMs: 300),
                                );
                              }
                            },
                            child: CustomPaint(
                              size: const Size(160, 160),
                              painter: _JogWheelPainter(
                                angle: jogAngle,
                                surface: context.mp.blackSurface,
                                outline: context.mp.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: MonoPulseSpacing.sm),
                        Column(
                          children: [
                            for (final mode in [false, if (grid != null) true])
                              ChoiceChip(
                                label: Text(mode ? 'beat' : 'ms'),
                                selected: beatMode == mode,
                                onSelected: (_) => sheetSetState(() {
                                  beatMode = mode;
                                  jogPendingMs = 0;
                                }),
                              ),
                          ],
                        ),
                      ],
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final delta in [-10, -1, 1, 10])
                            TextButton(
                              onPressed: () => nudge(delta),
                              child: Text(
                                '${delta > 0 ? '+' : '−'}${delta.abs()} ms',
                              ),
                            ),
                          if (grid != null)
                            for (final direction in [-1, 1])
                              TextButton(
                                onPressed: () => nudge(
                                  (direction * grid.barMs / grid.beatsPerBar)
                                      .round(),
                                ),
                                child: Text(
                                  '${direction > 0 ? '+' : '−'}1 beat',
                                ),
                              ),
                        ],
                      ),
                    ),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SegmentedButton<BoundarySnap>(
                        segments: [
                          const ButtonSegment(
                            value: BoundarySnap.off,
                            label: Text('Off'),
                          ),
                          ButtonSegment(
                            value: BoundarySnap.bar,
                            label: const Text('Bar'),
                            enabled: grid != null,
                          ),
                          ButtonSegment(
                            value: BoundarySnap.beat,
                            label: const Text('Beat'),
                            enabled: grid != null,
                          ),
                          ButtonSegment(
                            value: BoundarySnap.zeroCrossing,
                            label: const Text('Zero crossing'),
                            enabled: pcm != null && pcm.isNotEmpty,
                          ),
                        ],
                        selected: {snap},
                        onSelectionChanged: (value) =>
                            sheetSetState(() => snap = value.single),
                      ),
                    ),
                    // Wraps rather than overflowing on a narrow or large-text screen.
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: _loaded && !seamOn
                                  ? () => _audition(ms)
                                  : null,
                              child: const Text('Audition'),
                            ),
                            FilterChip(
                              key: const ValueKey('loop-seam'),
                              label: const Text('Loop seam'),
                              selected: seamOn,
                              onSelected: _loaded
                                  ? (on) => sheetSetState(() {
                                      seamOn = on;
                                      seamMs = ms;
                                      seamDebounce?.cancel();
                                      if (on) {
                                        playSeam();
                                      } else {
                                        _seam = null;
                                        unawaited(_player.pause());
                                      }
                                    })
                                  : null,
                            ),
                          ],
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(sheetContext, ms),
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    seamDebounce?.cancel();
    final seamed = seamOn;
    _seam = null;
    if (seamed) await _player.pause();
    if (mounted && result != null) {
      await _changeRegions(moveBoundary(_entry.regions, boundaryIndex, result));
    }
    // Hand the edited loop back to practice, ready to play.
    if (mounted && seamed) _selectRegions(seamLoop);
  }
}

/// Paint in file coordinates even while just_audio plays a relative clip.
class _JogWheelPainter extends CustomPainter {
  _JogWheelPainter({
    required this.angle,
    required this.surface,
    required this.outline,
  });

  final double angle;
  final Color surface;
  final Color outline;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 4;
    canvas.drawCircle(center, radius, Paint()..color = surface);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final direction = Offset(math.sin(angle), -math.cos(angle));
    canvas.drawLine(
      center + direction * (radius - 20),
      center + direction * (radius - 4),
      Paint()
        ..color = MonoPulseColors.accentOrange
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_JogWheelPainter oldDelegate) =>
      angle != oldDelegate.angle ||
      surface != oldDelegate.surface ||
      outline != oldDelegate.outline;
}

/// Two seconds of PCM, reduced to a min/max envelope per pixel column.
class _BoundaryWaveformPainter extends CustomPainter {
  const _BoundaryWaveformPainter({required this.pcm, required this.boundaryMs});

  final Int16List pcm;
  final int boundaryMs;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    final wave = Paint()
      ..color = MonoPulseColors.accentOrange.withValues(alpha: 0.6);
    final start = (boundaryMs - 1000) * 22050 / 1000;
    final samplesPerPixel = 2 * 22050 / size.width;
    for (var x = 0; x < size.width.ceil(); x++) {
      final from = (start + x * samplesPerPixel).floor().clamp(0, pcm.length);
      final to = (start + (x + 1) * samplesPerPixel).ceil().clamp(
        0,
        pcm.length,
      );
      if (from >= to) continue;
      var low = pcm[from];
      var high = low;
      for (var i = from + 1; i < to; i++) {
        if (pcm[i] < low) low = pcm[i];
        if (pcm[i] > high) high = pcm[i];
      }
      canvas.drawLine(
        Offset(x.toDouble(), size.height / 2 - high / 32768 * size.height / 2),
        Offset(x.toDouble(), size.height / 2 - low / 32768 * size.height / 2),
        wave,
      );
    }
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, size.height),
      Paint()
        ..color = MonoPulseColors.accentOrange
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _BoundaryWaveformPainter oldDelegate) =>
      pcm != oldDelegate.pcm || boundaryMs != oldDelegate.boundaryMs;
}
