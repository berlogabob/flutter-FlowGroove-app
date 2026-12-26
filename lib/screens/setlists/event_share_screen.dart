import 'package:cloud_functions/cloud_functions.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/api_error.dart';
import '../../models/event_access.dart';
import '../../models/event_kit.dart';
import '../../models/setlist.dart';
import '../../models/setlist_break_type.dart';
import '../../models/song.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../services/analytics_service.dart';
import '../../services/crash_reporting.dart';

import '../../services/event_share_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/music_role_icon.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_dropdown_field.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/chord_chart_view.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/error_banner.dart';
import '../../widgets/field_label.dart';
import 'event_kit_editor_screen.dart';

/// What someone opening a shared event link sees — a venue's art director, a
/// wedding couple, a sound engineer, a guest musician.
///
/// Renders ONLY what [EventView] contains. It is not filtering: the server
/// already omitted every area this viewer was not granted, so there is nothing
/// sensitive in memory to accidentally show. A missing section here means the
/// data never arrived.
///
/// Works signed out on purpose. Suggesting needs no account — a client or a
/// venue will not complete a signup — while anyone who *edits* signs in first.
class EventShareScreen extends ConsumerStatefulWidget {
  const EventShareScreen({
    this.token,
    this.bandId,
    this.ownerUid,
    this.setlistId,
    super.key,
  });

  final String? token;
  final String? bandId;
  final String? ownerUid;
  final String? setlistId;

  @override
  ConsumerState<EventShareScreen> createState() => _EventShareScreenState();
}

String _breakLabel(Map<String, dynamic> item) => SetlistBreakType.labelFor(
  item['breakType'] as String?,
  item['breakLabel'] as String?,
);

class _EventShareScreenState extends ConsumerState<EventShareScreen> {
  EventView? _view;
  String? _error;
  bool _loading = true;
  bool _canRetry = false;

  /// The guest agreed to tie this link to their account.
  bool _claimAgreed = false;

  /// The last suggestion that could not be sent, for a page whose link ended.
  String _unsent = '';

  /// The newest load decides what is shown.
  int _loads = 0;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // The link may have ended while the page was in the background.
    _lifecycle = AppLifecycleListener(onShow: _load);
    if (widget.token != null && widget.token!.isNotEmpty) {
      AnalyticsService.logEventLinkOpened();
    }
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Via the app's own auth provider, not FirebaseAuth.instance: this page is
  /// the one screen reachable with no Firebase session at all, and reaching for
  /// the singleton in build() throws when there is no app.
  bool get _signedIn => ref.watch(currentUserProvider).value != null;

  static bool _isOwner(String? uid, String? ownerUid, String? bandId) =>
      uid != null && bandId == null && uid == ownerUid;

  /// Stash the token, then send them to login. `_afterLoginSuccess` claims it
  /// and opens the event — the same shape the band invite code already uses.
  Future<void> _signInToEdit() async {
    await ref
        .read(pendingEventTokenStoreProvider)
        .setPendingEventToken(widget.token!);
    if (!mounted) return;
    context.go('/login');
  }

  /// Opens the sheet again with what was typed until it is sent or cancelled.
  Future<void> _suggest() async {
    _SuggestionDraft? draft;
    String? error;
    while (true) {
      final view = _view;
      if (!mounted || view == null) return;
      draft = await showAppSheet<_SuggestionDraft>(
        context: context,
        builder: (_) => _SuggestSheet(view: view, draft: draft, error: error),
      );
      if (draft == null ||
          (draft.proposal == null && draft.text.trim().isEmpty)) {
        return;
      }
      try {
        await _send(draft);
        if (mounted) showAppSnackBar(context, 'Sent to the band. Thanks!');
        return;
      } catch (e, stack) {
        error = userMessage(e, what: 'Could not send that:', stackTrace: stack);
        if (!mounted) return;
        _unsent = draft.text;
        await _load();
      }
    }
  }

  Future<void> _send(_SuggestionDraft draft) async {
    await ref
        .read(eventShareServiceProvider)
        .submitSuggestion(
          token: widget.token,
          bandId: widget.bandId,
          ownerUid: widget.ownerUid,
          setlistId: widget.setlistId,
          type: draft.proposal?['kind'] as String? ?? 'note',
          text: draft.text,
          proposal: draft.proposal,
        );
    await AnalyticsService.logEventSuggestionSubmitted();
  }

  /// Reads the event again. Until the answer comes the page stays as it is.
  Future<void> _load() async {
    final load = ++_loads;
    setState(() {
      _loading = _view == null;
      _error = null;
    });
    try {
      final view = await ref
          .read(eventShareServiceProvider)
          .getEventView(
            token: widget.token,
            bandId: widget.bandId,
            ownerUid: widget.ownerUid,
            setlistId: widget.setlistId,
          );
      if (!mounted || load != _loads) return;
      setState(() {
        _view = view;
        _loading = false;
      });
    } catch (e, stack) {
      CrashReporting.record(e, stack);
      if (!mounted || load != _loads) return;
      // What the server says when it refuses the link itself; see
      // functions/src/events.js. Anything else may work on a second try.
      final refused =
          e is FirebaseFunctionsException &&
          const {
            'permission-denied',
            'not-found',
            'invalid-argument',
          }.contains(e.code);
      setState(() {
        if (refused) _view = null;
        _canRetry = !refused;
        _error = refused
            ? 'This link is not valid any more. Ask the band for a new one.'
            : _view != null
            ? 'Could not load the latest version. This page may be out of date.'
            : 'Could not open this event. Check your internet connection and try again.';
        _loading = false;
      });
    }
  }

  Future<void> _openEventKit(EventView view) async {
    var ownerUid = view.ownerUid ?? widget.ownerUid;
    var bandId = view.bandId ?? widget.bandId;
    final uid = ref.read(currentUserProvider).value?.uid;
    final Setlist setlist;
    try {
      // A link is an invitation for a guest: the owner and the band only look
      // at it, and a guest is asked before it is tied to their account.
      if (widget.token != null &&
          !_isOwner(uid, ownerUid, bandId) &&
          !await _isBandMember(bandId)) {
        if (!mounted || !await _agreesToClaim(view)) return;
        final claimed = await ref
            .read(eventShareServiceProvider)
            .claimShare(widget.token!);
        ownerUid = claimed['ownerUid'] as String? ?? ownerUid;
        bandId = claimed['bandId'] as String? ?? bandId;
      }
      setlist = _isOwner(uid, ownerUid, bandId)
          ? await _storedSetlist(view.setlistId)
          : setlistFromEventView(view, bandId, ownerUid: ownerUid);
    } catch (e, stack) {
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(
            e,
            what: 'Could not open the event kit.',
            stackTrace: stack,
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EventKitEditorScreen(
          setlist: setlist,
          bandId: bandId,
          ownerUid: ownerUid,
          access: view.access,
          isMember: false,
        ),
      ),
    );
    if (mounted) await _load();
  }

  /// False when it cannot be told; the server never ties a link to a member.
  Future<bool> _isBandMember(String? bandId) async {
    if (bandId == null) return false;
    // Listened to while waiting, as in [_storedSetlist].
    final keepAlive = ref.listenManual(bandsProvider, (_, _) {});
    try {
      return isEventGuestOf(await ref.read(bandsProvider.future), bandId) ==
          false;
    } catch (_) {
      return false;
    } finally {
      keepAlive.close();
    }
  }

  Future<bool> _agreesToClaim(EventView view) async {
    if (_claimAgreed) return true;
    final name = view.viewerName;
    return _claimAgreed = await ConfirmationDialog.showConfirmDialog(
      context,
      title: 'Use this link with your account?',
      message:
          'This link was made for ${name.isEmpty ? 'one guest' : name}. If you '
          'go on, it belongs to your account and nobody else can use it to '
          'edit.',
      confirmLabel: 'Use my account',
    );
  }

  /// The owner's own copy of the event.
  ///
  /// The editor gives an owner every area, so it must never open on what a
  /// link shares: the areas left out of the link look empty there, and the
  /// first change would save that emptiness over the real ones.
  Future<Setlist> _storedSetlist(String setlistId) async {
    // Listened to while waiting: nothing else on this page watches the list,
    // and a provider without listeners is paused and would never answer.
    final keepAlive = ref.listenManual(setlistsProvider, (_, _) {});
    try {
      final mine = await ref.read(setlistsProvider.future);
      return mine.firstWhere(
        (s) => s.id == setlistId,
        orElse: () => throw ApiError.notFound(
          message: 'This event is not in your setlists any more.',
        ),
      );
    } finally {
      keepAlive.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final view = _view;
    if (view == null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(MonoPulseSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ErrorBanner(
                  message: _error ?? 'Something went wrong.',
                  style: ErrorBannerStyle.card,
                  onRetry: _load,
                  showRetry: _canRetry,
                ),
                if (_unsent.isNotEmpty) ...[
                  const SizedBox(height: MonoPulseSpacing.md),
                  const Text('Your suggestion was not sent:'),
                  SelectableText(_unsent),
                ],
                const SizedBox(height: MonoPulseSpacing.md),
                CustomButton(
                  label: 'Open FlowGroove',
                  variant: ButtonVariant.outline,
                  onPressed: () => context.go('/main/home'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // Anyone granted an EDIT level has to sign in before they can use it —
    // editing carries an author, reading and suggesting never do. Without this
    // the link is a dead end for exactly the people given the most access.
    final needsSignIn =
        widget.token != null &&
        !_signedIn &&
        EventArea.all.any((a) => canEditArea(view.access, a));

    final ownerUid = view.ownerUid ?? widget.ownerUid;
    final bandId = view.bandId ?? widget.bandId;

    return Scaffold(
      appBar: AppBar(
        title: Text(view.name),
        actions: [
          if (_signedIn &&
              (ownerUid != null || bandId != null) &&
              (view.canSee(EventArea.stage) || view.canSee(EventArea.rider)))
            IconButton(
              tooltip: 'Event kit',
              icon: const Icon(Icons.theater_comedy_outlined),
              onPressed: () => _openEventKit(view),
            ),
        ],
      ),
      floatingActionButton: needsSignIn
          ? FloatingActionButton.extended(
              onPressed: _signInToEdit,
              icon: const Icon(Icons.login),
              label: const Text('Sign in to edit'),
            )
          : view.canSuggest
          ? FloatingActionButton.extended(
              onPressed: _suggest,
              icon: const Icon(Icons.rate_review_outlined),
              label: const Text('Suggest a change'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          children: [
            if (_error ?? view.copyNote case final note?)
              Padding(
                padding: const EdgeInsets.only(bottom: MonoPulseSpacing.md),
                child: ErrorBanner(
                  message: note,
                  style: ErrorBannerStyle.inline,
                  onRetry: _load,
                  showRetry: true,
                ),
              ),
            if (view.viewerName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: MonoPulseSpacing.md),
                child: Text(
                  'Shared with ${view.viewerName}',
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
              ),
            if (view.liveSessionId != null) ...[
              CustomButton(
                label: 'Join live',
                icon: Icons.podcasts,
                onPressed: () => context.go(
                  '/live?s=${Uri.encodeQueryComponent(view.liveSessionId!)}',
                ),
              ),
              const SizedBox(height: MonoPulseSpacing.md),
            ],
            if (view.canSee(EventArea.eventInfo)) ..._eventInfo(view),
            if (view.canSee(EventArea.runningOrder)) ..._runningOrder(view),
            if (view.stage != null) ..._stage(view),
            if (view.rider != null) ..._rider(view),
            ..._myRequests(view),
            const SizedBox(height: MonoPulseSpacing.fabClearance),
          ],
        ),
      ),
    );
  }

  /// What this person asked for, and what the band decided.
  ///
  /// Submitting used to be a one-way door: the suggestions subcollection is
  /// members-only, so the person who asked never learned the answer. These come
  /// back on the scoped payload, which works for an anonymous link holder too.
  List<Widget> _myRequests(EventView view) {
    if (view.mySuggestions.isEmpty) return const [];
    return [
      const SizedBox(height: MonoPulseSpacing.lg),
      _title('Your requests'),
      for (final s in view.mySuggestions)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.xs),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                switch (s.status) {
                  'accepted' => Icons.check_circle_outline,
                  'declined' => Icons.cancel_outlined,
                  _ => Icons.schedule,
                },
                size: 18,
                color: context.mp.textSecondary,
              ),
              const SizedBox(width: MonoPulseSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.description(
                            items: view.runningOrderItems ?? view.items,
                            songs: view.songs,
                          ) ??
                          (s.text.isEmpty ? s.action : s.text),
                      style: MonoPulseTypography.bodyMedium,
                    ),
                    if (s.proposal != null && s.text.isNotEmpty) Text(s.text),
                    Text(
                      switch (s.status) {
                        'accepted' => 'Accepted by the band',
                        'declined' => 'Declined',
                        _ => 'Waiting for the band',
                      },
                      style: MonoPulseTypography.bodySmall.copyWith(
                        color: context.mp.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _eventInfo(EventView view) => [
    _title('Event'),
    if (view.eventDateTime != null)
      _row(Icons.event, _formatDate(view.eventDateTime!)),
    if (view.eventLocation != null)
      _row(Icons.place_outlined, view.eventLocation!),
    if (view.description != null && view.description!.isNotEmpty)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.sm),
        child: Text(view.description!, style: MonoPulseTypography.bodyMedium),
      ),
    if (view.people.isNotEmpty) ...[
      const SizedBox(height: MonoPulseSpacing.md),
      _title('Line-up'),
      for (final p in view.people)
        _row(
          Icons.person_outline,
          '${p['name']}'
          '${(p['role'] as String? ?? '').isEmpty ? '' : ' — ${MusicRoleIcon.getDisplayName(p['role'] as String)}'}',
        ),
    ],
    const SizedBox(height: MonoPulseSpacing.lg),
  ];

  List<Widget> _runningOrder(EventView view) {
    // A song played twice arrives twice, in playing order: each time has its
    // own key and tempo.
    final copies = <String, List<Map<String, dynamic>>>{};
    for (final s in view.songs) {
      (copies[s['id'] as String? ?? ''] ??= []).add(s);
    }
    var n = 0;
    return [
      _title('Running order'),
      for (final item in view.items)
        if (item['type'] == 'break')
          Padding(
            padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.sm),
            child: Text(
              '— ${_breakLabel(item).toUpperCase()} —',
              style: MonoPulseTypography.labelSmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
          )
        else if (copies[item['songId'] as String? ?? ''] case final left?)
          _songTile(
            view,
            '${item['id']}',
            ++n,
            left.length > 1 ? left.removeAt(0) : left.first,
          ),
      if (view.songsTruncated)
        Text(
          'The list is cut. Ask the band for the rest of the songs.',
          style: MonoPulseTypography.bodySmall.copyWith(
            color: context.mp.textSecondary,
          ),
        ),
      const SizedBox(height: MonoPulseSpacing.lg),
    ];
  }

  /// Key, BPM and the chart appear only when songDetail was granted: a client
  /// asked for their first dance, not a transposition.
  Widget _songTile(
    EventView view,
    String itemId,
    int number,
    Map<String, dynamic> map,
  ) {
    final detailed = view.canSee(EventArea.songDetail);
    final leading = Text('$number', style: MonoPulseTypography.bodySmall);
    final title = Text('${map['title']}');
    final subtitle = Text(
      [
        map['artist'],
        if (detailed) map['ourKey'],
        if (detailed && map['ourBPM'] != null) '${map['ourBPM']} BPM',
      ].where((s) => s != null && '$s'.isNotEmpty).join(' · '),
    );
    final chart = detailed ? _chart(songFromEventView(map)) : const <Widget>[];
    if (chart.isEmpty) {
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: leading,
        title: title,
        subtitle: subtitle,
      );
    }
    return ExpansionTile(
      key: PageStorageKey('song-$itemId'),
      initiallyExpanded: true,
      dense: true,
      tilePadding: EdgeInsets.zero,
      shape: const Border(),
      collapsedShape: const Border(),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      leading: leading,
      title: title,
      subtitle: subtitle,
      children: chart,
    );
  }

  List<Widget> _chart(Song song) {
    final notes = song.notes?.trim() ?? '';
    return [
      if (notes.isNotEmpty) Text(notes, style: MonoPulseTypography.bodySmall),
      for (final section in song.sections)
        if ((section.chordChart?.trim() ?? '', section.notes.trim())
            case (final chart, final words)
            when chart.isNotEmpty || words.isNotEmpty) ...[
          const SizedBox(height: MonoPulseSpacing.sm),
          Text(section.name, style: MonoPulseTypography.labelMedium),
          if (chart.isNotEmpty)
            ChordChartView(
              chart: chart,
              lyricStyle: MonoPulseTypography.bodyMedium,
              lineSpacing: MonoPulseSpacing.xs,
            ),
          if (words.isNotEmpty)
            Text(words, style: MonoPulseTypography.bodyMedium),
        ],
    ];
  }

  List<Widget> _stage(EventView view) => [
    _title('Stage plot'),
    for (final entry in view.stage!.entries)
      if (entry.value is List && (entry.value as List).isNotEmpty)
        _row(
          Icons.grid_view_outlined,
          '${stageZoneLabel(entry.key)}: ${[for (final p in entry.value as List)
            if (p is Map) StagePlacement.fromJson(Map<String, dynamic>.from(p)).displayLabel].join(', ')}',
        ),
    const SizedBox(height: MonoPulseSpacing.lg),
  ];

  List<Widget> _rider(EventView view) => [
    _title('Equipment'),
    for (final item in view.rider!)
      _row(
        Icons.check_box_outline_blank,
        '${item['label']}${item['qty'] != null ? ' ×${item['qty']}' : ''}',
      ),
    const SizedBox(height: MonoPulseSpacing.lg),
  ];

  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(bottom: MonoPulseSpacing.sm),
    child: Text(
      text,
      style: MonoPulseTypography.titleMedium.copyWith(
        color: MonoPulseColors.accentOrange,
      ),
    ),
  );

  Widget _row(IconData icon, String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: MonoPulseSpacing.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: context.mp.textSecondary),
        const SizedBox(width: MonoPulseSpacing.sm),
        Expanded(child: Text(text, style: MonoPulseTypography.bodyMedium)),
      ],
    ),
  );

  /// A date picked without a time is stored as midnight.
  static String _formatDate(DateTime d) {
    final local = d.toLocal();
    return DateFormat(local.hasStartTime ? 'd MMM yyyy, HH:mm' : 'd MMM yyyy')
        .format(local);
  }
}

class _SuggestionDraft {
  const _SuggestionDraft(this.text, [this.proposal]);
  final String text;
  final Map<String, dynamic>? proposal;
}

class _SuggestSheet extends StatefulWidget {
  const _SuggestSheet({required this.view, this.draft, this.error});
  final EventView view;

  /// What could not be sent, to go on with, and why.
  final _SuggestionDraft? draft;
  final String? error;

  @override
  State<_SuggestSheet> createState() => _SuggestSheetState();
}

class _SuggestSheetState extends State<_SuggestSheet> {
  late final _controller = TextEditingController(text: widget.draft?.text);
  String? _selectedItemId;
  String? _selectedSongId;
  String _kind = 'note';
  late final List<Map<String, dynamic>> _items = [
    ...?widget.view.runningOrderItems,
  ];

  /// Takes over the choices of the draft that the event still offers.
  @override
  void initState() {
    super.initState();
    final proposal = widget.draft?.proposal;
    if (proposal == null || !_orderReady) return;
    _kind = proposal['kind'] as String;
    _selectedItemId =
        _items
                .where((item) => item['id'] == proposal['itemId'])
                .firstOrNull?['id']
            as String?;
    _selectedSongId =
        widget.view.suggestionCandidates
                .where((song) => song['id'] == proposal['songId'])
                .firstOrNull?['id']
            as String?;
    if (proposal['itemIds'] case final List<dynamic> order
        when proposal['baseFingerprint'] == widget.view.baseFingerprint) {
      _items.sort(
        (a, b) => order.indexOf(a['id']).compareTo(order.indexOf(b['id'])),
      );
    }
  }

  bool get _orderReady =>
      widget.view.canSee(EventArea.runningOrder) &&
      widget.view.runningOrderReady &&
      widget.view.baseFingerprint != null;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _titleFor(Map<String, dynamic> item) {
    final songId = item['songId'];
    final song = widget.view.songs.where((s) => s['id'] == songId).firstOrNull;
    return song?['title'] as String? ?? 'Song';
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
    child: SingleChildScrollView(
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
            Text(
              'Suggest a change',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: MonoPulseSpacing.sm),
            Text(
              _orderReady
                  ? 'Choose a change to suggest. The band decides — nothing changes automatically.'
                  : 'Ask the band about a change. The band decides — nothing changes automatically.',
              style: MonoPulseTypography.bodySmall,
            ),
            if (widget.error case final error?) ...[
              const SizedBox(height: MonoPulseSpacing.sm),
              ErrorBanner(message: error, style: ErrorBannerStyle.inline),
            ],
            if (_orderReady) ...[
              const SizedBox(height: MonoPulseSpacing.md),
              LabeledField(
                label: 'Change type',
                child: AppDropdownField<String>(
                  initialValue: _kind,
                  isExpanded: true,

                  items: const [
                    DropdownMenuItem(value: 'note', child: Text('Note')),
                    DropdownMenuItem(value: 'add', child: Text('Add a song')),
                    DropdownMenuItem(
                      value: 'remove',
                      child: Text('Remove a song occurrence'),
                    ),
                    DropdownMenuItem(value: 'reorder', child: Text('Reorder')),
                  ],
                  onChanged: (value) => setState(() => _kind = value!),
                ),
              ),
              if (_kind == 'add')
                if (widget.view.suggestionCandidates.isEmpty)
                  const Text('No songs open to suggest yet')
                else
                  SizedBox(
                    height: 200,
                    child: RadioGroup<String>(
                      groupValue: _selectedSongId,
                      onChanged: (value) =>
                          setState(() => _selectedSongId = value),
                      child: ListView(
                        children: [
                          for (final song in widget.view.suggestionCandidates)
                            RadioListTile<String>(
                              title: Text(song['title'] as String? ?? ''),
                              subtitle: Text(song['artist'] as String? ?? ''),
                              value: song['id'] as String,
                            ),
                        ],
                      ),
                    ),
                  ),
              if (_kind == 'remove')
                RadioGroup<String>(
                  groupValue: _selectedItemId,
                  onChanged: (value) => setState(() => _selectedItemId = value),
                  child: Column(
                    children: [
                      for (final (index, item) in _items.indexed)
                        if (item['type'] == 'song')
                          RadioListTile<String>(
                            title: Text('${index + 1}. ${_titleFor(item)}'),
                            value: item['id'] as String,
                          ),
                    ],
                  ),
                ),
              if (_kind == 'reorder')
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  onReorderItem: (oldIndex, newIndex) => setState(() {
                    _items.insert(newIndex, _items.removeAt(oldIndex));
                  }),
                  children: [
                    for (final item in _items)
                      ListTile(
                        key: ValueKey(item['id']),
                        title: Text(
                          item['type'] == 'break'
                              ? '— ${_breakLabel(item)} —'
                              : _titleFor(item),
                        ),
                        leading: const Icon(Icons.drag_handle),
                      ),
                  ],
                ),
            ] else ...[
              const SizedBox(height: MonoPulseSpacing.sm),
              const Text(
                'Typed running-order options are unavailable until the shared order is ready. You can still send a note.',
                style: MonoPulseTypography.bodySmall,
              ),
            ],
            const SizedBox(height: MonoPulseSpacing.md),
            if (_kind == 'note' || _kind == 'add' || !_orderReady)
              TextField(
                controller: _controller,
                autofocus: true,
                maxLines: 4,
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
            const SizedBox(height: MonoPulseSpacing.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                CustomButton(
                  onPressed: () {
                    final proposal = switch (_kind) {
                      'add' when _selectedSongId != null => {
                        'version': 1,
                        'kind': 'add',
                        'baseFingerprint': widget.view.baseFingerprint,
                        'songId': _selectedSongId,
                      },
                      'remove' when _selectedItemId != null => {
                        'version': 1,
                        'kind': 'remove',
                        'baseFingerprint': widget.view.baseFingerprint,
                        'itemId': _selectedItemId,
                      },
                      'reorder' => {
                        'version': 1,
                        'kind': 'reorder',
                        'baseFingerprint': widget.view.baseFingerprint,
                        'itemIds': [for (final item in _items) item['id']],
                      },
                      _ => null,
                    };
                    if ((_kind == 'remove' || _kind == 'add') &&
                        proposal == null) {
                      return;
                    }
                    Navigator.pop(
                      context,
                      _SuggestionDraft(_controller.text, proposal),
                    );
                  },
                  label: 'Send',
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
