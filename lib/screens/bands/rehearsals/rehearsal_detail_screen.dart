import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../models/band.dart';
import '../../../models/rehearsal.dart';
import '../../../models/song.dart';
import '../../../providers/auth/auth_provider.dart';
import '../../../providers/data/data_providers.dart';
import '../../../providers/permissions_provider.dart';
import '../../../services/analytics_service.dart';
import '../../../services/save_state.dart';
import '../../../theme/mono_pulse_theme.dart';
import '../../../utils/confirmed_write.dart';
import '../../../utils/ics_export.dart';
import '../../../utils/member_label.dart';
import '../../../utils/rehearsal_scoring.dart';
import '../../../utils/snackbar.dart';
import '../../../utils/user_message.dart';
import '../../../widgets/app_menu_sheet.dart';
import '../../../widgets/confirmation_dialog.dart';
import '../../../widgets/custom_button.dart';
import '../../../widgets/custom_text_field.dart';
import '../../../widgets/error_banner.dart' show ErrorBanner, ErrorBannerStyle;
import '../../../widgets/live/live_now_card.dart';
import '../../../widgets/loading_indicator.dart';
import '../../../widgets/standard_screen_scaffold.dart';
import '../../setlists/both_changed_message.dart';
import 'rehearsal_format.dart';

class RehearsalDetailScreen extends ConsumerWidget {
  const RehearsalDetailScreen({
    required this.band,
    required this.rehearsalId,
    super.key,
  });

  final Band band;
  final String rehearsalId;

  // Gate on the live adminUids/editorUids arrays (what rules read), not the
  // navigation-snapshot band.members.
  bool _canEdit(WidgetRef ref) => ref.watch(canEditBandProvider(band.id));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (band.id, rehearsalId);
    final rehearsalAsync = ref.watch(rehearsalProvider(key));

    return StandardScreenScaffold(
      title: 'Rehearsal',
      menuItems: [
        // Only band admins may delete it.
        if (rehearsalAsync.value case final rehearsal?
            when ref.watch(isBandAdminProvider(band.id)))
          AppMenuItem(
            icon: Icons.delete_outline,
            label: 'Delete rehearsal',
            destructive: true,
            onTap: () => _deleteRehearsal(context, ref, band, rehearsal),
          ),
      ],
      body: rehearsalAsync.when(
        loading: () => const LoadingIndicator(),
        error: (e, stack) => Center(
          child: ErrorBanner(
            message: userMessage(
              e,
              what: 'Could not load the rehearsal.',
              stackTrace: stack,
            ),
            style: ErrorBannerStyle.card,
          ),
        ),
        data: (rehearsal) {
          if (rehearsal == null) {
            return const Center(child: Text('Rehearsal not found'));
          }
          final votesAsync = ref.watch(rehearsalVotesProvider(key));
          return votesAsync.when(
            loading: () => const LoadingIndicator(),
            error: (e, stack) => Center(
              child: Text(
                userMessage(
                  e,
                  what: 'Could not load the votes.',
                  stackTrace: stack,
                ),
              ),
            ),
            data: (votes) => _Body(
              band: band,
              rehearsal: rehearsal,
              votes: votes,
              canEdit: _canEdit(ref),
            ),
          );
        },
      ),
    );
  }
}

class _Body extends ConsumerStatefulWidget {
  const _Body({
    required this.band,
    required this.rehearsal,
    required this.votes,
    required this.canEdit,
  });

  final Band band;
  final Rehearsal rehearsal;
  final Map<String, RehearsalVote> votes;
  final bool canEdit;

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  Band get band => widget.band;
  Rehearsal get rehearsal => widget.rehearsal;
  Map<String, RehearsalVote> get votes => widget.votes;
  bool get canEdit => widget.canEdit;

  /// A new status is on its way; the buttons that change it wait.
  bool _saving = false;

  /// Everyone sees it at once, so it asks first.
  Future<void> _cancel() async {
    final sure = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Cancel this rehearsal?',
      message: 'The band will see it as cancelled. You can reopen it later.',
      confirmLabel: 'Cancel rehearsal',
      cancelLabel: 'Keep it',
    );
    if (sure && mounted) await _setStatus(Rehearsal.statusCancelled);
  }

  /// The member's own words; a refused text is kept by [Saves].
  Future<void> _suggestTime(BuildContext context, String uid) async {
    // Taken now: the page, and its [ref] with it, can be gone when the dialog
    // closes, and the text must still be saved.
    final providers = ProviderScope.containerOf(context, listen: false);
    final (bandId, id, existing) = (band.id, rehearsal.id, votes[uid]);
    final controller = TextEditingController(text: existing?.comment ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Suggest a different time'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'e.g. Sunday 18:00?'),
        ).namedByHint,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (text == null) return;
    final repository = providers.read(rehearsalRepositoryProvider);
    Future<void> write() => repository.saveVote(
      bandId,
      id,
      RehearsalVote(
        uid: uid,
        answers: existing?.answers ?? const {},
        comment: text.isEmpty ? null : text,
        updatedAt: DateTime.now(),
      ),
    );
    // Taking a suggestion back leaves no text to keep.
    if (text.isEmpty) return _send(write, what: 'Your change');
    final result = await providers
        .read(savesProvider.notifier)
        .save(
          account: uid,
          id: 'suggestion-$id',
          what: 'Your suggestion',
          text: text,
          write: write,
        );
    if (result.state == SaveState.synced) return;
    showGlobalSnackBar(
      result.message,
      error: result.state == SaveState.notSaved,
    );
  }

  @override
  void didUpdateWidget(_Body oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Offline the new status shows long before the server answers.
    if (oldWidget.rehearsal.status != rehearsal.status) _saving = false;
  }

  Future<void> _vote(String uid, String slotId, String answer) {
    final repository = ref.read(rehearsalRepositoryProvider);
    final existing = votes[uid];
    final vote = RehearsalVote(
      uid: uid,
      answers: {...?existing?.answers, slotId: answer},
      comment: existing?.comment,
      updatedAt: DateTime.now(),
    );
    return _send(
      () => repository.saveVote(band.id, rehearsal.id, vote),
      what: 'Your vote',
    );
  }

  Future<void> _confirm(String slotId) => _saveEdit(
    rehearsal.copyWith(
      status: Rehearsal.statusConfirmed,
      confirmedSlotId: slotId,
      updatedAt: DateTime.now(),
    ),
  );

  /// Back to voting, or cancelled: either way no time is confirmed any more.
  Future<void> _setStatus(String status) => _saveEdit(
    rehearsal.copyWith(
      status: status,
      confirmedSlotId: null,
      updatedAt: DateTime.now(),
    ),
  );

  /// Only what the button changed is saved, never this screen's whole copy.
  Future<void> _saveEdit(Rehearsal edited) async {
    if (_saving) return;
    setState(() => _saving = true);
    final repository = ref.read(rehearsalRepositoryProvider);
    final original = rehearsal;
    await _send(() async {
      final bothChanged = await repository.saveRehearsalEdit(
        edited,
        original: original,
      );
      if (bothChanged.isNotEmpty) {
        showGlobalSnackBar(bothChangedMessage(bothChanged));
      }
    }, what: 'The rehearsal');
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final isDemo = ref.watch(isDemoUserProvider);
    final uid = isDemo ? null : ref.read(currentUserProvider).value?.uid;
    final scores = {for (final s in scoreSlots(rehearsal, votes)) s.slotId: s};
    final best = bestSlot(rehearsal, votes);
    final confirmed = rehearsal.status == Rehearsal.statusConfirmed;
    final cancelled = rehearsal.status == Rehearsal.statusCancelled;

    return ListView(
      padding: const EdgeInsets.all(MonoPulseSpacing.lg),
      children: [
        Text(rehearsal.title, style: Theme.of(context).textTheme.headlineSmall),
        if (rehearsal.location != null) ...[
          const SizedBox(height: MonoPulseSpacing.xs),
          Row(
            children: [
              const Icon(Icons.place, size: 16),
              const SizedBox(width: MonoPulseSpacing.xs),
              Expanded(child: Text(rehearsal.location!)),
            ],
          ),
        ],
        if (!confirmed && !cancelled && rehearsal.responseDeadline != null) ...[
          const SizedBox(height: MonoPulseSpacing.xs),
          Row(
            children: [
              const Icon(Icons.alarm, size: 16),
              const SizedBox(width: MonoPulseSpacing.xs),
              Text('Respond by ${formatDeadline(rehearsal.responseDeadline!)}'),
            ],
          ),
        ],
        if (rehearsal.notes != null) ...[
          const SizedBox(height: MonoPulseSpacing.sm),
          Text(rehearsal.notes!),
        ],
        const SizedBox(height: MonoPulseSpacing.lg),

        if (confirmed)
          _ConfirmedCard(band: band, rehearsal: rehearsal, votes: votes)
        else if (cancelled)
          _CancelledCard(rehearsal: rehearsal)
        else ...[
          for (final slot in rehearsal.candidateSlots)
            _SlotCard(
              slot: slot,
              score: scores[slot.id],
              isBest: best?.slotId == slot.id,
              myAnswer: uid == null ? null : votes[uid]?.answers[slot.id],
              band: band,
              votes: votes,
              saving: _saving,
              onVote: uid == null
                  ? null
                  : (answer) {
                      // Logged here, below the dialogs' source anchors.
                      AnalyticsService.logAvailabilityVoted(
                        answer: answer,
                        bandId: band.id,
                      ).ignore();
                      _vote(uid, slot.id, answer);
                    },
              onConfirm: canEdit
                  ? () {
                      AnalyticsService.logRehearsalConfirmed(bandId: band.id)
                          .ignore();
                      _confirm(slot.id);
                    }
                  : null,
            ),
          const SizedBox(height: MonoPulseSpacing.md),
          _notVotedNotice(context, uid, canEdit),
          _suggestionsSection(context),
          if (uid != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.add_comment_outlined),
                label: const Text('None of these work — suggest a time'),
                onPressed: () => _suggestTime(context, uid),
              ),
            ),
        ],

        const SizedBox(height: MonoPulseSpacing.xxl),
        if (canEdit) ...[
          if (confirmed || cancelled)
            CustomButton(
              icon: Icons.event_busy,
              label: 'Reopen voting',
              onPressed: _saving
                  ? null
                  : () => _setStatus(Rehearsal.statusCollecting),
              variant: ButtonVariant.outline,
            ),
          if (confirmed) const SizedBox(height: MonoPulseSpacing.sm),
          if (!cancelled)
            CustomButton(
              icon: Icons.cancel_outlined,
              label: 'Cancel rehearsal',
              onPressed: _saving ? null : _cancel,
              variant: ButtonVariant.outline,
            ),
          TextButton.icon(
            icon: const Icon(Icons.edit),
            label: const Text('Edit details'),
            onPressed: () => context.pushNamed(
              'edit-rehearsal',
              pathParameters: {'id': band.id, 'rid': rehearsal.id},
              extra: rehearsal,
            ),
          ),
        ],
      ],
    );
  }

  Widget _notVotedNotice(BuildContext context, String? uid, bool canEdit) {
    final invited = {
      ...rehearsal.requiredMemberUids,
      ...rehearsal.optionalMemberUids,
    };
    final pool = invited.isEmpty
        ? band.members.map((m) => m.uid).toSet()
        : invited;
    // A vote doc can exist with no answers (a member left a suggestion via
    // "suggest a time" without voting on any slot) — that doesn't count as
    // having responded.
    final notVoted = pool
        .where((u) => votes[u]?.answers.isEmpty ?? true)
        .toList();
    if (notVoted.isEmpty) return const SizedBox.shrink();
    final names = notVoted
        .map((u) {
          final m = band.members.firstWhere(
            (m) => m.uid == u,
            orElse: () => BandMember(uid: u, role: ''),
          );
          return memberLabel(displayName: m.displayName, email: m.email);
        })
        .join(', ');
    final deadlinePassed =
        rehearsal.responseDeadline != null &&
        rehearsal.responseDeadline!.isBefore(DateTime.now());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Waiting on: $names',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (canEdit && deadlinePassed)
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: () async {
                  try {
                    await ref
                        .read(rehearsalFunctionServiceProvider)
                        .remindVoters(
                          bandId: band.id,
                          rehearsalId: rehearsal.id,
                        );
                    if (context.mounted) {
                      showAppSnackBar(context, 'Reminder sent');
                    }
                  } catch (e, stack) {
                    if (context.mounted) {
                      showAppSnackBar(
                        context,
                        userMessage(
                          e,
                          what: 'Could not send the reminder.',
                          stackTrace: stack,
                        ),
                      );
                    }
                  }
                },
                child: const Text('Remind'),
              ),
              TextButton(
                onPressed: () => context.pushNamed(
                  'edit-rehearsal',
                  pathParameters: {'id': band.id, 'rid': rehearsal.id},
                  extra: rehearsal,
                ),
                child: const Text('Extend deadline'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _suggestionsSection(BuildContext context) {
    final suggestions = votes.values.where(
      (v) => v.comment != null && v.comment!.trim().isNotEmpty,
    );
    if (suggestions.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: MonoPulseSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Suggestions', style: Theme.of(context).textTheme.titleSmall),
          for (final v in suggestions)
            Padding(
              padding: const EdgeInsets.only(top: MonoPulseSpacing.xs),
              child: Text('${_memberName(v.uid)}: ${v.comment}'),
            ),
        ],
      ),
    );
  }

  String _memberName(String uid) {
    final m = band.members.firstWhere(
      (m) => m.uid == uid,
      orElse: () => BandMember(uid: uid, role: ''),
    );
    return memberLabel(displayName: m.displayName, email: m.email);
  }
}

/// Asks, goes back and deletes: the page has nothing left to show, and offline
/// the server's answer can take long.
Future<void> _deleteRehearsal(
  BuildContext context,
  WidgetRef ref,
  Band band,
  Rehearsal rehearsal,
) async {
  final repository = ref.read(rehearsalRepositoryProvider);
  final sure = await ConfirmationDialog.showDeleteDialog(
    context,
    title: 'Delete rehearsal',
    message:
        'Delete "${rehearsal.title}" for the whole band? '
        'This cannot be undone.',
  );
  if (!sure || !context.mounted) return;
  if (context.canPop()) {
    context.pop();
  } else {
    context.goNamed('band-rehearsals', pathParameters: {'id': band.id});
  }
  await _send(
    () => repository.deleteRehearsal(band.id, rehearsal.id),
    what: 'The rehearsal',
    notSaved: 'Could not delete the rehearsal.',
    onPhone:
        'Rehearsal deleted on this phone. '
        'It will sync when you are online.',
    synced: 'Rehearsal deleted',
  );
}

/// Sends a change made with one tap and says when it is not synced. The answer
/// can come after the page is gone, so it is shown on whatever page is open.
///
/// [notSaved], [onPhone] and [synced] replace the usual texts about [what].
Future<void> _send(
  Future<void> Function() write, {
  required String what,
  String? notSaved,
  String? onPhone,
  String? synced,
}) async {
  void refused(Object error, StackTrace? stack) => showGlobalSnackBar(
    userMessage(
      error,
      what: notSaved ?? '$what is not saved.',
      stackTrace: stack,
    ),
    error: true,
  );
  try {
    final ack = await awaitServerAck(
      Future.sync(write),
      onLate: (error, stack) {
        if (error != null) refused(error, stack);
      },
    );
    final message = ack == WriteAck.queued
        ? onPhone ?? SaveResult(SaveState.onThisPhone, what).message
        : synced;
    if (message != null) showGlobalSnackBar(message);
  } catch (error, stack) {
    refused(error, stack);
  }
}

class _SlotCard extends StatelessWidget {
  const _SlotCard({
    required this.slot,
    required this.score,
    required this.isBest,
    required this.myAnswer,
    required this.band,
    required this.votes,
    required this.saving,
    required this.onVote,
    required this.onConfirm,
  });

  final CandidateSlot slot;
  final RehearsalSlotScore? score;
  final bool isBest;
  final String? myAnswer;
  final Band band;
  final Map<String, RehearsalVote> votes;
  final bool saving;
  final void Function(String answer)? onVote;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    final blocked = score?.blocked ?? false;
    final blockingNames = (score?.blockingUids ?? [])
        .map((u) {
          final m = band.members.firstWhere(
            (m) => m.uid == u,
            orElse: () => BandMember(uid: u, role: ''),
          );
          return memberLabel(displayName: m.displayName, email: m.email);
        })
        .join(', ');

    return Card(
      shape: isBest
          ? RoundedRectangleBorder(
              side: BorderSide(
                color: Theme.of(context).colorScheme.primary,
                width: 2,
              ),
              borderRadius: BorderRadius.circular(MonoPulseRadius.large),
            )
          : null,
      child: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    formatSlotRange(slot),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                if (isBest)
                  const Chip(
                    label: Text('Best'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            if (blocked)
              Padding(
                padding: const EdgeInsets.only(top: MonoPulseSpacing.xs),
                child: Text(
                  "Can't make it: $blockingNames",
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: MonoPulseSpacing.sm),
            Wrap(
              // _voteButton already right-pads each chip; only runSpacing is
              // needed here for the gap when chips wrap to a second line.
              runSpacing: MonoPulseSpacing.xs,
              children: [
                _voteButton(
                  'Can',
                  RehearsalVote.answerCan,
                  MonoPulseColors.successGreen,
                ),
                _voteButton(
                  'Maybe',
                  RehearsalVote.answerMaybe,
                  MonoPulseColors.warning,
                ),
                _voteButton(
                  "Can't",
                  RehearsalVote.answerCant,
                  MonoPulseColors.error,
                ),
              ],
            ),
            if (onConfirm != null)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: saving ? null : onConfirm,
                  child: const Text('Confirm this time'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _voteButton(String label, String answer, Color color) {
    final selected = myAnswer == answer;
    return Padding(
      padding: const EdgeInsets.only(right: MonoPulseSpacing.sm),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        selectedColor: color.withValues(alpha: 0.3),
        onSelected: onVote == null ? null : (_) => onVote!(answer),
      ),
    );
  }
}

/// The times stay readable, so it is clear what was cancelled.
class _CancelledCard extends StatelessWidget {
  const _CancelledCard({required this.rehearsal});

  final Rehearsal rehearsal;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(MonoPulseSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.event_busy),
              SizedBox(width: MonoPulseSpacing.sm),
              Expanded(
                child: Text('Cancelled', style: MonoPulseTypography.labelLarge),
              ),
            ],
          ),
          for (final slot in rehearsal.candidateSlots)
            Padding(
              padding: const EdgeInsets.only(top: MonoPulseSpacing.sm),
              child: Text(formatSlotRange(slot)),
            ),
        ],
      ),
    ),
  );
}

class _ConfirmedCard extends ConsumerWidget {
  const _ConfirmedCard({
    required this.band,
    required this.rehearsal,
    required this.votes,
  });

  final Band band;
  final Rehearsal rehearsal;
  final Map<String, RehearsalVote> votes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final slot = rehearsal.confirmedSlot;
    final setlists = ref.watch(bandSetlistsProvider(band.id)).value ?? [];
    final setlist = rehearsal.setlistId == null
        ? null
        : setlists.where((s) => s.id == rehearsal.setlistId).firstOrNull;
    final songs = ref.watch(bandSongsProvider(band.id)).value ?? [];
    final songsById = {for (final s in songs) s.id: s};

    final attendees = [
      for (final entry in votes.entries)
        if (entry.value.answers[slot?.id] == RehearsalVote.answerCan)
          _memberName(entry.key),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.event_available),
                const SizedBox(width: MonoPulseSpacing.sm),
                Expanded(
                  child: Text(
                    slot == null ? 'Confirmed' : formatSlotRange(slot),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            if (attendees.isNotEmpty) Text('Coming: ${attendees.join(', ')}'),
            if (setlist != null) ...[
              const Divider(height: 24),
              Text(
                'Setlist: ${setlist.name}',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              // Join live, when someone hosts this rehearsal's setlist now.
              LiveNowCard(setlistId: setlist.id),
              const SizedBox(height: MonoPulseSpacing.xs),
              for (final item in setlist.effectiveItems)
                _songLine(ref, songsById[item.songId]),
            ],
            const SizedBox(height: MonoPulseSpacing.lg),
            FilledButton.icon(
              icon: const Icon(Icons.calendar_month),
              label: const Text('Add to calendar'),
              onPressed: () async {
                final ok = await shareRehearsalIcs(
                  rehearsal,
                  setlistName: setlist?.name,
                );
                if (ok) AnalyticsService.logRehearsalCalendarExport().ignore();
                if (!ok && context.mounted) {
                  showAppSnackBar(context, 'Could not create calendar file');
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _songLine(WidgetRef ref, Song? song) {
    if (song == null) return const SizedBox.shrink();
    // "What to prepare" (#68): open Song Lab tasks for this band song.
    final openTasks =
        ref.watch(openTaskCountProvider((song.id, band.id))).value ?? 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.xxs),
      child: Text(
        '• ${song.title} — ${song.artist}'
        '${openTasks > 0 ? '  ·  $openTasks open task${openTasks == 1 ? '' : 's'}' : ''}',
      ),
    );
  }

  String _memberName(String uid) {
    final m = band.members.firstWhere(
      (m) => m.uid == uid,
      orElse: () => BandMember(uid: uid, role: ''),
    );
    return memberLabel(displayName: m.displayName, email: m.email);
  }
}
