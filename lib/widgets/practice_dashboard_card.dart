import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/practice_stats_provider.dart';
import '../theme/mono_pulse_theme.dart';

/// Today's date for the weekday strip; tests pin it so renders do not change day to day.
@visibleForTesting
DateTime Function() practiceCardNow = DateTime.now;

/// Home dashboard card (#133): this week's practice minutes + streak with a
/// 7-day mini bar chart, computed from the metronome session log. Tapping
/// opens the Practice screen (unless [tappable] is false — the Practice
/// screen reuses the card as its own header).
class PracticeDashboardCard extends ConsumerWidget {
  const PracticeDashboardCard({super.key, this.tappable = true});

  final bool tappable;

  // Single-series chart with an emphasis accent (dataviz-validated pair):
  // today = brand orange, past days = quiet warm sand; both >= 3:1 on the
  // dark surface, deltaE 19 apart. Today is also encoded by position
  // (rightmost) and its highlighted weekday letter — never color alone.
  static const _todayBar = MonoPulseColors.accentOrange;
  static const _pastBar = MonoPulseColors.chartWarmSecondary;

  static String formatMinutes(int seconds) {
    // Show real seconds for sub-minute sessions instead of a misleading "0 min"
    // (UX audit F-020: short metronome runs used to all read "0 min").
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    if (minutes < 60) return '$minutes min';
    return '${minutes ~/ 60}h ${minutes % 60}m';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(practiceStatsProvider);

    final card = Card(
      child: InkWell(
        onTap: tappable ? () => context.pushNamed('practice') : null,
        borderRadius: BorderRadius.circular(MonoPulseRadius.large),
        child: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          child: statsAsync.when(
            data: (stats) {
              final bars = _WeekBars(dailySeconds: stats.dailySeconds);
              // With large text the chart leaves the headline no room.
              if (MediaQuery.textScalerOf(context).scale(1) > 1.5) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _headline(context, stats),
                    const SizedBox(height: MonoPulseSpacing.sm),
                    bars,
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: _headline(context, stats)),
                  const SizedBox(width: MonoPulseSpacing.lg),
                  bars,
                ],
              );
            },
            loading: () => Text(
              'Loading practice…',
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
            error: (_, _) => Text(
              'Unable to load practice',
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );

    return Semantics(
      label: statsAsync.when(
        data: (stats) => stats.isEmptyWeek
            ? tappable
                  ? 'No practice yet this week. View progress.'
                  : 'No practice yet this week. Start the metronome to log time.'
            : 'Practiced ${formatMinutes(stats.totalSecondsThisWeek)} this '
                  'week across ${stats.sessionCountThisWeek} sessions, '
                  '${stats.streakDays} day streak.',
        loading: () => 'Loading practice…',
        error: (_, _) => 'Unable to load practice',
      ),
      button: tappable,
      child: card,
    );
  }

  Widget _headline(BuildContext context, PracticeStats stats) {
    if (stats.isEmptyWeek) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'This week',
            style: MonoPulseTypography.bodySmall.copyWith(
              color: context.mp.textSecondary,
            ),
          ),
          const SizedBox(height: MonoPulseSpacing.xxs),
          const Text('No practice yet', style: MonoPulseTypography.titleMedium),
          if (tappable)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'View progress',
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textPrimary.withValues(alpha: 0.85),
                  ),
                ),
                const Icon(Icons.chevron_right, size: 16),
              ],
            ),
          if (!tappable)
            Text(
              'Start the metronome to log time',
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'This week',
          style: MonoPulseTypography.bodySmall.copyWith(
            color: context.mp.textSecondary,
          ),
        ),
        const SizedBox(height: MonoPulseSpacing.xxs),
        Text(
          formatMinutes(stats.totalSecondsThisWeek),
          style: MonoPulseTypography.headlineLarge.copyWith(
            color: context.mp.textPrimary,
          ),
        ),
        const SizedBox(height: MonoPulseSpacing.xxs),
        Text(
          [
            '${stats.sessionCountThisWeek} '
                'session${stats.sessionCountThisWeek == 1 ? '' : 's'}',
            if (stats.streakDays > 1) '${stats.streakDays}-day streak 🔥',
          ].join(' · '),
          style: MonoPulseTypography.bodySmall.copyWith(
            color: context.mp.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _WeekBars extends StatelessWidget {
  const _WeekBars({required this.dailySeconds});

  final List<int> dailySeconds;

  static const _chartHeight = 44.0;
  static const _barWidth = 10.0;

  @override
  Widget build(BuildContext context) {
    final maxSeconds = dailySeconds.fold<int>(0, (m, v) => v > m ? v : m);
    final today = practiceCardNow().weekday; // 1=Mon..7=Sun
    const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    // A day is as wide as its letter grows; the bar stays 10 wide.
    final scaler = MediaQuery.textScalerOf(context);
    // Above 1.15, the app's own widening for big phones.
    final slot = scaler.scale(1) > 1.15
        ? scaler.scale(MonoPulseTypography.labelSmall.fontSize!)
        : _barWidth;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (var i = 0; i < 7; i++) ...[
              if (i > 0)
                const SizedBox(
                  width: MonoPulseSpacing.xxs,
                ), // surface gap between bars
              SizedBox(
                width: slot,
                child: Center(child: _bar(context, i, maxSeconds)),
              ),
            ],
          ],
        ),
        const SizedBox(height: MonoPulseSpacing.xxs),
        Row(
          children: [
            for (var i = 0; i < 7; i++) ...[
              if (i > 0) const SizedBox(width: MonoPulseSpacing.xxs),
              SizedBox(
                width: slot,
                child: Text(
                  // dailySeconds is oldest→today; today is index 6. Dart's %
                  // is non-negative for a positive divisor.
                  letters[(today - 1 - (6 - i)) % 7],
                  textAlign: TextAlign.center,
                  style: MonoPulseTypography.labelSmall.copyWith(
                    color: i == 6
                        ? MonoPulseColors.accentOrange
                        : context.mp.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _bar(BuildContext context, int index, int maxSeconds) {
    final seconds = dailySeconds[index];
    // Zero days keep a 2px baseline stub so the week reads as 7 slots.
    final height = maxSeconds == 0 || seconds == 0
        ? 2.0
        : (_chartHeight * seconds / maxSeconds).clamp(2.0, _chartHeight);
    return Container(
      width: _barWidth,
      height: height,
      decoration: BoxDecoration(
        color: seconds == 0
            ? context.mp.borderDefault
            : index == 6
            ? PracticeDashboardCard._todayBar
            : PracticeDashboardCard._pastBar,
        // Rounded data-end only; flat at the baseline.
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(MonoPulseRadius.xsmall),
        ),
      ),
    );
  }
}
