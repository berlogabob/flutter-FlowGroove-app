import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/beat_mode.dart';
import '../../providers/data/metronome_provider.dart';
import '../../theme/mono_pulse_theme.dart';

/// Time Signature Block widget - Beat Modes with proper tap handling
class TimeSignatureBlock extends ConsumerStatefulWidget {
  const TimeSignatureBlock({super.key});

  @override
  ConsumerState<TimeSignatureBlock> createState() => _TimeSignatureBlockState();
}

class _TimeSignatureBlockState extends ConsumerState<TimeSignatureBlock> {
  /// The beat whose subdivisions the bottom row shows and edits.
  int _pickedBeat = 0;

  @override
  Widget build(BuildContext context) {
    final metronome = ref.watch(metronomeProvider.notifier);
    final state = ref.watch(metronomeProvider);
    final isPlaying = state.isPlaying;
    final currentBeat = state.currentBeat;
    final beats = state.accentBeats;
    final subdivisions = state.regularBeats;
    final beatModes = state.beatModes;
    final pickedBeat = math.min(_pickedBeat, beats - 1);

    // Adaptive sizing based on screen width
    final screenWidth = MediaQuery.of(context).size.width;
    final isSmallScreen = screenWidth < 375;

    // Dynamic sizing for compact layout
    final horizontalMargin = isSmallScreen
        ? MonoPulseSpacing.xs
        : MonoPulseSpacing.md;
    final blockPadding = isSmallScreen
        ? MonoPulseSpacing.sm
        : MonoPulseSpacing.lg;
    final rowSpacing = isSmallScreen ? 8.0 : MonoPulseSpacing.md;

    return Container(
      margin: EdgeInsets.symmetric(horizontal: horizontalMargin),
      decoration: BoxDecoration(
        color: context.mp.blackSurface,
        borderRadius: BorderRadius.circular(MonoPulseRadius.xlarge),
        border: Border.all(color: context.mp.borderSubtle),
      ),
      padding: EdgeInsets.all(blockPadding),
      child: Column(
        children: [
          // Top row - Beats
          _BeatsRow(
            count: beats,
            // Both strips tile on ONE grid sized by the larger row, so beat i
            // and subdivision i share a column. See [_StripMetrics]. F-019.
            gridCount: math.max(beats, subdivisions),
            currentBeat: isPlaying ? currentBeat : -1,
            subdivisions: subdivisions,
            beatModes: beatModes,
            isSmallScreen: isSmallScreen,
            pickedBeat: pickedBeat,
            onPick: (beatIndex) => setState(() => _pickedBeat = beatIndex),
            onToggleMode: (beatIndex, subdivisionIndex, mode) {
              HapticFeedback.lightImpact();
              // Cycle to next mode: normal → accent → silent → normal
              final nextMode = _cycleMode(mode);
              debugPrint(
                'Beat $beatIndex, Subdivision $subdivisionIndex: $mode → $nextMode',
              );
              metronome.setBeatMode(beatIndex, subdivisionIndex, nextMode);
            },
            onIncrement: () {
              HapticFeedback.lightImpact();
              if (beats < 12) {
                metronome.setAccentBeats(beats + 1);
              }
            },
            onDecrement: () {
              HapticFeedback.lightImpact();
              if (beats > 1) {
                metronome.setAccentBeats(beats - 1);
              }
            },
          ),
          SizedBox(height: rowSpacing),
          // Bottom row - Subdivisions
          _SubdivisionsRow(
            count: subdivisions,
            gridCount: math.max(beats, subdivisions),
            isPlaying: isPlaying,
            currentBeat: isPlaying ? currentBeat : -1,
            beat: pickedBeat,
            beatModes: beatModes,
            isSmallScreen: isSmallScreen,
            onToggleMode: (beatIndex, subdivisionIndex, mode) {
              HapticFeedback.lightImpact();
              final nextMode = _cycleMode(mode);
              debugPrint(
                'Beat $beatIndex, Subdivision $subdivisionIndex: $mode → $nextMode',
              );
              metronome.setBeatMode(beatIndex, subdivisionIndex, nextMode);
            },
            onIncrement: () {
              HapticFeedback.lightImpact();
              if (subdivisions < 12) {
                metronome.setRegularBeats(subdivisions + 1);
              }
            },
            onDecrement: () {
              HapticFeedback.lightImpact();
              if (subdivisions > 1) {
                metronome.setRegularBeats(subdivisions - 1);
              }
            },
          ),
        ],
      ),
    );
  }

  /// Cycle through modes: normal → accent → silent → normal
  BeatMode _cycleMode(BeatMode currentMode) {
    switch (currentMode) {
      case BeatMode.normal:
        return BeatMode.accent;
      case BeatMode.accent:
        return BeatMode.silent;
      case BeatMode.silent:
        return BeatMode.normal;
    }
  }
}

// ============================================================================
// CIRCLE STRIP LAYOUT
// ============================================================================

/// Maximum touch-target size for a single beat/subdivision circle.
const double _kMaxCircleContainer = 48;

/// Maximum used on narrow screens.
const double _kMaxCircleContainerSmall = 48;

/// Minimum tap-target extent (Material 48dp). The visible dot stays small, but
/// the touchable area is padded up to this so beat toggles aren't mis-tap-prone
/// when the strip shrinks to fit many beats (UX audit F-006).
const double _kMinTapTarget = 48;

/// Minimum tappable width for a circle cell. Longer strips wrap or scroll.
const double _kMinCircleContainer = 48;

/// Spacing between circles, used only by the (rare) scroll fallback. In the
/// normal fit-to-width layout each cell carries its own padding around the dot,
/// so spacing comes from the cells themselves.
const double _kCircleGap = MonoPulseSpacing.sm;

/// Computed layout for a horizontal strip of beat/subdivision circles.
///
/// `containerSize` is shrunk so that all circles fit the available width.
/// `needsScroll` is true only when even the floor cell size cannot fit every
/// circle, in which case the strip degrades to a
/// horizontal scroll view instead of clipping.
///
/// `count` is the SHARED grid count — max(beats, subdivisions) — not the number
/// of dots in the row being laid out. Both rows must compute from the same
/// number or their cells are different widths and nothing lines up vertically
/// (UX audit F-019 measured the resulting 3-4px near-misses).
///
/// ponytail: the cost of one grid is that cell width tracks the LARGER row, so
/// with 12 beats a lone subdivision dot renders as small as the beat dots
/// instead of filling the strip. That is the consistent behaviour, and the
/// >=48dp tap-target height (F-006) is unaffected. If a big lone subdivision
/// dot is ever wanted back, that is a deliberate break from the shared grid —
/// not a bug to quietly "fix".
class _StripMetrics {
  const _StripMetrics({required this.containerSize, required this.needsScroll});

  factory _StripMetrics.compute({
    required double availableWidth,
    required int count,
    required bool isSmallScreen,
  }) {
    final maxContainer = isSmallScreen
        ? _kMaxCircleContainerSmall
        : _kMaxCircleContainer;
    // Each cell already pads the dot, so the cell footprint is the unit that
    // must tile across the available width.
    final ideal = count > 0 ? availableWidth / count : maxContainer;
    final needsScroll = ideal < _kMinCircleContainer;
    final containerSize = ideal.clamp(_kMinCircleContainer, maxContainer);
    return _StripMetrics(
      containerSize: containerSize,
      needsScroll: needsScroll,
    );
  }

  final double containerSize;
  final bool needsScroll;
}

/// Lays out [children] as a strip: evenly spread when they fit, or a
/// wrap or horizontal scroll view when the metrics report `needsScroll`.
Widget _buildCircleStrip({
  required BuildContext context,
  required _StripMetrics metrics,
  required List<Widget> children,
  required Key scrollKey,
  bool wrapWhenNeeded = false,
}) {
  if (!metrics.needsScroll) {
    // MainAxisAlignment.start, not spaceEvenly: spaceEvenly divides the leftover
    // width by (children + 1), so a 4-dot row and a 1-dot row get different
    // offsets and land 3-4px apart. With a shared cell width, start-alignment
    // puts cell i at the same x in both rows. F-019.
    return Row(children: children);
  }

  if (wrapWhenNeeded) {
    // Keep every main beat fully visible and tappable on narrow screens.
    return Wrap(spacing: _kCircleGap, children: children);
  }

  final spaced = <Widget>[];
  for (var i = 0; i < children.length; i++) {
    spaced.add(children[i]);
    if (i < children.length - 1) {
      spaced.add(const SizedBox(width: _kCircleGap));
    }
  }

  return ClipRect(
    child: Theme(
      data: Theme.of(context).copyWith(
        scrollbarTheme: ScrollbarThemeData(
          thumbColor: WidgetStateProperty.all(context.mp.borderDefault),
          thickness: WidgetStateProperty.all(2),
          radius: const Radius.circular(MonoPulseRadius.handle),
        ),
      ),
      child: SingleChildScrollView(
        key: scrollKey,
        scrollDirection: Axis.horizontal,
        child: Row(children: spaced),
      ),
    ),
  );
}

// ============================================================================
// BEATS ROW (Top Row)
// ============================================================================
class _BeatsRow extends StatelessWidget {
  const _BeatsRow({
    required this.count,
    required this.gridCount,
    required this.subdivisions,
    required this.beatModes,
    required this.onToggleMode,
    required this.onIncrement,
    required this.onDecrement,
    required this.pickedBeat,
    required this.onPick,
    this.currentBeat = -1,
    this.isSmallScreen = false,
  });
  final int count;

  /// Cell count driving the shared column grid — max(beats, subdivisions), not
  /// this row's own [count]. See the note on [_StripMetrics].
  final int gridCount;
  final int currentBeat;
  final int pickedBeat;
  final ValueChanged<int> onPick;
  final int subdivisions;
  final List<List<BeatMode>> beatModes;
  final void Function(int, int, BeatMode) onToggleMode;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final bool isSmallScreen;

  @override
  Widget build(BuildContext context) {
    final buttonSpacing = isSmallScreen
        ? MonoPulseSpacing.sm
        : MonoPulseSpacing.md;
    final addBtnSpacing = isSmallScreen
        ? MonoPulseSpacing.xs
        : MonoPulseSpacing.sm;
    const buttonSize = 48.0;

    return Row(
      children: [
        _BeatButton(
          key: const Key('main-beats-decrement'),
          semanticLabel: 'Remove beat',
          icon: Icons.remove,
          onTap: count > 1 ? onDecrement : null,
          isSmallScreen: isSmallScreen,
        ),
        SizedBox(width: buttonSpacing),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final metrics = _StripMetrics.compute(
                availableWidth: constraints.maxWidth,
                count: gridCount,
                isSmallScreen: isSmallScreen,
              );
              return _buildCircleStrip(
                context: context,
                metrics: metrics,
                scrollKey: const Key('main-beat-strip-scroll'),
                wrapWhenNeeded: true,
                children: List.generate(count, (beatIndex) {
                  // Mode for the first subdivision of this beat (for display).
                  final mode =
                      beatIndex < beatModes.length &&
                          beatModes[beatIndex].isNotEmpty
                      ? beatModes[beatIndex][0]
                      : BeatMode.normal;

                  final isBeatActive =
                      currentBeat >= 0 &&
                      subdivisions > 0 &&
                      (currentBeat ~/ subdivisions) == beatIndex;

                  return _BeatModeCircle(
                    key: Key('main_beat_dot_$beatIndex'),
                    semanticLabel: 'Main beat ${beatIndex + 1}',
                    isActive: isBeatActive,
                    mode: mode,
                    containerSize: metrics.containerSize,
                    isSelected: beatIndex == pickedBeat,
                    onTap: () {
                      onPick(beatIndex);
                      onToggleMode(beatIndex, 0, mode);
                    },
                    onLongPress: () => onPick(beatIndex),
                    isSmallScreen: isSmallScreen,
                  );
                }),
              );
            },
          ),
        ),
        SizedBox(width: addBtnSpacing),
        _BeatButton(
          key: const Key('main-beats-increment'),
          semanticLabel: 'Add beat',
          semanticValue: '$count',
          icon: Icons.add,
          onTap: count < 12 ? onIncrement : null,
          badgeCount: count,
          isSmallScreen: isSmallScreen,
          buttonSize: buttonSize,
        ),
      ],
    );
  }
}

// ============================================================================
// SUBDIVISIONS ROW (Bottom Row)
// ============================================================================
class _SubdivisionsRow extends StatelessWidget {
  const _SubdivisionsRow({
    required this.count,
    required this.gridCount,
    required this.isPlaying,
    required this.currentBeat,
    required this.beat,
    required this.beatModes,
    required this.onToggleMode,
    required this.onIncrement,
    required this.onDecrement,
    this.isSmallScreen = false,
  });
  final int count;

  /// See [_BeatsRow.gridCount] — both rows must be passed the same value.
  final int gridCount;
  final bool isPlaying;
  final int currentBeat;

  /// The picked main beat, playing or not.
  final int beat;
  final List<List<BeatMode>> beatModes;
  final void Function(int, int, BeatMode) onToggleMode;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;
  final bool isSmallScreen;

  @override
  Widget build(BuildContext context) {
    final buttonSpacing = isSmallScreen
        ? MonoPulseSpacing.sm
        : MonoPulseSpacing.md;
    final addBtnSpacing = isSmallScreen
        ? MonoPulseSpacing.xs
        : MonoPulseSpacing.sm;
    const buttonSize = 48.0;

    return Row(
      children: [
        _BeatButton(
          key: const Key('subdivisions-decrement'),
          semanticLabel: 'Remove subdivision',
          icon: Icons.remove,
          onTap: count > 1 ? onDecrement : null,
          isSmallScreen: isSmallScreen,
        ),
        SizedBox(width: buttonSpacing),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final metrics = _StripMetrics.compute(
                availableWidth: constraints.maxWidth,
                count: gridCount,
                isSmallScreen: isSmallScreen,
              );
              return _buildCircleStrip(
                context: context,
                metrics: metrics,
                scrollKey: const Key('subdivision-strip-scroll'),
                children: List.generate(count, (subdivisionIndex) {
                  // Mode for this subdivision of the picked beat.
                  final mode =
                      beat < beatModes.length &&
                          subdivisionIndex < beatModes[beat].length
                      ? beatModes[beat][subdivisionIndex]
                      : BeatMode.normal;

                  final isSubdivisionActive =
                      isPlaying &&
                      currentBeat >= 0 &&
                      (currentBeat % count) == subdivisionIndex;

                  return _BeatModeCircle(
                    key: Key('subdivision_dot_$subdivisionIndex'),
                    semanticLabel: 'Subdivision ${subdivisionIndex + 1}',
                    isActive: isSubdivisionActive,
                    mode: mode,
                    containerSize: metrics.containerSize,
                    onTap: () => onToggleMode(beat, subdivisionIndex, mode),
                    isSmallScreen: isSmallScreen,
                  );
                }),
              );
            },
          ),
        ),
        SizedBox(width: addBtnSpacing),
        _BeatButton(
          key: const Key('subdivisions-increment'),
          semanticLabel: 'Add subdivision',
          semanticValue: '$count',
          icon: Icons.add,
          onTap: count < 12 ? onIncrement : null,
          badgeCount: count,
          isSmallScreen: isSmallScreen,
          buttonSize: buttonSize,
        ),
      ],
    );
  }
}

// ============================================================================
// BEAT MODE CIRCLE (TAPPABLE) — Mono Pulse audit A5
// ============================================================================
// Tinted fill + bright ring + per-state glyph so Normal / Accent / Silent read
// at a glance instead of blurring into muddy solid fills. The currently-playing
// cell intensifies to a solid fill + glow.
//
// Shared by both the main-beat strip and the subdivision strip (they previously
// duplicated identical color/indicator logic).

/// Resolved visuals for one beat-mode cell.
class _BeatCellStyle {
  const _BeatCellStyle({
    required this.fill,
    required this.ring,
    required this.glyphColor,
    this.glyph,
  });

  final Color fill;
  final Color ring;
  final Color glyphColor;

  /// Glyph for Accent (★) / Silent (⊘). Normal uses a small filled dot instead.
  final IconData? glyph;
}

_BeatCellStyle _beatCellStyle(
  BuildContext context,
  BeatMode mode,
  bool isActive,
) {
  switch (mode) {
    case BeatMode.normal:
      return isActive
          ? _BeatCellStyle(
              fill: MonoPulseColors.beatModeNormalBright,
              ring: MonoPulseColors.beatModeNormalBright,
              glyphColor: context.mp.black,
            )
          : const _BeatCellStyle(
              fill: MonoPulseColors.accentOrange15,
              ring: MonoPulseColors.beatModeNormal,
              glyphColor: MonoPulseColors.beatModeNormal,
            );
    case BeatMode.accent:
      return isActive
          ? _BeatCellStyle(
              fill: MonoPulseColors.beatModeAccentBright,
              ring: MonoPulseColors.beatModeAccentBright,
              glyphColor: context.mp.black,
              glyph: Icons.star,
            )
          : _BeatCellStyle(
              fill: MonoPulseColors.beatModeAccent.withValues(alpha: 0.16),
              ring: MonoPulseColors.beatModeAccentBright,
              glyphColor: MonoPulseColors.beatModeAccentBright,
              glyph: Icons.star,
            );
    case BeatMode.silent:
      // ponytail: solid grey ring, not the doc's dashed ring — a dashed circle
      // needs a CustomPainter; the ⊘ glyph already reads as "muted". Swap to a
      // dashed-border painter if the dashed look is specifically wanted.
      return _BeatCellStyle(
        fill: MonoPulseColors.transparent,
        ring: context.mp.textDisabled,
        glyphColor: context.mp.textDisabled,
        glyph: Icons.block,
      );
  }
}

class _BeatModeCircle extends StatelessWidget {
  const _BeatModeCircle({
    required this.isActive,
    required this.mode,
    required this.containerSize,
    required this.semanticLabel,
    super.key,
    this.onTap,
    this.onLongPress,
    this.isSelected,
    this.isSmallScreen = false,
  });

  final bool isActive;
  final BeatMode mode;
  final double containerSize;
  final String semanticLabel;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool? isSelected;
  final bool isSmallScreen;

  @override
  Widget build(BuildContext context) {
    // Visible cell scales with the container but never exceeds the design size.
    final circleSize = math
        .min(isSmallScreen ? 16.0 : 20.0, containerSize - 8)
        .clamp(8.0, 20.0);
    final style = _beatCellStyle(context, mode, isActive);

    return Semantics(
      label: semanticLabel,
      value: mode.name.replaceRange(0, 1, mode.name[0].toUpperCase()),
      button: true,
      enabled: onTap != null,
      selected: isSelected,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: containerSize,
          // Width tiles to fit every beat, but the tap target stays >=48dp tall
          // (the row is already this tall from the +/- buttons). F-006.
          height: math.max(containerSize, _kMinTapTarget),
          child: Stack(
            alignment: Alignment.center,
            children: [
              // The line under the picked beat, 4 dp below its dot. It only
              // changes color, so its place is always kept (S1).
              if (isSelected != null)
                Padding(
                  padding: EdgeInsets.only(
                    top: circleSize + MonoPulseSpacing.md,
                  ),
                  child: Container(
                    key: const Key('picked_beat_line'),
                    width: MonoPulseSpacing.lg,
                    height: MonoPulseSpacing.xs,
                    decoration: BoxDecoration(
                      color: isSelected!
                          ? context.mp.textPrimary
                          : MonoPulseColors.transparent,
                      borderRadius: BorderRadius.circular(
                        MonoPulseRadius.handle,
                      ),
                    ),
                  ),
                ),
              AnimatedContainer(
                duration: MonoPulseAnimation.durationShort,
                curve: MonoPulseAnimation.curveCustom,
                width: circleSize,
                height: circleSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: style.fill,
                  border: Border.all(color: style.ring, width: 2),
                  boxShadow: isActive
                      ? [
                          BoxShadow(
                            color: style.ring.withValues(alpha: 0.6),
                            blurRadius: 12,
                            spreadRadius: 2,
                          ),
                        ]
                      : const [],
                ),
                child: Transform.scale(
                  scale: isActive ? 1.08 : 1.0,
                  child: _glyph(style, circleSize),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _glyph(_BeatCellStyle style, double circleSize) {
    if (style.glyph != null) {
      return Center(
        child: Icon(
          style.glyph,
          size: circleSize * 0.6,
          color: style.glyphColor,
        ),
      );
    }
    // Normal: a small centered dot (·).
    final dot = (circleSize * 0.28).clamp(4.0, 7.0);
    return Center(
      child: Container(
        width: dot,
        height: dot,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: style.glyphColor,
        ),
      ),
    );
  }
}

// ============================================================================
// BEAT BUTTON (Plus/Minus)
// ============================================================================
class _BeatButton extends StatelessWidget {
  const _BeatButton({
    required this.icon,
    required this.semanticLabel,
    this.semanticValue,
    super.key,
    this.onTap,
    this.badgeCount = 0,
    this.isSmallScreen = false,
    this.buttonSize,
  });
  final IconData icon;
  final String semanticLabel;
  final String? semanticValue;
  final VoidCallback? onTap;

  /// Shown as a small badge on the button when greater than zero. Used so the
  /// total beat/subdivision count stays visible even when the strip scrolls.
  final int badgeCount;
  final bool isSmallScreen;
  final double? buttonSize;

  @override
  Widget build(BuildContext context) {
    // Smaller buttons on small screens
    final size = buttonSize ?? 48.0;
    final iconSize = isSmallScreen ? 16.0 : 20.0;
    final badgeSize = isSmallScreen ? 14.0 : 18.0;
    final badgeFontSize = isSmallScreen ? 8.0 : 10.0;
    final showBadge = badgeCount > 0;

    final button = GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(
          child: AnimatedContainer(
            duration: MonoPulseAnimation.durationShort,
            curve: MonoPulseAnimation.curveCustom,
            width: size - 8,
            height: size - 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: onTap != null
                  ? context.mp.blackElevated
                  : context.mp.borderSubtle,
              border: Border.all(
                color: onTap != null
                    ? context.mp.borderDefault
                    : context.mp.borderSubtle,
                width: 1.5,
              ),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(
                  child: Icon(
                    icon,
                    size: iconSize,
                    color: onTap != null
                        ? context.mp.textSecondary
                        : context.mp.textTertiary,
                  ),
                ),
                if (showBadge)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      width: badgeSize,
                      height: badgeSize,
                      decoration: BoxDecoration(
                        color: MonoPulseColors.accentOrange,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: context.mp.blackSurface,
                          width: 1.5,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          '$badgeCount',
                          style: TextStyle(
                            fontSize: badgeFontSize,
                            fontWeight: FontWeight.bold,
                            color: context.mp.black,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    return Semantics(
      container: true,
      label: semanticLabel,
      value: semanticValue,
      button: true,
      enabled: onTap != null,
      onTap: onTap,
      excludeSemantics: true,
      child: button,
    );
  }
}
