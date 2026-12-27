import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../models/band.dart';
import '../../models/event_access.dart';
import '../../models/event_kit.dart';
import '../../models/event_kit_merge.dart';
import '../../models/lineup.dart';
import '../../models/setlist.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../repositories/firestore_timeout.dart';
import '../../repositories/setlist_repository.dart';
import '../../services/analytics_service.dart';
import '../../services/event_share_service.dart';
import '../../services/save_state.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/event_share_url.dart';
import '../../utils/member_label.dart';
import '../../utils/music_role_icon.dart';
import '../../utils/snackbar.dart';
import '../../utils/stage_gear.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/bottom_nav_or_action_bar.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/error_banner.dart';
import '../../widgets/section_header.dart';
import '../../widgets/share_sheet.dart';
import '../../widgets/user_avatar.dart';
import '../../widgets/confirmation_dialog.dart';
import 'both_changed_message.dart';

/// Event Kit editor (#53): who stands where (3×3 stage zone grid), crew &
/// guests, and the rider checklist. Every mutation autosaves the setlist.
// ponytail: zone grid, not a free-drag canvas — upgrade if beta asks.
class EventKitEditorScreen extends ConsumerStatefulWidget {
  const EventKitEditorScreen({
    required this.setlist,
    this.bandId,
    this.ownerUid,
    this.access = const {},
    this.isMember = true,
    super.key,
  });

  final Setlist setlist;
  final String? bandId;
  final String? ownerUid;

  /// Which areas this viewer may see and change (`area -> view|edit`).
  ///
  /// A band member arrives with every area at `edit`; a claimed sound engineer
  /// with `stage: edit` and `rider: view`. A personal owner has everything;
  /// a personal guest keeps the access returned by the event callable.
  final Map<String, String> access;

  /// The roster is not an area — it is what the grants are DERIVED from, and
  /// the rules refuse an area editor's write to it. So crew management and the
  /// share links belong to band members or the personal owner.
  final bool isMember;

  @override
  ConsumerState<EventKitEditorScreen> createState() =>
      _EventKitEditorScreenState();
}

class _EventKitEditorScreenState extends ConsumerState<EventKitEditorScreen> {
  late EventKit _kit = widget.setlist.eventKit ?? const EventKit();

  /// Per area: the kit before the first refused change, and the saves refused.
  final _unsaved = <String, ({EventKit before, Set<String> ids})>{};

  List<BandMember> get _members {
    if (widget.bandId == null) return const [];
    final bands = ref.read(bandsProvider).value ?? [];
    return bands.where((b) => b.id == widget.bandId).firstOrNull?.members ??
        const [];
  }

  bool get _isOwner =>
      widget.bandId == null &&
      (widget.ownerUid == null ||
          widget.ownerUid == ref.read(currentUserProvider).value?.uid);

  bool get _isMember => widget.bandId == null ? _isOwner : widget.isMember;

  Map<String, String> get _access =>
      _isOwner || (widget.bandId != null && widget.access.isEmpty)
      ? {for (final a in EventArea.all) a: EventAccessLevel.edit}
      : widget.access;

  bool _canView(String area) => canViewArea(_access, area);
  bool _canEdit(String area) => canEditArea(_access, area);

  bool get _canManageShares {
    final uid = ref.watch(currentUserProvider).value?.uid;
    if (uid == null || uid.isEmpty) return false;
    if (widget.bandId != null) {
      return ref.watch(canEditBandProvider(widget.bandId!));
    }
    return widget.ownerUid == uid && ref.watch(canEditProvider);
  }

  Future<void> _showShareInventory() async {
    final uid = ref.read(currentUserProvider).value?.uid;
    final bandId = widget.bandId;
    final allowed =
        uid != null &&
        uid.isNotEmpty &&
        (bandId != null
            ? ref.read(canEditBandProvider(bandId))
            : widget.ownerUid == uid && ref.read(canEditProvider));
    if (!allowed) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _ShareInventoryDialog(
        service: ref.read(eventShareServiceProvider),
        bandId: bandId,
        ownerUid: bandId == null ? widget.ownerUid : null,
        setlistId: widget.setlist.id,
      ),
    );
  }

  /// Which songs each person is assigned to (set in the setlist editor).
  Map<String, List<int>> get _songNumbers =>
      songNumbersByPerformer(widget.setlist.effectiveItems);

  /// Saves ONE change in ONE area.
  ///
  /// Not a whole-setlist or whole-area save: stage and rider have their own
  /// permissions and several editors (a sound engineer moving speakers, the
  /// band ticking off the rider), so writing more than what was changed here
  /// would erase whoever saved first.
  Future<void> _save(
    String area, {
    required EventKit before,
    required EventKit after,
  }) async {
    final uid = ref.read(currentUserProvider).value?.uid;
    final repository = ref.read(setlistRepositoryProvider);
    final saves = ref.read(savesProvider.notifier);
    // What was refused before goes along with this change, under its id.
    final failed = _unsaved.remove(area);
    final base = failed?.before ?? before;
    final id = failed?.ids.first ?? const Uuid().v4();
    for (final other in failed?.ids.skip(1) ?? const <String>[]) {
      unawaited(saves.remove(UnsavedText(id: other, what: '', text: '')));
    }
    EventKitEditResult? stored;
    final result = await saves.save(
      account: uid ?? '',
      id: id,
      what: 'Event kit "${widget.setlist.name}"',
      text: _areaText(area, after),
      write: () async {
        try {
          stored = await repository.editEventKitArea(
            setlistId: widget.setlist.id,
            area: area,
            before: base,
            after: after,
            bandId: widget.bandId,
            uid: widget.ownerUid ?? uid,
          );
        } on WriteStillWaiting catch (e) {
          unawaited(e.write.catchError((Object _) => _refused(area, id, base)));
          rethrow;
        } catch (_) {
          _refused(area, id, base);
          rethrow;
        }
      },
    );
    if (result.state != SaveState.synced) {
      if (mounted) {
        showAppSnackBar(context, result.message);
      } else {
        final refused = result.state == SaveState.notSaved;
        showGlobalSnackBar(result.message, error: refused);
      }
    }
    if (!mounted || stored == null) return;
    final (:value, :bothChanged) = stored!;
    // Show what is stored now, with whatever is not saved or newer here.
    if (value != null) {
      final shown = _unsaved[area]?.before ?? after;
      _rebase(area, {area: value}, before: shown, after: _kit);
    }
    if (bothChanged.isNotEmpty) {
      showAppSnackBar(context, bothChangedMessage(bothChanged));
    }
  }

  /// Keeps a refused change on screen, to be saved by Retry or with the next
  /// change of its [area].
  void _refused(String area, String id, EventKit before) {
    final old = _unsaved[area];
    _unsaved[area] = (before: old?.before ?? before, ids: {...?old?.ids, id});
    if (mounted) setState(() {});
  }

  /// Shows [onto] with the difference between [before] and [after] applied.
  void _rebase(
    String area,
    Map<String, dynamic> onto, {
    required EventKit before,
    required EventKit after,
  }) {
    final merged = mergeEventKitArea(
      area,
      before: before,
      after: after,
      current: onto,
    );
    setState(
      () => _kit = EventKit.fromJson({..._kit.toJson(), area: merged.value}),
    );
  }

  void _mutate(EventKit next, String area) {
    final before = _kit;
    setState(() => _kit = next);
    _save(area, before: before, after: next);
  }

  // ---- stage ----

  Future<void> _addToZone(String zoneId) async {
    final placements = await showAppSheet<List<StagePlacement>>(
      context: context,
      builder: (_) => _AddPlacementSheet(
        members: _members,
        placedLabels: {
          for (final list in _kit.stage.values)
            for (final placement in list) placement.label,
        },
      ),
    );
    if (placements == null || placements.isEmpty) return;
    final zone = [
      ..._kit.stage[zoneId] ?? const <StagePlacement>[],
      ...placements,
    ];
    _mutate(_kit.copyWith(stage: {..._kit.stage, zoneId: zone}), 'stage');
  }

  void _removeFromZone(String zoneId, StagePlacement p) {
    final zone = [..._kit.stage[zoneId] ?? const <StagePlacement>[]]..remove(p);
    _mutate(_kit.copyWith(stage: {..._kit.stage, zoneId: zone}), 'stage');
  }

  // ---- people / rider ----

  Future<void> _addPerson() async {
    final person = await showAppSheet<EventPerson>(
      context: context,
      builder: (_) => const _AddPersonSheet(),
    );
    if (person == null) return;
    _mutate(_kit.copyWith(people: [..._kit.people, person]), 'people');
  }

  Future<void> _editPerson(EventPerson person) async {
    final edited = await showAppSheet<EventPerson>(
      context: context,
      builder: (_) => _AddPersonSheet(person: person),
    );
    if (edited == null) return;
    _mutate(
      _kit.copyWith(
        people: [for (final p in _kit.people) p.id == person.id ? edited : p],
      ),
      'people',
    );
  }

  /// Mint a link for one person and show it, to copy or share.
  ///
  /// The raw token comes back exactly once — only its hash is stored — so the
  /// sheet is the only place to take it from. Losing it just means minting
  /// another.
  Future<void> _share(EventPerson person) async {
    final bandId = widget.bandId;
    if (person.access.isEmpty) {
      showAppSnackBar(
        context,
        '${person.name} has no access yet — set a role first.',
      );
      return;
    }
    try {
      final token = await ref
          .read(eventShareServiceProvider)
          .createShare(
            bandId: bandId,
            ownerUid: bandId == null
                ? ref.read(currentUserProvider).value?.uid
                : null,
            setlistId: widget.setlist.id,
            participantId: person.id,
          );
      await AnalyticsService.logEventShareCreated();
      if (!mounted) return;
      final summary = 'they will see ${_areaSummary(person.access)}.';
      final copied = await showAppSheet<bool>(
        context: context,
        builder: (_) => _NewLinkSheet(
          name: person.name,
          link: eventShareUrl(token),
          summary: summary,
        ),
      );
      if (copied != true || !mounted) return;
      showAppSnackBar(context, 'Link for ${person.name} copied — $summary');
    } catch (e, stack) {
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(e, what: 'Could not create the link.', stackTrace: stack),
        );
      }
    }
  }

  static String _areaSummary(Map<String, String> access) {
    final parts = [
      for (final area in EventArea.all)
        if (canViewArea(access, area))
          canEditArea(access, area)
              ? '${EventArea.label(area)} (can edit)'
              : EventArea.label(area),
    ];
    return parts.isEmpty ? 'nothing yet' : parts.join(', ');
  }

  Future<void> _addRiderItem() async {
    final label = await showAppSheet<String>(
      context: context,
      builder: (_) => const _AddRiderSheet(),
    );
    if (label == null || label.isEmpty) return;
    _mutate(
      _kit.copyWith(
        rider: [
          ..._kit.rider,
          RiderItem(label: label),
        ],
      ),
      'rider',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.mp.black,
      bottomNavigationBar: AppBottomBar.actions(
        onBack: () => Navigator.pop(context, _kit),
        title: 'Event kit',
      ),
      body: SafeArea(
        bottom: false,
        child: _withRetry(
          padding: const EdgeInsets.all(MonoPulseSpacing.lg),
          children: [
            if (_canManageShares)
              _SuggestionCandidatesEditor(
                bandId: widget.bandId,
                ownerUid: widget.bandId == null ? widget.ownerUid : null,
                setlistId: widget.setlist.id,
              ),
            if (_canView(EventArea.stage)) ...[
              _sectionTitle('Stage plot'),
              Text(
                _canEdit(EventArea.stage)
                    ? 'Tap a zone to place people and gear. Long-press a chip to '
                          'remove it. Top row is the back of the stage.'
                    : 'Shared with you to read. Top row is the back of the stage.',
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textSecondary,
                ),
              ),
              const SizedBox(height: MonoPulseSpacing.md),
              _stageGrid(),
              const SizedBox(height: MonoPulseSpacing.xs),
              Center(
                child: Text(
                  '▼ audience ▼',
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
            ],
            // The roster carries who else is on the gig and, for members, the
            // share links. An area editor has no business reshaping it — and
            // the rules refuse the write anyway, so never offer it.
            if (_isMember) ...[
              _sectionTitle('Crew & guests'),
              if (_canManageShares)
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.link, size: 18),
                    label: const Text('Share links inventory'),
                    onPressed: _showShareInventory,
                  ),
                ),
              for (final p in _kit.people)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.badge_outlined),
                  title: Text(p.name),
                  onTap: _canEdit(EventArea.eventInfo)
                      ? () => _editPerson(p)
                      : null,
                  subtitle: Text(
                    [
                      EventRole.label(p.role),
                      if (_songNumbers[p.id] case final songs?
                          when songs.isNotEmpty)
                        songs.map((n) => '#$n').join(', '),
                      if (p.notes != null) p.notes!,
                    ].join(' · '),
                  ),
                  trailing: !_canEdit(EventArea.eventInfo)
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.link, size: 18),
                              tooltip: 'Share this event with ${p.name}',
                              onPressed: () => _share(p),
                            ),
                            IconButton(
                              tooltip: 'Remove person',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () => _mutate(
                                _kit.copyWith(
                                  people: [..._kit.people]..remove(p),
                                ),
                                'people',
                              ),
                            ),
                          ],
                        ),
                ),
              if (_canEdit(EventArea.eventInfo))
                ActionChip(
                  avatar: const Icon(Icons.person_add_alt, size: 18),
                  label: const Text('Add person'),
                  onPressed: _addPerson,
                ),
              const SizedBox(height: MonoPulseSpacing.lg),
            ],
            if (_canView(EventArea.rider)) ...[
              _sectionTitle('Rider / equipment'),
              for (final r in _kit.rider)
                CheckboxListTile(
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    '${r.label}${r.qty != null ? ' ×${r.qty}' : ''}',
                    style: r.done
                        ? TextStyle(
                            decoration: TextDecoration.lineThrough,
                            color: context.mp.textSecondary,
                          )
                        : null,
                  ),
                  value: r.done,
                  onChanged: !_canEdit(EventArea.rider)
                      ? null
                      : (v) => _mutate(
                          _kit.copyWith(
                            rider: [
                              for (final item in _kit.rider)
                                item == r
                                    ? item.copyWith(done: v ?? false)
                                    : item,
                            ],
                          ),
                          'rider',
                        ),
                  secondary: !_canEdit(EventArea.rider)
                      ? null
                      : IconButton(
                          tooltip: 'Remove rider item',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () => _mutate(
                            _kit.copyWith(rider: [..._kit.rider]..remove(r)),
                            'rider',
                          ),
                        ),
                ),
              if (_canEdit(EventArea.rider))
                ActionChip(
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('Add rider item'),
                  onPressed: _addRiderItem,
                ),
              const SizedBox(height: MonoPulseSpacing.lg),
            ],
            if (_isMember) ...[
              _sectionTitle('Role cards'),
              Text(
                'Everyone involved in this event — band, crew and guests. '
                'These print in the event-guide PDF.',
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textSecondary,
                ),
              ),
              const SizedBox(height: MonoPulseSpacing.md),
              _roleCards(),
            ],
            const SizedBox(height: 96),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String t) => SectionHeader(t);

  /// The page's list, under a message with Retry while something is not saved.
  Widget _withRetry({
    required EdgeInsets padding,
    required List<Widget> children,
  }) => Column(
    children: [
      if (_unsaved.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.lg),
          child: ErrorBanner(
            message: 'Your last changes are not saved.',
            style: ErrorBannerStyle.inline,
            showRetry: true,
            onRetry: () {
              final areas = [..._unsaved.keys];
              setState(() {
                for (final area in areas) {
                  _save(area, before: _kit, after: _kit);
                }
              });
            },
          ),
        ),
      Expanded(
        child: ListView(padding: padding, children: children),
      ),
    ],
  );

  /// Role cards (#54): band members + crew/guests, initials-avatar cards.
  ///
  /// Built from [lineupFor] rather than by concatenating the two lists: once a
  /// roster entry is linked to a member's account (which is how event guests
  /// work), naive concatenation renders that person twice.
  Widget _roleCards() {
    final cards = <({String name, String role, String? notes})>[
      for (final p in lineupFor(_kit, _members))
        (
          name: p.name.isEmpty ? 'Member' : p.name,
          role: p.role.isEmpty ? 'Band' : p.role,
          notes: p.notes,
        ),
    ];
    if (cards.isEmpty) {
      return Text(
        'No people yet — band members appear here automatically for band '
        'setlists; add crew above.',
        style: MonoPulseTypography.bodySmall.copyWith(
          color: context.mp.textTertiary,
        ),
      );
    }
    return Wrap(
      spacing: MonoPulseSpacing.md,
      runSpacing: MonoPulseSpacing.md,
      children: [for (final c in cards) _roleCard(c)],
    );
  }

  Widget _roleCard(({String name, String role, String? notes}) c) {
    return SizedBox(
      width: 150,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.md),
          child: Column(
            children: [
              UserAvatar(photoURL: null, displayName: c.name, radius: 22),
              const SizedBox(height: MonoPulseSpacing.sm),
              Text(
                c.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MonoPulseTypography.bodyMedium.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                EventRole.label(c.role),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: MonoPulseColors.accentOrange,
                ),
              ),
              if (c.notes != null)
                Text(
                  c.notes!,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stageGrid() {
    return Column(
      children: [
        for (var row = 0; row < 3; row++)
          // IntrinsicHeight equalizes cell heights per row; a bare `stretch`
          // would demand infinite height inside the ListView.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var col = 0; col < 3; col++)
                  Expanded(child: _zoneCell(stageZoneIds[row * 3 + col])),
              ],
            ),
          ),
      ],
    );
  }

  Widget _zoneCell(String zoneId) {
    final placements = _kit.stage[zoneId] ?? const <StagePlacement>[];
    return Padding(
      padding: const EdgeInsets.all(1),
      child: InkWell(
        // Inert when the plot is shared read-only — no add affordance at
        // all, rather than a control that taps into a permission error.
        onTap: _canEdit(EventArea.stage) ? () => _addToZone(zoneId) : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 84),
          padding: const EdgeInsets.all(MonoPulseSpacing.xs),
          decoration: BoxDecoration(
            color: context.mp.surface,
            border: Border.all(color: context.mp.borderDefault),
            borderRadius: BorderRadius.circular(MonoPulseRadius.xsmall),
          ),
          child: Semantics(
            label: stageZoneLabel(zoneId),
            child: Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                if (placements.isEmpty)
                  Icon(Icons.add, size: 14, color: context.mp.textTertiary),
                for (final p in placements)
                  GestureDetector(
                    onLongPress: _canEdit(EventArea.stage)
                        ? () => _removeFromZone(zoneId, p)
                        : null,
                    child: Chip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      avatar: Text(
                        p.icon ?? StageGear.iconFor(p.label, kind: p.kind),
                        style: MonoPulseTypography.labelSmall,
                      ),
                      label: Text(
                        p.displayLabel,
                        style: MonoPulseTypography.labelSmall,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddPlacementSheet extends StatefulWidget {
  const _AddPlacementSheet({required this.members, required this.placedLabels});

  final List<BandMember> members;
  final Set<String> placedLabels;

  @override
  State<_AddPlacementSheet> createState() => _AddPlacementSheetState();
}

class _AddPlacementSheetState extends State<_AddPlacementSheet> {
  final _search = TextEditingController();
  final List<({StagePlacement placement, GearEntry? entry})> _picks = [];
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _memberPicked(BandMember member) =>
      _picks.any((pick) => pick.placement.uid == member.uid);

  bool _gearPicked(GearEntry entry) =>
      _picks.any((pick) => pick.entry?.id == entry.id);

  void _toggleMember(BandMember member) {
    final index = _picks.indexWhere((pick) => pick.placement.uid == member.uid);
    setState(() {
      if (index != -1) {
        _picks.removeAt(index);
        return;
      }
      final label = memberLabel(
        displayName: member.displayName,
        email: member.email,
      );
      final icon = member.musicRoles.isEmpty
          ? '🧑'
          : MusicRoleIcon.getIcon(member.musicRoles.first) ?? '🧑';
      _picks.add((
        placement: StagePlacement(
          kind: 'member',
          uid: member.uid,
          label: label,
          icon: icon,
        ),
        entry: null,
      ));
    });
  }

  void _toggleGear(GearEntry entry) {
    final index = _picks.indexWhere((pick) => pick.entry?.id == entry.id);
    setState(() {
      if (index != -1) {
        _picks.removeAt(index);
      } else {
        _picks.add((
          placement: StagePlacement(
            kind: 'equipment',
            label: entry.name,
            icon: entry.icon,
          ),
          entry: entry,
        ));
      }
    });
  }

  void _addCustomGear(String value) {
    final label = value.trim();
    if (label.isEmpty) return;
    final alreadyPicked = _picks.any(
      (pick) =>
          pick.placement.kind == 'equipment' &&
          pick.placement.label.toLowerCase() == label.toLowerCase(),
    );
    setState(() {
      if (!alreadyPicked) {
        _picks.add((
          placement: StagePlacement(
            kind: 'equipment',
            label: label,
            icon: StageGear.iconFor(label),
          ),
          entry: null,
        ));
      }
      _search.clear();
      _query = '';
    });
  }

  Future<void> _editBrand(int index) async {
    final pick = _picks[index];
    final entry = pick.entry;
    if (entry == null || !entry.brandable) return;
    final result = await _pickBrand(
      context,
      entry.category,
      pick.placement.brand,
    );
    if (!mounted || result == null) return;
    final placement = pick.placement;
    setState(() {
      _picks[index] = (
        placement: StagePlacement(
          kind: placement.kind,
          uid: placement.uid,
          label: placement.label,
          icon: placement.icon,
          brand: result.isEmpty ? null : result,
        ),
        entry: entry,
      );
    });
  }

  Future<String?> _pickBrand(
    BuildContext context,
    String category,
    String? current,
  ) => showDialog<String>(
    context: context,
    builder: (context) =>
        _BrandDialog(brands: StageGear.brandsFor(category), current: current),
  );

  Widget _sectionLabel(String label) => SectionHeader(
    label,
    style: SectionHeaderStyle.label,
    textStyle: MonoPulseTypography.labelSmall,
    padding: const EdgeInsets.only(
      top: MonoPulseSpacing.sm,
      bottom: MonoPulseSpacing.xs,
    ),
  );

  Widget _gearTile(GearEntry entry) {
    final isSelected = _gearPicked(entry);
    return Padding(
      padding: const EdgeInsets.only(bottom: MonoPulseSpacing.xs),
      child: GestureDetector(
        onTap: () => _toggleGear(entry),
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: MonoPulseSpacing.md,
            vertical: MonoPulseSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: isSelected
                ? MonoPulseColors.stone
                : context.mp.surfaceOverlay,
            borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
            border: Border.all(
              color: isSelected
                  ? context.mp.borderStrong
                  : context.mp.textTertiary.withValues(alpha: 0.2),
            ),
          ),
          child: Row(
            children: [
              Text(entry.icon, style: MonoPulseTypography.bodyLarge),
              const SizedBox(width: MonoPulseSpacing.sm),
              Expanded(
                child: Text(
                  entry.name,
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: isSelected
                        ? MonoPulseColors.charcoal
                        : context.mp.textHighEmphasis,
                    fontWeight: MonoPulseTypography.semibold,
                  ),
                ),
              ),
              Opacity(
                opacity: isSelected ? 1 : 0,
                child: const Icon(
                  Icons.check,
                  size: 18,
                  color: MonoPulseColors.charcoal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final trimmedQuery = _query.trim();
    final gear = StageGear.search(trimmedQuery);
    final suggestions = trimmedQuery.isEmpty
        ? StageGear.suggestedFor(
                widget.members.expand((member) => member.musicRoles),
              )
              .map(StageGear.byId)
              .whereType<GearEntry>()
              .where(
                (entry) =>
                    !widget.placedLabels.contains(entry.name) &&
                    !_gearPicked(entry),
              )
              .toList()
        : const <GearEntry>[];
    final hasExactGear = StageGear.catalog.any(
      (entry) => entry.name.toLowerCase() == trimmedQuery.toLowerCase(),
    );
    final gearRows = <Widget>[];
    String? category;
    for (final entry in gear) {
      if (trimmedQuery.isEmpty && category != entry.category) {
        category = entry.category;
        gearRows.add(_sectionLabel(category));
      }
      gearRows.add(_gearTile(entry));
    }

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: mediaQuery.viewInsets.bottom),
        child: SizedBox(
          height:
              (mediaQuery.size.height - mediaQuery.viewInsets.bottom) * 0.85,
          child: Padding(
            padding: const EdgeInsets.only(
              left: MonoPulseSpacing.lg,
              right: MonoPulseSpacing.lg,
              bottom: MonoPulseSpacing.lg,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Add to zone',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: MonoPulseSpacing.sm),
                TextField(
                  controller: _search,
                  decoration: InputDecoration(
                    hintText: 'Search gear or type your own…',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _search.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.clear, size: 20),
                            onPressed: () {
                              _search.clear();
                              setState(() => _query = '');
                            },
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                          )
                        : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(
                        MonoPulseRadius.small,
                      ),
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: MonoPulseSpacing.md,
                      vertical: MonoPulseSpacing.sm,
                    ),
                  ),
                  onChanged: (value) => setState(() => _query = value),
                  // Enter adds the typed text as custom gear, so a quick
                  // "sandbags<enter>" never needs the tap-the-row detour.
                  onSubmitted: _addCustomGear,
                  textInputAction: TextInputAction.search,
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(top: MonoPulseSpacing.sm),
                    children: [
                      if (_picks.isNotEmpty) ...[
                        _sectionLabel('Selected'),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (var i = 0; i < _picks.length; i++)
                              InputChip(
                                label: Text(
                                  '${_picks[i].placement.icon ?? StageGear.iconFor(_picks[i].placement.label, kind: _picks[i].placement.kind)} '
                                  '${_picks[i].placement.displayLabel}',
                                ),
                                deleteIcon: const Icon(Icons.close, size: 16),
                                onDeleted: () =>
                                    setState(() => _picks.removeAt(i)),
                                selected: true,
                                labelStyle: const TextStyle(
                                  color: MonoPulseColors.charcoal,
                                ),
                                deleteIconColor: MonoPulseColors.charcoal,
                                side: BorderSide(
                                  color: context.mp.borderStrong,
                                ),
                                onSelected: _picks[i].entry?.brandable ?? false
                                    ? (_) => _editBrand(i)
                                    : null,
                                backgroundColor: MonoPulseColors.accentOrange10,
                                padding: EdgeInsets.zero,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                          ],
                        ),
                        const SizedBox(height: MonoPulseSpacing.sm),
                      ],
                      if (suggestions.isNotEmpty) ...[
                        _sectionLabel('Likely needed'),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final entry in suggestions)
                              ActionChip(
                                label: Text('${entry.icon} ${entry.name}'),
                                onPressed: () => _toggleGear(entry),
                              ),
                          ],
                        ),
                        const SizedBox(height: MonoPulseSpacing.sm),
                      ],
                      if (widget.members.isNotEmpty) ...[
                        _sectionLabel('Band members'),
                        for (final member in widget.members)
                          Builder(
                            builder: (context) {
                              final isSelected = _memberPicked(member);
                              final icon = member.musicRoles.isEmpty
                                  ? '🧑'
                                  : MusicRoleIcon.getIcon(
                                          member.musicRoles.first,
                                        ) ??
                                        '🧑';
                              return ListTile(
                                dense: true,
                                selected: isSelected,
                                selectedColor: MonoPulseColors.charcoal,
                                selectedTileColor: MonoPulseColors.stone,
                                leading: Text(
                                  icon,
                                  style: MonoPulseTypography.bodyLarge,
                                ),
                                title: Text(
                                  memberLabel(
                                    displayName: member.displayName,
                                    email: member.email,
                                  ),
                                ),
                                subtitle: member.musicRoles.isEmpty
                                    ? null
                                    : Text(
                                        member.musicRoles
                                            .map(MusicRoleIcon.getDisplayName)
                                            .join(', '),
                                      ),
                                trailing: isSelected
                                    ? const Icon(
                                        Icons.check,
                                        size: 18,
                                        color: MonoPulseColors.charcoal,
                                      )
                                    : null,
                                onTap: () => _toggleMember(member),
                              );
                            },
                          ),
                      ],
                      _sectionLabel('Gear'),
                      ...gearRows,
                      if (trimmedQuery.isNotEmpty && !hasExactGear)
                        ListTile(
                          dense: true,
                          leading: Text(
                            StageGear.iconFor(trimmedQuery),
                            style: MonoPulseTypography.bodyLarge,
                          ),
                          title: Text('Add "$trimmedQuery"'),
                          onTap: () => _addCustomGear(trimmedQuery),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: MonoPulseSpacing.sm),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(width: MonoPulseSpacing.sm),
                    CustomButton(
                      onPressed: _picks.isEmpty
                          ? null
                          : () => Navigator.pop(context, [
                              for (final pick in _picks) pick.placement,
                            ]),
                      label: 'Done',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The dialog owns its text controller: it still draws the field while it
/// animates out, after showDialog has already returned.
class _BrandDialog extends StatefulWidget {
  const _BrandDialog({required this.brands, required this.current});

  final List<String> brands;
  final String? current;

  @override
  State<_BrandDialog> createState() => _BrandDialogState();
}

class _BrandDialogState extends State<_BrandDialog> {
  late String _selected = widget.current ?? '';
  late final _custom = TextEditingController(
    text: widget.brands.contains(widget.current) ? '' : widget.current ?? '',
  );

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Brand (optional)'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final brand in widget.brands)
                ChoiceChip(
                  label: Text(brand),
                  selected: _selected == brand,
                  onSelected: (isSelected) => setState(() {
                    _selected = isSelected ? brand : '';
                    _custom.clear();
                  }),
                ),
            ],
          ),
          const SizedBox(height: MonoPulseSpacing.md),
          CustomTextField(
            label: 'Custom brand',
            controller: _custom,
            onChanged: (value) => setState(() => _selected = value.trim()),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, ''),
        child: const Text('Clear'),
      ),
      CustomButton(
        onPressed: () => Navigator.pop(context, _selected.trim()),
        label: 'Done',
      ),
    ],
  );
}

/// Roles offered as one-tap chips — the ones that actually turn up at a gig
/// and need different things from the event.
const _suggestedRoles = [
  EventRole.venue,
  EventRole.client,
  EventRole.performingGuest,
  'sound_engineer',
  'videographer',
  'photographer',
  'manager',
];

/// "They will see…" for the person's effective event access.
class _AccessPreview extends StatelessWidget {
  const _AccessPreview({required this.access, required this.canSuggest});

  final Map<String, String> access;
  final bool canSuggest;

  @override
  Widget build(BuildContext context) {
    final granted = [
      for (final area in EventArea.all)
        if (canViewArea(access, area)) area,
    ];
    final hidden = [
      for (final area in EventArea.all)
        if (!canViewArea(access, area)) area,
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(MonoPulseSpacing.md),
      decoration: BoxDecoration(
        border: Border.all(color: context.mp.borderDefault),
        borderRadius: BorderRadius.circular(MonoPulseRadius.small),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('They will see', style: MonoPulseTypography.labelSmall),
          const SizedBox(height: MonoPulseSpacing.xs),
          for (final area in granted)
            Text(
              canEditArea(access, area)
                  ? '+ ${EventArea.label(area)}  — can edit'
                  : '+ ${EventArea.label(area)}',
              style: MonoPulseTypography.bodySmall,
            ),
          if (granted.isEmpty)
            const Text('Nothing yet.', style: MonoPulseTypography.bodySmall),
          for (final area in hidden)
            Text(
              '\u2212 ${EventArea.label(area)}',
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textTertiary,
              ),
            ),
          if (canSuggest) ...[
            const SizedBox(height: MonoPulseSpacing.xs),
            Text(
              'Can suggest changes (the band decides).',
              style: MonoPulseTypography.bodySmall.copyWith(
                color: MonoPulseColors.accentOrange,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AddPersonSheet extends StatefulWidget {
  const _AddPersonSheet({this.person});

  final EventPerson? person;

  @override
  State<_AddPersonSheet> createState() => _AddPersonSheetState();
}

class _AddPersonSheetState extends State<_AddPersonSheet> {
  late final _name = TextEditingController(text: widget.person?.name);
  late final _role = TextEditingController(
    text: EventRole.label(widget.person?.role ?? ''),
  );
  late final _notes = TextEditingController(text: widget.person?.notes);
  late Map<String, String> _access;
  late bool _canSuggest;
  late String _presetRole;

  @override
  void initState() {
    super.initState();
    _presetRole = _role.text.trim();
    final preset = presetForRole(_presetRole);
    _access = Map.of(widget.person?.access ?? preset.access);
    _canSuggest = widget.person?.canSuggest ?? preset.canSuggest;
  }

  void _resetForRole(String role) {
    if (role.trim() == _presetRole) return;
    final preset = presetForRole(role.trim());
    _presetRole = role.trim();
    _access = Map.of(preset.access);
    _canSuggest = preset.canSuggest;
  }

  /// The field shows a label; the id behind it is what gets saved.
  String _storedRole() {
    final text = _role.text.trim();
    return [
          if (widget.person case final person?) person.role,
          ..._suggestedRoles,
        ].where((role) => EventRole.label(role) == text).firstOrNull ??
        text;
  }

  @override
  void dispose() {
    _name.dispose();
    _role.dispose();
    _notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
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
              widget.person == null ? 'Add crew / guest' : 'Edit crew / guest',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(label: 'Name', controller: _name, autofocus: true),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(
              label: 'Role (Photographer, Manager, +1…)',
              controller: _role,
              onChanged: (role) => setState(() => _resetForRole(role)),
            ),
            const SizedBox(height: MonoPulseSpacing.sm),
            Wrap(
              spacing: MonoPulseSpacing.sm,
              runSpacing: MonoPulseSpacing.xs,
              children: [
                for (final role in _suggestedRoles)
                  ActionChip(
                    label: Text(MusicRoleIcon.getDisplayWithIcon(role)),
                    onPressed: () => setState(() {
                      _role.text = EventRole.label(role);
                      _resetForRole(_role.text);
                    }),
                  ),
              ],
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            // What this person will actually receive, shown BEFORE the link is
            // made. Sharing a whole event with someone who only needs the
            // running order is both a leak and a support call ("I don't
            // understand this"), so the grant is never invisible.
            const Text(
              'Access for this event',
              style: MonoPulseTypography.labelMedium,
            ),
            for (final area in EventArea.all)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    EventArea.label(area),
                    style: MonoPulseTypography.bodySmall,
                  ),
                  SegmentedButton<String>(
                    key: ValueKey('access-$area'),
                    segments: const [
                      ButtonSegment(value: 'hidden', label: Text('Hidden')),
                      ButtonSegment(value: 'view', label: Text('View')),
                      ButtonSegment(value: 'edit', label: Text('Edit')),
                    ],
                    selected: {_access[area] ?? 'hidden'},
                    onSelectionChanged: (selection) => setState(() {
                      final level = selection.single;
                      if (level == 'hidden') {
                        _access.remove(area);
                      } else {
                        _access[area] = level;
                      }
                    }),
                  ),
                ],
              ),
            const Text(
              'Role changes reset custom access to the role defaults.',
              style: MonoPulseTypography.bodySmall,
            ),
            _AccessPreview(access: _access, canSuggest: _canSuggest),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(label: 'Notes (optional)', controller: _notes),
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
                    final name = _name.text.trim();
                    if (name.isEmpty) return;
                    Navigator.pop(
                      context,
                      // The role sets the default grant; it can be widened per
                      // person afterwards without redefining the role itself.
                      EventPerson(
                        id: widget.person?.id ?? const Uuid().v4(),
                        uid: widget.person?.uid,
                        access: _access,
                        canSuggest: _canSuggest,
                        name: name,
                        role: _storedRole(),
                        notes: _notes.text.trim().isEmpty
                            ? null
                            : _notes.text.trim(),
                      ),
                    );
                  },
                  label: widget.person == null ? 'Add' : 'Save',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareInventoryDialog extends StatefulWidget {
  const _ShareInventoryDialog({
    required this.service,
    required this.setlistId,
    this.bandId,
    this.ownerUid,
  });

  final EventShareService service;
  final String setlistId;
  final String? bandId;
  final String? ownerUid;

  @override
  State<_ShareInventoryDialog> createState() => _ShareInventoryDialogState();
}

class _ShareInventoryDialogState extends State<_ShareInventoryDialog> {
  final _shares = <EventShareSummary>[];
  final _revoked = <String>{};
  final _revoking = <String>{};
  String? _cursor;
  String? _error;
  bool _loading = true;
  bool _hasMore = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool next = false}) async {
    setState(() {
      _loading = true;
      _error = null;
      _loadFailed = false;
    });
    try {
      final page = await widget.service.listShares(
        bandId: widget.bandId,
        ownerUid: widget.ownerUid,
        setlistId: widget.setlistId,
        cursor: next ? _cursor : null,
      );
      if (!mounted) return;
      setState(() {
        if (!next) _shares.clear();
        _shares.addAll(page.shares);
        _cursor = page.nextCursor;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (e, stack) {
      if (!mounted) return;
      setState(() {
        _error = userMessage(
          e,
          what: 'Could not load the share links.',
          stackTrace: stack,
        );
        _loadFailed = true;
        _loading = false;
      });
    }
  }

  Future<void> _revoke(EventShareSummary share) async {
    if (_revoking.contains(share.tokenId)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => ConfirmationDialog(
        title: 'Revoke share link?',
        message: 'Revoke access for ${share.name}?',
        confirmLabel: 'Revoke',
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _revoking.add(share.tokenId);
      _error = null;
    });
    try {
      await widget.service.revokeShare(share.tokenId);
      if (!mounted) return;
      setState(() => _revoked.add(share.tokenId));
    } catch (e, stack) {
      if (mounted) {
        setState(
          () => _error = userMessage(
            e,
            what: 'Could not revoke the link.',
            stackTrace: stack,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _revoking.remove(share.tokenId));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Share links inventory'),
    content: SizedBox(
      width: 480,
      height: MediaQuery.sizeOf(context).height * .55,
      child: Column(
        children: [
          if (_error != null)
            Row(
              children: [
                Expanded(child: Text(_error!)),
                if (_loadFailed)
                  TextButton(
                    onPressed: () =>
                        _load(next: _shares.isNotEmpty && _hasMore),
                    child: const Text('Retry'),
                  ),
              ],
            ),
          Expanded(
            child: _loading && _shares.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : _shares.isEmpty && _error == null
                ? const Center(child: Text('No share links yet.'))
                : ListView(
                    children: [
                      for (final share in _shares)
                        ListTile(
                          title: Text(
                            share.name.isEmpty
                                ? 'Unnamed participant'
                                : share.name,
                          ),
                          subtitle: Text(
                            '${share.role.isEmpty ? 'No role' : EventRole.label(share.role)} · ${share.access.entries.map((e) => '${e.key}: ${e.value}').join(', ')} · ${_revoked.contains(share.tokenId) ? 'revoked' : share.state} · ${share.createdAt?.toLocal().toString().split(' ').first ?? 'Date unavailable'}${_linkHistory(share)}',
                          ),
                          trailing:
                              share.state == 'active' &&
                                  !_revoked.contains(share.tokenId)
                              ? IconButton(
                                  tooltip: 'Revoke ${share.name}',
                                  icon: const Icon(Icons.link_off),
                                  onPressed: _revoking.contains(share.tokenId)
                                      ? null
                                      : () => _revoke(share),
                                )
                              : null,
                        ),
                      if (_hasMore)
                        Align(
                          child: TextButton(
                            onPressed: _loading
                                ? null
                                : () => _load(next: true),
                            child: const Text('Load more'),
                          ),
                        ),
                    ],
                  ),
          ),
          if (_loading && _shares.isNotEmpty) const LinearProgressIndicator(),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}

class _AddRiderSheet extends StatefulWidget {
  const _AddRiderSheet();

  @override
  State<_AddRiderSheet> createState() => _AddRiderSheetState();
}

class _AddRiderSheetState extends State<_AddRiderSheet> {
  final _label = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  void _add() {
    final label = _label.text.trim();
    if (label.isNotEmpty) Navigator.pop(context, label);
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.only(
      left: MonoPulseSpacing.lg,
      right: MonoPulseSpacing.lg,
      bottom: MediaQuery.of(context).viewInsets.bottom + MonoPulseSpacing.lg,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        CustomTextField(
          label: 'Rider item (e.g. XLR cables ×4)',
          controller: _label,
          autofocus: true,
          onSubmitted: (_) => _add(),
        ),
        const SizedBox(height: MonoPulseSpacing.lg),
        CustomButton(onPressed: _add, label: 'Add'),
      ],
    ),
  );
}

/// Who made a link and when it was last opened, as far as the server says.
String _linkHistory(EventShareSummary share) {
  final name = share.createdByName;
  final by = share.createdByLeft
      ? '${name.isEmpty ? 'someone' : name} (left the band)'
      : name;
  final opened = share.lastOpenedAt;
  return [
    if (by.isNotEmpty) '\nMade by $by',
    if (opened != null)
      '\nLast opened ${DateFormat('d MMM yyyy').format(opened.toLocal())}'
    else if (share.openCount == 0)
      '\nNot opened yet',
  ].join();
}

/// A new link, to copy or to share. Closes with true once copied.
class _NewLinkSheet extends StatelessWidget {
  const _NewLinkSheet({
    required this.name,
    required this.link,
    required this.summary,
  });

  final String name;
  final String link;
  final String summary;

  Future<void> _copy(BuildContext context) async {
    try {
      await Clipboard.setData(ClipboardData(text: link));
      if (context.mounted) Navigator.pop(context, true);
    } catch (e, stack) {
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        userMessage(e, what: 'Could not copy the link.', stackTrace: stack),
      );
    }
  }

  Future<void> _share(BuildContext context) async {
    try {
      await SharePlus.instance.share(
        ShareParams(text: link, sharePositionOrigin: shareOrigin(context)),
      );
    } catch (e, stack) {
      if (!context.mounted) return;
      showAppSnackBar(
        context,
        userMessage(e, what: 'Could not share.', stackTrace: stack),
      );
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.only(
      left: MonoPulseSpacing.lg,
      right: MonoPulseSpacing.lg,
      bottom: MonoPulseSpacing.lg,
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Link for $name', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: MonoPulseSpacing.sm),
        Text(
          'With this link $summary The link is shown only now. If you lose '
          'it, make a new one.',
          style: MonoPulseTypography.bodySmall,
        ),
        const SizedBox(height: MonoPulseSpacing.md),
        SelectableText(link, style: MonoPulseTypography.bodyMedium),
        const SizedBox(height: MonoPulseSpacing.lg),
        Row(
          children: [
            Expanded(
              child: CustomButton(
                onPressed: () => _copy(context),
                icon: Icons.link,
                label: 'Copy',
              ),
            ),
            const SizedBox(width: MonoPulseSpacing.md),
            Expanded(
              child: CustomButton(
                onPressed: () => _share(context),
                icon: Icons.share,
                label: 'Share',
                variant: ButtonVariant.outline,
              ),
            ),
          ],
        ),
      ],
    ),
  );
}

/// One area as text, to copy when it could not be saved.
String _areaText(String area, EventKit kit) => switch (area) {
  'stage' => [
    for (final MapEntry(:key, :value) in kit.stage.entries)
      if (value.isNotEmpty)
        '${stageZoneLabel(key)}: ${value.map((p) => p.displayLabel).join(', ')}',
  ],
  'people' => [
    for (final p in kit.people)
      [
        p.name,
        EventRole.label(p.role),
        ?p.notes,
      ].where((part) => part.isNotEmpty).join(' · '),
  ],
  _ => [
    for (final r in kit.rider)
      '${r.done ? '[x]' : '[ ]'} ${r.label}${r.qty != null ? ' ×${r.qty}' : ''}',
  ],
}.join('\n');

class _SuggestionCandidatesEditor extends ConsumerStatefulWidget {
  const _SuggestionCandidatesEditor({
    required this.bandId,
    required this.ownerUid,
    required this.setlistId,
  });

  final String? bandId;
  final String? ownerUid;
  final String setlistId;

  @override
  ConsumerState<_SuggestionCandidatesEditor> createState() =>
      _SuggestionCandidatesEditorState();
}

class _SuggestionCandidatesEditorState
    extends ConsumerState<_SuggestionCandidatesEditor> {
  Set<String>? _published;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final view = await ref
          .read(eventShareServiceProvider)
          .getEventView(
            bandId: widget.bandId,
            ownerUid: widget.ownerUid,
            setlistId: widget.setlistId,
          );
      if (!mounted) return;
      // An old copy cannot say what is published now.
      if (view.copiedAt != null) throw StateError('no answer');
      setState(
        () => _published = {
          for (final song in view.suggestionCandidates) song['id'] as String,
        },
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(String songId, bool published) async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await ref
          .read(eventShareServiceProvider)
          .setSuggestionCandidate(
            bandId: widget.bandId,
            ownerUid: widget.ownerUid,
            setlistId: widget.setlistId,
            songId: songId,
            published: published,
          );
      if (!mounted) return;
      setState(() {
        if (published) {
          _published!.add(songId);
        } else {
          _published!.remove(songId);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final published = _published;
    final songs = widget.bandId == null
        ? ref.watch(songsProvider)
        : ref.watch(bandSongsProvider(widget.bandId!));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Open to suggest', style: MonoPulseTypography.titleMedium),
        if (published != null)
          Text('${published.length} of 50 open to suggest'),
        if (_failed)
          TextButton(
            onPressed: _busy ? null : _load,
            child: const Text("Couldn't update — try again"),
          ),
        if (_busy && published == null) const LinearProgressIndicator(),
        if (published != null)
          songs.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, _) => const Text("Couldn't update — try again"),
            data: (songs) => Column(
              children: [
                for (final song in songs)
                  SwitchListTile(
                    title: Text(song.title),
                    subtitle: Text(song.artist),
                    value: published.contains(song.id),
                    onChanged:
                        _busy ||
                            (!published.contains(song.id) &&
                                published.length >= 50)
                        ? null
                        : (value) => _toggle(song.id, value),
                  ),
              ],
            ),
          ),
        const SizedBox(height: MonoPulseSpacing.lg),
      ],
    );
  }
}
