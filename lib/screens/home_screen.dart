import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../providers/auth/auth_provider.dart';
import '../providers/data/data_providers.dart';
import '../providers/permissions_provider.dart';
import '../theme/mono_pulse_theme.dart';
import '../utils/snackbar.dart';
import '../widgets/app_sheet.dart';
import '../widgets/dashboard_grid.dart';
import '../widgets/first_run_hint.dart';
import '../widgets/live/live_now_card.dart';
import '../widgets/practice_dashboard_card.dart';
import '../widgets/practice_resume_card.dart';
import '../widgets/quick_action_button.dart';
import '../widgets/standard_screen_scaffold.dart';
import '../widgets/tool_button.dart';

/// screen_view comes from the router's FirebaseAnalyticsObserver (see
/// createAppRouter) — this screen holds no state of its own.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return StandardScreenScaffold(
      title: 'Home',
      showBackButton: false, // Hide back button for main tabs
      body: _HomeDashboard(context, ref),
    );
  }

  Widget _HomeDashboard(BuildContext context, WidgetRef ref) {
    // Unlistened providers pause: keep bands live for _openRehearsals (F121).
    ref.watch(bandsProvider);
    // Home leads with actions (#97): no greeting card, no stat counters —
    // the top slot carries the practice dashboard instead (#133).
    return DashboardGrid(
      // Live now first (live jam discovery), then practice: see _HomeTopCards.
      greetingCard: const _HomeTopCards(),
      statistics: const [],
      quickActions: [
        QuickActionButton(
          icon: Icons.add,
          label: 'Add song',
          onTap: () => context.goNamed('add-song'),
        ),
        QuickActionButton(
          icon: Icons.group_add,
          label: 'Add band',
          onTap: () => context.goNamed('create-band'),
        ),
        QuickActionButton(
          icon: Icons.playlist_add,
          label: 'Add setlist',
          onTap: () => context.goNamed('create-setlist'),
        ),
        // One tap, recording already running (#145 feedback).
        QuickActionButton(
          icon: Icons.mic,
          label: 'Audio note',
          onTap: () => context.pushNamed(
            'recorder',
            queryParameters: {'autostart': '1'},
          ),
        ),
      ],
      tools: [
        ToolButton(
          icon: Icons.tune,
          label: 'Tuner',
          onTap: () => context.pushNamed('tuner'),
        ),
        ToolButton(
          icon: Icons.av_timer,
          label: 'Metronome',
          onTap: () => context.pushNamed('metronome'),
        ),
        ToolButton(
          icon: Icons.event,
          label: 'Rehearsals',
          onTap: () => _openRehearsals(context, ref),
        ),
        ToolButton(
          icon: Icons.graphic_eq,
          label: 'Recorder',
          onTap: () => context.pushNamed('recorder'),
        ),
      ],
      fullWidthTool: ToolButton(
        icon: Icons.menu_book,
        label: 'Practice',
        onTap: () => context.pushNamed('practice'),
      ),
    );
  }

  /// Rehearsals are per band: one band goes straight to its schedule, several
  /// show a picker titled "Rehearsals", not the Bands list (UX audit F-001).
  Future<void> _openRehearsals(BuildContext context, WidgetRef ref) async {
    final bands = await loadBands(ref);
    if (!context.mounted) return;
    if (bands == null) return _sayBandsNotLoaded(context, ref);
    if (bands.isEmpty) {
      _showRehearsalsEmptyState(context, ref);
      return;
    }
    if (bands.length == 1) {
      context.goNamed(
        'band-rehearsals',
        pathParameters: {'id': bands.first.id},
        extra: bands.first,
      );
      return;
    }
    showAppSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            _rehearsalsSheetHeader(
              sheetContext,
              subtitle:
                  'Rehearsals are per band — choose one to see its schedule.',
            ),
            for (final band in bands)
              ListTile(
                leading: const Icon(Icons.event),
                title: Text(band.name),
                onTap: () {
                  Navigator.pop(sheetContext);
                  context.goNamed(
                    'band-rehearsals',
                    pathParameters: {'id': band.id},
                    extra: band,
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _rehearsalsSheetHeader(
    BuildContext context, {
    required String subtitle,
  }) {
    return ListTile(
      title: const Text(
        'Rehearsals — choose a band',
        style: MonoPulseTypography.titleMedium,
      ),
      subtitle: Text(
        subtitle,
        style: MonoPulseTypography.bodySmall.copyWith(
          color: context.mp.textSecondary,
        ),
      ),
    );
  }

  void _showRehearsalsEmptyState(BuildContext context, WidgetRef ref) {
    final isDemo = ref.read(isDemoUserProvider);
    showAppSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(
            left: MonoPulseSpacing.lg,
            right: MonoPulseSpacing.lg,
            bottom: MonoPulseSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Rehearsals', style: MonoPulseTypography.titleMedium),
              const SizedBox(height: MonoPulseSpacing.sm),
              Text(
                'Rehearsals are scheduled per band. Join or create a band first, '
                'then its rehearsal schedule shows up here.',
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textSecondary,
                ),
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(sheetContext);
                  if (isDemo) {
                    ref.read(appUserProvider.notifier).signOut();
                    if (context.mounted) {
                      context.goNamed('login');
                    }
                  } else {
                    context.goNamed('create-band');
                  }
                },
                icon: const Icon(Icons.group_add),
                label: Text(
                  isDemo ? 'Sign up to create a band' : 'Create a band',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _sayBandsNotLoaded(BuildContext context, WidgetRef ref) {
    showAppSnackBar(
      context,
      'Could not load your bands.',
      actionLabel: 'Retry',
      onAction: () async {
        if (!context.mounted) return;
        final bands = await loadBands(ref, again: true);
        if (!context.mounted) return;
        if (bands == null) return _sayBandsNotLoaded(context, ref);
        await _openRehearsals(context, ref);
      },
    );
  }
}

/// Home's top slot. A session someone in the band hosts right now comes
/// first, because it is happening now; it takes no space when nothing is live.
class _HomeTopCards extends StatelessWidget {
  const _HomeTopCards();

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: [
        LiveNowCard(),
        PracticeDashboardCard(),
        PracticeResumeCard(),
        FirstRunHint(tips: FirstRunTips.home),
      ],
    );
  }
}
