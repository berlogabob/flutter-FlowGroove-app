import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../models/band.dart';
import '../../../models/rehearsal.dart';
import '../../../models/setlist.dart';
import '../../../providers/auth/auth_provider.dart';
import '../../../providers/data/data_providers.dart';
import '../../../services/analytics_service.dart';
import '../../../services/save_state.dart';
import '../../../theme/mono_pulse_theme.dart';
import '../../../utils/member_label.dart';
import '../../../utils/snackbar.dart';
import '../../../widgets/app_card.dart';
import '../../../widgets/confirmation_dialog.dart';
import '../../../widgets/custom_button.dart';
import '../../../widgets/custom_text_field.dart';
import '../../../widgets/primary_action_bar.dart';
import '../../../widgets/section_header.dart';
import '../../../widgets/standard_screen_scaffold.dart';
import '../../setlists/both_changed_message.dart';
import 'rehearsal_format.dart';
import 'rehearsal_presets.dart';

/// Create or edit a rehearsal proposal (candidate slots + members + setlist).
/// Saved through [Saves], which also keeps the text if it is refused.
class RehearsalEditScreen extends ConsumerStatefulWidget {
  const RehearsalEditScreen({required this.band, this.rehearsal, super.key});

  final Band band;
  final Rehearsal? rehearsal;

  @override
  ConsumerState<RehearsalEditScreen> createState() =>
      _RehearsalEditScreenState();
}

class _RehearsalEditScreenState extends ConsumerState<RehearsalEditScreen> {
  static const _uuid = Uuid();

  late final TextEditingController _title;
  late final TextEditingController _location;
  late final TextEditingController _notes;

  final List<CandidateSlot> _slots = [];
  // uid -> 'required' | 'optional' (absent = not invited)
  final Map<String, String> _roles = {};
  String? _setlistId;
  DateTime? _responseDeadline;
  late String _venueType;
  bool _saving = false;

  /// Form state when the screen opened; Back asks before discarding anything
  /// that differs from it.
  late final String _initialSnapshot;

  @override
  void initState() {
    super.initState();
    final r = widget.rehearsal;
    _title = TextEditingController(text: r?.title ?? '');
    _location = TextEditingController(text: r?.location ?? '');
    _notes = TextEditingController(text: r?.notes ?? '');
    _responseDeadline = r?.responseDeadline;
    _venueType = r?.effectiveVenueType ?? Rehearsal.venueUndecided;
    if (r != null) {
      _slots.addAll(r.candidateSlots);
      for (final uid in r.requiredMemberUids) {
        _roles[uid] = 'required';
      }
      for (final uid in r.optionalMemberUids) {
        _roles[uid] = 'optional';
      }
      _setlistId = r.setlistId;
    } else {
      // Smart default (P1-7): a new rehearsal invites the whole band; tap a
      // member to make them optional or leave them out.
      for (final m in widget.band.members) {
        _roles[m.uid] = 'required';
      }
    }
    _initialSnapshot = _snapshot();
  }

  @override
  void dispose() {
    _title.dispose();
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _addSlot() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final start = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 19, minute: 0),
      helpText: 'Start time',
    );
    if (start == null || !mounted) return;
    final end = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: (start.hour + 2) % 24, minute: start.minute),
      helpText: 'End time',
    );
    if (end == null) return;

    final startDt = DateTime(
      date.year,
      date.month,
      date.day,
      start.hour,
      start.minute,
    );
    final endDt = slotEnd(startDt, hour: end.hour, minute: end.minute);
    setState(() {
      _slots.add(
        CandidateSlot(
          id: _uuid.v4(),
          startTime: startDt,
          endTime: endDt,
          utcOffset: startDt.timeZoneOffset.inMinutes,
        ),
      );
      _slots.sort((a, b) => a.startTime.compareTo(b.startTime));
    });
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: _deadlineDay(now),
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: _responseDeadline == null
          ? const TimeOfDay(hour: 18, minute: 0)
          : TimeOfDay.fromDateTime(_responseDeadline!),
      helpText: 'Respond by',
    );
    if (time == null) return;
    setState(() {
      _responseDeadline = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  /// The day the deadline picker opens on. One that has passed is not on offer
  /// any more, and the picker fails when it is asked to open there.
  DateTime _deadlineDay(DateTime now) {
    final stored = _responseDeadline;
    return stored != null && stored.isAfter(now) ? stored : now;
  }

  /// "Same as last time" (P1-7): members, setlist, venue, notes and title of
  /// the band's last rehearsal, with its times moved to the coming week(s).
  void _applyLast(Rehearsal last) {
    final memberUids = {for (final m in widget.band.members) m.uid};
    setState(() {
      _title.text = last.title == 'Rehearsal' ? '' : last.title;
      _slots
        ..clear()
        ..addAll(repeatSlots(last, DateTime.now(), _uuid.v4));
      _roles.clear();
      for (final uid in last.requiredMemberUids) {
        if (memberUids.contains(uid)) _roles[uid] = 'required';
      }
      for (final uid in last.optionalMemberUids) {
        if (memberUids.contains(uid)) _roles[uid] = 'optional';
      }
      _setlistId = last.setlistId;
      _venueType = last.effectiveVenueType;
      _location.text = last.location ?? '';
      _notes.text = last.notes ?? '';
      _responseDeadline = null;
    });
  }

  void _cycleRole(String uid) {
    setState(() {
      final current = _roles[uid];
      if (current == null) {
        _roles[uid] = 'required';
      } else if (current == 'required') {
        _roles[uid] = 'optional';
      } else {
        _roles.remove(uid);
      }
    });
  }

  Future<void> _save() async {
    // Title is optional — date/time identifies a rehearsal well enough.
    final title = _title.text.trim().isEmpty ? 'Rehearsal' : _title.text.trim();
    if (_slots.isEmpty) {
      _snack('Add at least one time option');
      return;
    }
    final uid = ref.read(currentUserProvider).value?.uid;
    if (uid == null) return;

    setState(() => _saving = true);
    final existing = widget.rehearsal;
    final now = DateTime.now();
    final requiredUids = [
      for (final e in _roles.entries)
        if (e.value == 'required') e.key,
    ];
    final optionalUids = [
      for (final e in _roles.entries)
        if (e.value == 'optional') e.key,
    ];
    final location =
        _venueType == Rehearsal.venueCustom && _location.text.trim().isNotEmpty
        ? _location.text.trim()
        : null;
    final notes = _notes.text.trim().isEmpty ? null : _notes.text.trim();

    final repository = ref.read(rehearsalRepositoryProvider);
    var bothChanged = const <String>{};
    // Without its confirmed time a rehearsal is not confirmed any more.
    final confirmedTimeRemoved =
        existing?.confirmedSlot != null &&
        _slots.every((s) => s.id != existing!.confirmedSlotId);
    final votingReopened =
        confirmedTimeRemoved && existing!.status == Rehearsal.statusConfirmed;
    // Built here and only sent by [write], which can run again later.
    final Future<void> Function() write;
    if (existing == null) {
      final created = Rehearsal(
        id: _saveId,
        bandId: widget.band.id,
        createdBy: uid,
        title: title,
        candidateSlots: [..._slots],
        requiredMemberUids: requiredUids,
        optionalMemberUids: optionalUids,
        setlistId: _setlistId,
        setlistScope: _setlistId == null ? null : Rehearsal.scopeBand,
        location: location,
        notes: notes,
        responseDeadline: _responseDeadline,
        venueType: _venueType,
        createdAt: now,
        updatedAt: now,
      );
      write = () => repository.saveRehearsal(created);
    } else {
      // Whatever was left alone is passed on exactly as stored: a tidied-up
      // copy would count as a change and be saved over someone else's.
      final sameVenue = _venueType == existing.effectiveVenueType;
      final samePlace =
          sameVenue && _location.text == (existing.location ?? '');
      final sameSetlist = _setlistId == existing.setlistId;
      final edited = existing.copyWith(
        bandId: widget.band.id,
        title: _title.text == existing.title ? existing.title : title,
        candidateSlots: [..._slots],
        status: votingReopened ? Rehearsal.statusCollecting : existing.status,
        confirmedSlotId: confirmedTimeRemoved ? null : existing.confirmedSlotId,
        requiredMemberUids: requiredUids,
        optionalMemberUids: optionalUids,
        setlistId: _setlistId,
        setlistScope: sameSetlist
            ? existing.setlistScope
            : (_setlistId == null ? null : Rehearsal.scopeBand),
        location: samePlace ? existing.location : location,
        notes: _notes.text == (existing.notes ?? '') ? existing.notes : notes,
        responseDeadline: _responseDeadline,
        venueType: sameVenue ? existing.venueType : _venueType,
        updatedAt: now,
      );
      write = () => repository
          .saveRehearsalEdit(edited, original: existing)
          .then((result) => bothChanged = result);
    }

    final result = await ref
        .read(savesProvider.notifier)
        .save(
          account: uid,
          id: _saveId,
          what: title == 'Rehearsal' ? title : 'Rehearsal "$title"',
          text: [
            title,
            for (final slot in _slots) formatSlotRange(slot),
            ?location,
            ?notes,
          ].join('\n'),
          write: write,
        );
    if (existing == null && result.state != SaveState.notSaved) {
      AnalyticsService.logRehearsalCreated(bandId: widget.band.id);
    }
    if (!mounted) return;
    if (result.state == SaveState.notSaved) {
      setState(() => _saving = false);
      _snack(result.message);
      return;
    }
    final stop = result.message.endsWith('.') ? '' : '.';
    _snack(
      [
        if (votingReopened || bothChanged.isNotEmpty)
          '${result.message}$stop'
        else
          result.message,
        if (votingReopened)
          'Voting is open again because the confirmed time was removed.',
        if (bothChanged.isNotEmpty) bothChangedMessage(bothChanged),
      ].join(' '),
    );
    context.pop();
  }

  /// Also the new rehearsal's id, so saving twice makes one rehearsal.
  final _saveId = _uuid.v4();

  void _snack(String msg) => showAppSnackBar(context, msg);

  @override
  Widget build(BuildContext context) {
    final setlistsAsync = ref.watch(bandSetlistsProvider(widget.band.id));

    // canPop is always false and the decision is made at pop time: text edits
    // don't rebuild the screen, so a canPop computed in build would be stale.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) => _onBackRequested(didPop),
      child: _buildForm(context, setlistsAsync),
    );
  }

  Widget _buildForm(
    BuildContext context,
    AsyncValue<List<Setlist>> setlistsAsync,
  ) {
    return StandardScreenScaffold(
      title: widget.rehearsal == null ? 'New Rehearsal' : 'Edit Rehearsal',
      body: ListView(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        children: [
          if (widget.rehearsal == null) ...[
            _sameAsLast(),
            const SizedBox(height: MonoPulseSpacing.md),
          ],
          CustomTextField(
            label: 'Title (optional)',
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          _sectionLabel('Time options'),
          for (final slot in _slots)
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.schedule),
              title: Text(formatSlotRange(slot)),
              trailing: IconButton(
                tooltip: 'Remove time option',
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _slots.remove(slot)),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.add),
              label: const Text('Add time option'),
              onPressed: _addSlot,
            ),
          ),
          const SizedBox(height: MonoPulseSpacing.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.alarm),
              label: Text(
                _responseDeadline == null
                    ? 'Set response deadline (optional)'
                    : 'Respond by ${formatDeadline(_responseDeadline!)}',
              ),
              onPressed: _pickDeadline,
            ),
          ),
          if (_responseDeadline != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _responseDeadline = null),
                child: const Text('Clear deadline'),
              ),
            ),
          const SizedBox(height: MonoPulseSpacing.lg),
          _sectionLabel('Members (tap: Required → Optional → off)'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in widget.band.members)
                FilterChip(
                  label: Text(
                    '${memberLabel(displayName: m.displayName, email: m.email)}'
                    '${_roles[m.uid] == null ? '' : ' · ${_roles[m.uid]}'}',
                  ),
                  selected: _roles[m.uid] != null,
                  onSelected: (_) => _cycleRole(m.uid),
                ),
            ],
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          _sectionLabel('Setlist (optional)'),
          setlistsAsync.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => const Text('Could not load setlists'),
            data: (setlists) => DropdownButton<String?>(
              isExpanded: true,
              value: _setlistId,
              dropdownColor: context.mp.surfaceRaised,
              borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
              hint: const Text('No setlist'),
              items: [
                const DropdownMenuItem(child: Text('No setlist')),
                for (final Setlist s in setlists)
                  DropdownMenuItem(value: s.id, child: Text(s.name)),
                // Deleted since. The chosen value must be among the items.
                if (_setlistId != null &&
                    setlists.every((s) => s.id != _setlistId))
                  DropdownMenuItem(
                    value: _setlistId,
                    child: const Text('Setlist not available'),
                  ),
              ],
              onChanged: (v) => setState(() => _setlistId = v),
            ),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          _sectionLabel('Venue'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Not decided'),
                selected: _venueType == Rehearsal.venueUndecided,
                onSelected: (_) =>
                    setState(() => _venueType = Rehearsal.venueUndecided),
              ),
              ChoiceChip(
                label: const Text('Custom place'),
                selected: _venueType == Rehearsal.venueCustom,
                onSelected: (_) =>
                    setState(() => _venueType = Rehearsal.venueCustom),
              ),
            ],
          ),
          if (_venueType == Rehearsal.venueCustom) ...[
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(
              label: 'Location',
              controller: _location,
              hint: 'e.g. Studio A',
            ),
          ],
          const SizedBox(height: MonoPulseSpacing.lg),
          CustomTextField(
            label: 'Notes (optional)',
            controller: _notes,
            maxLines: 3,
          ),
        ],
      ),
      // Pinned like the setlist and band forms: this is the longest form in
      // the app and its Save used to scroll out of reach.
      primaryAction: PrimaryActionBar(
        label: 'Save',
        onPressed: _saving ? null : _save,
        isLoading: _saving,
      ),
    );
  }

  /// One tap to repeat the last rehearsal. Always laid out for a new
  /// rehearsal (S4): disabled, with a reason, while the band has none.
  Widget _sameAsLast() {
    final last = lastRehearsal(
      ref.watch(bandRehearsalsProvider(widget.band.id)).value ?? const [],
    );
    final slot = last?.confirmedSlot ?? last?.candidateSlots.firstOrNull;
    final summary = last == null
        ? 'No earlier rehearsal yet'
        : [
            if (slot != null) formatSlotRange(slot),
            '${last.requiredMemberUids.length + last.optionalMemberUids.length}'
                ' members',
          ].join(' · ');
    return AppCard(
      padding: const EdgeInsets.all(MonoPulseSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Same as last time',
                  style: MonoPulseTypography.labelLarge,
                ),
                const SizedBox(height: MonoPulseSpacing.xxs),
                Text(
                  summary,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: MonoPulseSpacing.sm),
          CustomButton(
            label: 'Use',
            icon: Icons.history,
            variant: ButtonVariant.tonal,
            size: ButtonSize.small,
            onPressed: last == null ? null : () => _applyLast(last),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) =>
      SectionHeader(text, textStyle: Theme.of(context).textTheme.titleSmall);

  String _snapshot() {
    final roles = _roles.entries.map((e) => '${e.key}=${e.value}').toList()
      ..sort();
    return [
      _title.text.trim(),
      _location.text.trim(),
      _notes.text.trim(),
      for (final s in _slots)
        '${s.startTime.toIso8601String()}/${s.endTime.toIso8601String()}',
      ...roles,
      _setlistId ?? '',
      _responseDeadline?.toIso8601String() ?? '',
      _venueType,
    ].join('|');
  }

  bool get _hasUnsavedChanges => _snapshot() != _initialSnapshot;

  Future<void> _onBackRequested(bool didPop) async {
    if (didPop) return;
    final navigator = Navigator.of(context);
    if (!_hasUnsavedChanges ||
        await ConfirmationDialog.showDeleteDialog(
          context,
          title: 'Discard changes?',
          message: 'You have unsaved changes. Discard them?',
          confirmLabel: 'Discard',
        )) {
      if (mounted) navigator.pop();
    }
  }
}
