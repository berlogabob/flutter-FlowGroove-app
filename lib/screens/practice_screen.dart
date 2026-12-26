import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/metronome_session.dart';
import '../providers/data/data_providers.dart';
import '../providers/homework_provider.dart';
import '../providers/practice_stats_provider.dart';
import '../services/analytics_service.dart';
import '../theme/mono_pulse_theme.dart';
import '../widgets/practice_dashboard_card.dart';
import '../widgets/practice_resume_card.dart';
import '../widgets/section_header.dart';
import '../widgets/tools/tool_scaffold.dart';

/// Progress journal (#133): the workbook-lite — weekly stats, where the
/// time went per song, homework (open Song Lab tasks across the library),
/// and the session logbook. Exercises/goals wait for the teacher-workbook
/// vision (AUDIT_addition.md); mood/reflection lives in Song Lab notes.
class PracticeScreen extends ConsumerWidget {
  const PracticeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statsAsync = ref.watch(practiceStatsProvider);
    final stats = statsAsync.asData?.value ?? PracticeStats.empty;
    final sessionsAsync = ref.watch(practiceSessionsProvider);
    // Known once the list has been read.
    final unreadable = sessionsAsync.hasValue
        ? ref.read(metronomeSessionRepositoryProvider).unreadableCount
        : 0;
    final homeworkAsync = ref.watch(myHomeworkProvider);
    final songsAsync = ref.watch(songsProvider);
    // Band songs are not in the personal library: they go by the title stored
    // with the newest session (the list is newest first).
    final titles = <String, String>{
      if (sessionsAsync.value case final sessions?)
        for (final s in sessions.reversed)
          if (s.songId case final id?)
            if (s.songTitle?.trim() case final title? when title.isNotEmpty)
              id: title,
      if (songsAsync.value case final songs?)
        for (final s in songs) s.id: s.title,
    };
    final missingTitle = songsAsync.hasError || sessionsAsync.hasFailed
        ? 'Song unavailable'
        : songsAsync.hasValue && sessionsAsync.hasValue
        ? 'Removed song'
        : 'Loading song…';

    return ToolScreenScaffold(
      title: 'Practice',
      mainWidget: ListView(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        children: [
          const _LogOnce(_logPracticeOpened),
          const PracticeResumeCard(replaceRoute: true),
          FilledButton.icon(
            onPressed: () => context.pushNamed('metronome'),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start practice'),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          if (statsAsync.hasFailed)
            ..._failed(
              context,
              'Unable to load practice',
              () => ref.invalidate(practiceStatsProvider),
            )
          else
            const PracticeDashboardCard(tappable: false),
          if (!stats.isEmptyWeek) ...[
            const SizedBox(height: MonoPulseSpacing.lg),
            _sectionTitle(context, 'Practice time by song'),
            _TimePerSong(
              stats: stats,
              titles: titles,
              missingTitle: missingTitle,
            ),
          ],
          const SizedBox(height: MonoPulseSpacing.lg),
          _sectionTitle(context, 'Homework'),
          ..._list(
            context,
            homeworkAsync,
            loading: 'Loading homework…',
            failed: 'Unable to load homework',
            retry: () => ref.invalidate(myHomeworkProvider),
            data: (homework) => homework.isEmpty
                ? [
                    _quietText(
                      context,
                      'Nothing open. Open a song, then its Lab tab, to add tasks.',
                    ),
                  ]
                : [
                    for (final item in homework.take(10))
                      _homeworkRow(context, item),
                  ],
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          _sectionTitle(context, 'Tools'),
          Column(
            children: [
              _quickStartButton(
                context,
                icon: Icons.speed,
                label: 'Metronome',
                route: 'metronome',
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
              _quickStartButton(
                context,
                icon: Icons.tune,
                label: 'Tuner',
                route: 'tuner',
              ),
              const SizedBox(height: MonoPulseSpacing.sm),
              _quickStartButton(
                context,
                icon: Icons.mic,
                label: 'Recorder',
                route: 'recorder',
              ),
            ],
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          _sectionTitle(context, 'Recent sessions'),
          ..._list(
            context,
            sessionsAsync,
            loading: 'Loading sessions…',
            failed: 'Unable to load sessions',
            retry: () => ref.invalidate(practiceSessionsProvider),
            data: (sessions) => sessions.isEmpty
                ? [
                    _quietText(
                      context,
                      'No sessions yet — every metronome run lands here '
                      'automatically.',
                    ),
                  ]
                : _logbook(
                    context,
                    sessions.take(30).toList(),
                    titles,
                    missingTitle,
                  ),
          ),
          if (unreadable > 0)
            _quietText(
              context,
              unreadable == 1
                  ? '1 session could not be read and is not counted.'
                  : '$unreadable sessions could not be read and are not '
                        'counted.',
            ),
          const SizedBox(height: 96),
        ],
      ),
    );
  }

  Widget _quickStartButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String route,
  }) => SizedBox(
    width: double.infinity,
    // Dark surface + orange, matching the Home tool tiles, instead of the
    // Material tonal grey pill (secondaryContainer). F-005.
    child: FilledButton.icon(
      onPressed: () => context.pushNamed(route),
      style: FilledButton.styleFrom(
        backgroundColor: context.mp.surfaceRaised,
        foregroundColor: MonoPulseColors.accentOrange,
        side: BorderSide(color: context.mp.borderDefault),
      ),
      icon: Icon(icon),
      label: Text(label, style: MonoPulseTypography.bodySmall),
    ),
  );

  Widget _sectionTitle(BuildContext context, String title) =>
      SectionHeader(title);

  Widget _quietText(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: MonoPulseSpacing.sm),
    child: Text(
      text,
      style: MonoPulseTypography.bodySmall.copyWith(
        color: context.mp.textSecondary,
      ),
    ),
  );

  List<Widget> _failed(BuildContext context, String text, VoidCallback retry) =>
      [
        _quietText(context, text),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: retry, child: const Text('Retry')),
        ),
      ];

  /// Says that a list failed from the first failure on: `when` alone calls it
  /// "loading" while Riverpod retries.
  List<Widget> _list<T>(
    BuildContext context,
    AsyncValue<List<T>> list, {
    required String loading,
    required String failed,
    required VoidCallback retry,
    required List<Widget> Function(List<T> items) data,
  }) => list.hasFailed
      ? _failed(context, failed, retry)
      : list.when(
          data: data,
          loading: () => [_quietText(context, loading)],
          error: (_, _) => _failed(context, failed, retry),
        );

  Widget _homeworkRow(BuildContext context, HomeworkItem item) {
    final due = item.task.dueAt;
    final now = DateTime.now();
    final overdue =
        due != null && due.isBefore(DateTime(now.year, now.month, now.day));
    return Card(
      margin: const EdgeInsets.only(bottom: MonoPulseSpacing.xs),
      child: ListTile(
        dense: true,
        // Open task → pending circle, not a "done" check; overdue → alert.
        // (UX audit F-011.)
        leading: Icon(
          overdue ? Icons.assignment_late : Icons.radio_button_unchecked,
          color: overdue ? MonoPulseColors.error : MonoPulseColors.accentOrange,
        ),
        title: Text(item.task.title),
        subtitle: Text(
          [
            item.song.title,
            if (due != null)
              overdue
                  ? 'overdue (${due.day}/${due.month})'
                  : 'due ${due.day}/${due.month}',
          ].join(' · '),
          style: overdue
              ? MonoPulseTypography.bodySmall.copyWith(
                  color: MonoPulseColors.error,
                )
              : null,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.pushNamed(
          'song-lab',
          pathParameters: {'id': item.song.id},
          extra: {'song': item.song, 'bandId': null},
        ),
      ),
    );
  }

  List<Widget> _logbook(
    BuildContext context,
    List<MetronomeSession> sessions,
    Map<String, String> titles,
    String missingTitle,
  ) {
    final rows = <Widget>[];
    DateTime? lastDay;
    final today = DateTime.now();
    for (final s in sessions) {
      final day = DateTime(
        s.startedAt.year,
        s.startedAt.month,
        s.startedAt.day,
      );
      if (day != lastDay) {
        lastDay = day;
        final label = day == DateTime(today.year, today.month, today.day)
            ? 'Today'
            : day == DateTime(today.year, today.month, today.day - 1)
            ? 'Yesterday'
            : '${day.day}/${day.month}/${day.year}';
        rows.add(
          Padding(
            padding: const EdgeInsets.only(
              top: MonoPulseSpacing.sm,
              bottom: MonoPulseSpacing.xs,
            ),
            child: Text(
              label,
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
          ),
        );
      }
      final snapshot = s.songTitle?.trim();
      final song = s.songId == null
          ? 'Freestyle'
          : snapshot != null && snapshot.isNotEmpty
          ? snapshot
          : titles[s.songId] ?? missingTitle;
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.music_note, size: 16, color: context.mp.textSecondary),
            const SizedBox(width: MonoPulseSpacing.sm),
            Expanded(
              child: Text(
                s.regionName == null ? song : '$song · ${s.regionName}',
              ),
            ),
            const SizedBox(width: MonoPulseSpacing.sm),
            Expanded(
              child: Text(
                '${PracticeDashboardCard.formatMinutes(s.elapsedSeconds)}'
                '${s.loopReps > 0 ? ' · ${s.loopReps} loops' : ''}'
                '${s.startBpm > 0 ? ' · ${s.startBpm} BPM' : ''}',
                textAlign: TextAlign.right,
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textSecondary,
                ),
              ),
            ),
          ],
        ),
      );
    }
    return rows;
  }
}

/// Horizontal proportion bar + rows: this week's practice per song, the
/// "where your time goes" view (the differentiator competitors gate behind
/// premium — our sessions carry songId already).
class _TimePerSong extends StatelessWidget {
  const _TimePerSong({
    required this.stats,
    required this.titles,
    required this.missingTitle,
  });

  final PracticeStats stats;
  final Map<String, String> titles;
  final String missingTitle;

  @override
  Widget build(BuildContext context) {
    final entries = stats.perSongSeconds.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = entries.take(3).toList();
    final restSeconds = entries.skip(3).fold<int>(0, (sum, e) => sum + e.value);
    // Sequential emphasis, same validated pair as the week bars.
    final colors = [
      MonoPulseColors.accentOrange,
      MonoPulseColors.chartWarmSecondary,
      MonoPulseColors.chartWarmTertiary,
      context.mp.borderDefault,
    ];

    String name(String id) =>
        id.isEmpty ? 'Freestyle' : titles[id] ?? missingTitle;

    final segments = [
      for (final e in top) (name(e.key), e.value),
      if (restSeconds > 0) ('Other', restSeconds),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(MonoPulseRadius.xsmall),
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                for (var i = 0; i < segments.length; i++) ...[
                  if (i > 0) const SizedBox(width: MonoPulseSpacing.xxs),
                  Expanded(
                    flex: segments[i].$2,
                    child: ColoredBox(color: colors[i]),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: MonoPulseSpacing.sm),
        for (var i = 0; i < segments.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: MonoPulseSpacing.xxs),
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: colors[i],
                    borderRadius: BorderRadius.circular(MonoPulseRadius.handle),
                  ),
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                Expanded(
                  child: Text(
                    segments[i].$1,
                    overflow: TextOverflow.ellipsis,
                    style: MonoPulseTypography.bodySmall,
                  ),
                ),
                Text(
                  PracticeDashboardCard.formatMinutes(segments[i].$2),
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

void _logPracticeOpened() => AnalyticsService.logToolOpened(tool: 'practice');

/// Logs once when first built and takes no space. Build methods here run on
/// every rebuild, so logging in them counted one visit many times.
class _LogOnce extends StatefulWidget {
  const _LogOnce(this.log);

  final void Function() log;

  @override
  State<_LogOnce> createState() => _LogOnceState();
}

class _LogOnceState extends State<_LogOnce> {
  @override
  void initState() {
    super.initState();
    widget.log();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
