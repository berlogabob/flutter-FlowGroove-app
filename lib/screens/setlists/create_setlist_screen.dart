import 'dart:math' show min;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../models/band.dart';
import '../../models/event_kit.dart';
import '../../models/lineup.dart';
import '../../models/setlist.dart';
import '../../models/setlist_break_type.dart';
import '../../models/song.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../repositories/doc_patch.dart' show jsonEquals;
import '../../services/analytics_service.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../services/save_state.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/field_label.dart';
import '../../widgets/menu_items_scope.dart';
import '../../widgets/primary_action_bar.dart';
import '../../widgets/setlist_break_row.dart';
import '../../widgets/setlist_song_row.dart';
import '../songs/components/paste_list/paste_list_flow.dart';
import 'both_changed_message.dart';
import 'performer_sheet.dart';
import '../../widgets/confirmation_dialog.dart';

enum SetlistStorageScope { personal, band }

class CreateSetlistScreen extends ConsumerStatefulWidget {
  const CreateSetlistScreen({
    super.key,
    this.setlist,
    this.bandId,
    this.storageScope = SetlistStorageScope.personal,
  });

  final Setlist? setlist;
  final String? bandId;
  final SetlistStorageScope storageScope;

  @override
  ConsumerState<CreateSetlistScreen> createState() =>
      _CreateSetlistScreenState();
}

class _CreateSetlistScreenState extends ConsumerState<CreateSetlistScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  late final String _setlistId;
  DateTime? _eventDate;
  final _eventLocationController = TextEditingController();
  List<SetlistItem> _selectedItems = [];
  // songId -> Song, from the last songs fetch. An item whose songId has no
  // entry here is an "unavailable song" — kept in _selectedItems and
  // rendered as a placeholder row instead of being dropped (see
  // _loadSongsForEditing / _reconcileItems).
  Map<String, Song> _songsById = {};
  // The Event Kit rides along with the setlist: it holds the lineup roster
  // that `SetlistItem.performerIds` point at, so the editor must carry it
  // through a save instead of dropping it.
  EventKit? _eventKit;
  bool _hasUnsavedChanges = false;
  bool _isSaving = false;
  bool _showEventDetails = false;

  /// False while an existing setlist's songs are still resolving; saving in
  /// that window would persist songIds: [] and wipe the setlist (#80).
  bool _songsLoaded = true;

  bool get _isEditing => _opened != null;

  /// Band scope is *derived*, not just taken from the caller: a setlist that
  /// carries a bandId is a band setlist, and saving one into the personal
  /// collection is never right — it writes a document nothing reads, since the
  /// personal list filters out anything with a bandId. A caller that forgets to
  /// pass `scope` should not be able to lose the user's edit.
  bool get _isBandScope =>
      widget.storageScope == SetlistStorageScope.band ||
      _effectiveBandId != null;

  String? get _effectiveBandId {
    final rawBandId = _isEditing ? _opened!.bandId : widget.bandId;
    final bandId = rawBandId?.trim();
    return bandId == null || bandId.isEmpty ? null : bandId;
  }

  AsyncValue<List<Song>> _watchAvailableSongs() {
    final bandId = _effectiveBandId;
    return bandId == null
        ? ref.watch(songsProvider)
        : ref.watch(bandSongsProvider(bandId));
  }

  /// Waits for the first emission instead of a one-shot `.value` read:
  /// bandSongsProvider is autoDispose, so a cold read is always `loading`
  /// and used to resolve 0 songs here (#80).
  Future<List<Song>> _fetchAvailableSongs() {
    final bandId = _effectiveBandId;
    return bandId == null
        ? ref.read(songsProvider.future)
        : ref.read(bandSongsProvider(bandId).future);
  }

  void _markAsChanged() {
    _edits++;
    if (!_hasUnsavedChanges) {
      setState(() => _hasUnsavedChanges = true);
    }
  }

  @override
  void initState() {
    super.initState();
    _setlistId = widget.setlist?.id ?? const Uuid().v4();
    if (_isEditing) {
      final setlist = widget.setlist!;
      _nameController.text = setlist.name;
      _descriptionController.text = setlist.description ?? '';
      _eventDate = setlist.eventDateTime;
      _eventLocationController.text = setlist.eventLocation ?? '';
      _eventKit = setlist.eventKit;
      // Populate the rows now, not when the songs finish resolving: the items
      // come from the setlist and have nothing to wait for. Assigning them
      // after the await would overwrite anything the user added in the
      // meantime — "Add break" is reachable immediately, so that edit used to
      // disappear the moment the song list arrived.
      _selectedItems = List<SetlistItem>.from(setlist.effectiveItems);
      _songsLoaded = setlist.effectiveItems.isEmpty;
      _loadSongsForEditing();
    }
  }

  Future<void> _loadSongsForEditing() async {
    final List<Song> songs;
    try {
      songs = await _fetchAvailableSongs();
    } catch (_) {
      // A failed load never counts as "loaded empty". The page shows Retry,
      // which comes here again.
      return;
    }
    if (!mounted) return;
    setState(() {
      // An empty library is an answer too.
      _songsLoaded = true;
      // Only the lookup used to render a row — `_selectedItems` was already
      // populated in initState and may since have been edited, so it must not
      // be reassigned here.
      //
      // Every entry is kept, resolvable or not: an unresolvable songId is
      // still an entry, and renders as an "unavailable song" placeholder row
      // (see build()'s itemBuilder) instead of being silently dropped, which
      // used to permanently delete it on save.
      // ponytail: orphan cleanup is manual-by-design here (the user removes
      // a stale row via the same swipe-to-delete flow as any other row);
      // server-side/automatic cleanup is out of scope.
      _songsById = {..._songsById, for (final song in songs) song.id: song};
    });
  }

  /// Reconciles the picker's chosen [songs] against `_selectedItems` while
  /// preserving order and non-song items IN PLACE. Break/divider items and
  /// unresolvable ("unavailable") song placeholders are kept where they are —
  /// the picker can't display them, so it never moves or removes them. Existing
  /// selected songs keep their id/tuningPresetId/position; deselected songs are
  /// dropped; newly picked songs are appended.
  List<SetlistItem> _reconcileItems(List<Song> songs) {
    final selectedIds = songs.map((s) => s.id).toSet();
    final keptSongIds = <String>{};
    final kept = <SetlistItem>[];
    for (final item in _selectedItems) {
      if (item.isBreak) {
        kept.add(item); // divider — always kept in place
      } else if (!_songsById.containsKey(item.songId)) {
        kept.add(item); // orphan/unavailable — kept in place
      } else if (selectedIds.contains(item.songId)) {
        kept.add(item);
        keptSongIds.add(item.songId);
      }
      // else: song was deselected in the picker — drop it.
    }
    for (final song in songs) {
      if (!keptSongIds.contains(song.id)) {
        kept.add(SetlistItem(id: const Uuid().v4(), songId: song.id));
      }
    }
    return kept;
  }

  Future<void> _addBreak() async {
    final result = await _pickBreak();
    if (result == null) return;
    setState(() {
      _selectedItems.add(
        SetlistItem.breakItem(
          id: const Uuid().v4(),
          breakType: result.type,
          label: result.label,
        ),
      );
      _markAsChanged();
    });
  }

  Future<void> _editBreak(int index) async {
    final item = _selectedItems[index];
    final result = await _pickBreak(
      initialType: item.breakType,
      initialLabel: item.breakLabel,
    );
    if (result == null) return;
    setState(() {
      _selectedItems[index] = item.copyWith(
        breakType: result.type,
        breakLabel: result.label,
        // The picker returns null for an emptied label; say so explicitly or
        // copyWith reads it as "unchanged" and puts the old label back.
        clearBreakLabel: result.label == null,
      );
      _markAsChanged();
    });
  }

  /// Break-type picker: a chip per [SetlistBreakType] plus an optional custom
  /// label (e.g. a guest name). Returns null if dismissed.
  Future<({String type, String? label})?> _pickBreak({
    String? initialType,
    String? initialLabel,
  }) {
    var selectedType = initialType ?? SetlistBreakType.breakPause.id;
    final labelController = _breakLabelController..text = initialLabel ?? '';
    return showAppSheet<({String type, String? label})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: EdgeInsets.only(
            left: MonoPulseSpacing.lg,
            right: MonoPulseSpacing.lg,
            bottom:
                MediaQuery.of(context).viewInsets.bottom + MonoPulseSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Break', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: MonoPulseSpacing.lg),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in SetlistBreakType.all)
                    ChoiceChip(
                      avatar: Icon(t.icon, size: 16),
                      label: Text(t.defaultLabel),
                      selected: selectedType == t.id,
                      onSelected: (_) => setSheet(() => selectedType = t.id),
                    ),
                ],
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              CustomTextField(
                label: 'Custom label (optional)',
                controller: labelController,
                hint: 'e.g. EUSTACE',
              ),
              const SizedBox(height: MonoPulseSpacing.lg),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () {
                    final label = labelController.text.trim();
                    Navigator.pop(context, (
                      type: selectedType,
                      label: label.isEmpty ? null : label,
                    ));
                  },
                  child: const Text('Save'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _eventLocationController.dispose();
    _breakLabelController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _eventDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.dark(
              primary: MonoPulseColors.accentOrange,
              onPrimary: MonoPulseColors.white,
              onSurface: context.mp.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        _eventDate = picked.withTimeOf(_eventDate);
        _markAsChanged();
      });
    }
  }

  void _clearDate() {
    setState(() {
      _eventDate = null;
      _markAsChanged();
    });
  }

  Future<void> _showSongPicker() async {
    final songs = await _fetchAvailableSongs();
    if (!mounted) return;

    setState(() {
      // Freshen resolution with the latest fetch without forgetting songs
      // seen earlier this session.
      _songsById = {..._songsById, for (final song in songs) song.id: song};
    });

    final currentlySelected = [
      for (final item in _selectedItems) ?_songsById[item.songId],
    ];

    await showAppSheet<void>(
      context: context,
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.5,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) => _SongPickerSheet(
          songs: songs,
          selectedSongs: currentlySelected,
          scrollController: scrollController,
          onConfirm: (selected) {
            setState(() {
              _selectedItems = _reconcileItems(selected);
              _markAsChanged();
            });
            Navigator.pop(context);
          },
          onPaste: () {
            Navigator.pop(context);
            _pasteSongs(songs);
          },
        ),
      ),
    );
  }

  /// Appends the reviewed pasted songs in order; Undo takes them out of the
  /// setlist again (newly created library songs stay in the library).
  Future<void> _pasteSongs(List<Song> library) async {
    final added = await pasteSongs(
      context: context,
      ref: ref,
      library: library,
      bandId: _effectiveBandId,
    );
    if (added == null || !mounted) return;
    final items = [
      for (final song in added)
        SetlistItem(id: const Uuid().v4(), songId: song.id),
    ];
    setState(() {
      _songsById = {..._songsById, for (final song in added) song.id: song};
      _selectedItems = [..._selectedItems, ...items];
      _markAsChanged();
    });
    final ids = {for (final item in items) item.id};
    showAppSnackBar(
      context,
      songsAddedMessage(added.length),
      actionLabel: 'Undo',
      onAction: () {
        if (!mounted) return;
        setState(() {
          _selectedItems = [
            for (final item in _selectedItems)
              if (!ids.contains(item.id)) item,
          ];
          _markAsChanged();
        });
      },
    );
  }

  /// Band members of the setlist's band, so they can be assigned alongside
  /// guest placeholders. Empty for a personal setlist.
  List<BandMember> get _bandMembers {
    final bandId = _effectiveBandId;
    if (bandId == null) return const [];
    final bands = ref.read(bandsProvider).value ?? const [];
    for (final band in bands) {
      if (band.id == bandId) return band.members;
    }
    return const [];
  }

  /// Assigns people to the song at [index]. "Plays every song" ids are added
  /// to every song item, so a pianist who plays the whole set is one tap.
  Future<void> _assignPerformers(int index, int songNumber) async {
    final item = _selectedItems[index];
    final result = await showPerformerSheet(
      context: context,
      selected: item.performerIds,
      kit: _eventKit ?? const EventKit(),
      members: _bandMembers,
      songNumber: songNumber + 1,
      songTitle: _songsById[item.songId]?.title ?? 'Unavailable song',
      everySongIds: _selectedItems
          .where((i) => !i.isBreak)
          .map((i) => i.performerIds.toSet())
          .reduce((a, b) => a.intersection(b)),
    );
    if (result == null || !mounted) return;
    setState(() {
      _eventKit = result.kit;
      _selectedItems[index] = item.copyWith(performerIds: result.performerIds);
      for (var i = 0; i < _selectedItems.length; i++) {
        final other = _selectedItems[i];
        if (other.isBreak) continue;
        final ids = {...other.performerIds, ...result.allSongIds};
        if (i != index) ids.removeAll(result.notAllSongIds);
        _selectedItems[i] = other.copyWith(performerIds: ids.toList());
      }
      _markAsChanged();
    });
  }

  /// The field's text, null when empty; [stored] itself when untouched.
  static String? _typed(TextEditingController field, String? stored) {
    if (field.text == (stored ?? '')) return stored;
    final text = field.text.trim();
    return text.isEmpty ? null : text;
  }

  Future<void> _saveSetlist() async {
    if (_isSaving) return;
    if (!_songsLoaded) {
      showAppSnackBar(
        context,
        'Songs are still loading — try again in a moment',
      );
      return;
    }
    final formState = _formKey.currentState;
    if (formState == null || !formState.validate()) return;

    final userAsync = ref.read(currentUserProvider);
    final user = userAsync.value;
    if (user == null) {
      showAppSnackBar(context, 'Please login first');
      return;
    }

    final bandId = _effectiveBandId;
    if (_isBandScope && bandId == null) {
      showAppSnackBar(context, 'Band is required for shared setlists');
      return;
    }

    // What the user left alone is passed on exactly as stored: a tidied-up copy
    // would count as a change and be saved over a bandmate's.
    final storedItems = _opened?.effectiveItems ?? const [];
    final itemsUntouched = jsonEquals(
      [for (final item in _selectedItems) item.toJson()],
      [for (final item in storedItems) item.toJson()],
    );
    final items = itemsUntouched
        ? storedItems
        : _selectedItems.map((item) {
            final song = _songsById[item.songId];
            return song == null
                ? item
                : item.copyWith(songTitle: song.title, songArtist: song.artist);
          }).toList();
    final setlist = Setlist(
      id: _setlistId,
      bandId: bandId ?? '',
      name: _typed(_nameController, _opened?.name) ?? '',
      description: _typed(_descriptionController, _opened?.description),
      eventDateTime: _eventDate,
      eventLocation: _typed(_eventLocationController, _opened?.eventLocation),
      songIds: items
          .where((item) => !item.isBreak && item.songId.isNotEmpty)
          .map((item) => item.songId)
          .toList(),
      items: items,
      totalDuration: _opened?.totalDuration,
      assignments: _opened?.assignments ?? const {},
      eventKit: _eventKit,
      createdAt: _isEditing ? _opened!.createdAt : DateTime.now(),
      updatedAt: DateTime.now(),
    );

    // The form stays open to changes while the save is on its way.
    final edits = _edits;
    setState(() => _isSaving = true);
    try {
      // Also watches a save that hangs, and keeps the text of a refused one.
      final kind = _isBandScope ? 'Band setlist' : 'Setlist';
      final to = _isBandScope ? bandId : null;
      final saves = ref.read(savesProvider.notifier);
      final result = await saves.save(
        account: user.uid,
        id: _saveId,
        what: '$kind "${setlist.name}"',
        text: _textToKeep(setlist),
        write: _setlistWrite(setlist, bandId: to, uid: user.uid),
      );
      if (result.state == SaveState.notSaved) {
        if (mounted) showAppSnackBar(context, result.message, error: true);
        return;
      }

      await AnalyticsService.logSetlistCreatedFromSetlist(setlist);
      await AnalyticsService.logSetlistSaved(
        isBand: _isBandScope,
        bandId: bandId,
      );

      if (!mounted) return;
      // Invalidate the setlists provider to ensure UI refresh
      if (_isBandScope) {
        ref.invalidate(bandSetlistsProvider(bandId!));
      } else {
        ref.invalidate(setlistsProvider);
      }

      final synced = result.state == SaveState.synced;
      // Said once more when the form stays open.
      final said = '${result.message}${synced ? _mergeNote : ''}';
      showAppSnackBar(context, said);

      // What was changed after the save began is not in it.
      setState(() => _hasUnsavedChanges = _edits != edits);

      // Small delay to allow provider to refresh before navigating back
      await Future<void>.delayed(const Duration(milliseconds: 300));

      // A change made after the save began, also in this last moment, keeps
      // the form open with it.
      if (mounted) _closeOrGoOn(setlist, said, changed: _edits != edits);
    } catch (error) {
      // Not the server's answer, which [Saves] reports: something went wrong
      // around the save. The form stays open with everything in it, and
      // saving again is safe.
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(error, what: 'Could not save the setlist.'),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<bool> _showDiscardChangesDialog() async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => ConfirmationDialog(
            title: 'Discard Changes?',
            message: 'You have unsaved changes. Are you sure you want to discard them?',
            confirmLabel: 'Discard',
          ),
        ) ??
        false;
  }

  // Not disposed with the Break sheet, which still draws it while closing.
  final _breakLabelController = TextEditingController();

  /// What the form's changes are measured against: the setlist it opened with,
  /// or the one it saved last when the user went on editing.
  late Setlist? _opened = widget.setlist;

  /// Counts the changes, to see those made while a save was on its way.
  int _edits = 0;

  /// After a save: closes the form, unless the user [changed] more meanwhile
  /// or has a sheet or dialog open on it.
  void _closeOrGoOn(Setlist saved, String said, {required bool changed}) {
    if (!changed && (ModalRoute.of(context)?.isCurrent ?? true)) {
      Navigator.pop(context);
      return;
    }
    setState(() => _opened = saved);
    if (changed) {
      showAppSnackBar(
        context,
        '$said\nSave again to keep your latest changes.',
      );
    }
  }

  /// Undo of a removed row; the list may be shorter now, or the form closed.
  void _putBack(int index, SetlistItem item) {
    if (!mounted) return;
    setState(() {
      _selectedItems.insert(min(index, _selectedItems.length), item);
      _markAsChanged();
    });
  }

  void _retrySongs() {
    final bandId = _effectiveBandId;
    if (bandId == null) {
      ref.invalidate(songsProvider);
    } else {
      ref.invalidate(bandSongsProvider(bandId));
    }
    _loadSongsForEditing();
  }

  Future<void> _pickTime() async {
    final day = _eventDate!;
    final picked = await showTimePicker(
      context: context,
      initialTime: day.hasStartTime
          ? TimeOfDay.fromDateTime(day)
          : const TimeOfDay(hour: 19, minute: 0),
      helpText: 'Start time',
    );
    if (picked == null) return;
    setState(() {
      _eventDate = day.startingAt(picked.hour, picked.minute);
      _markAsChanged();
    });
  }

  void _clearTime() {
    setState(() {
      _eventDate = DateUtils.dateOnly(_eventDate!);
      _markAsChanged();
    });
  }

  /// One row of the event details: the day or the start time.
  Widget _whenTile({
    required IconData icon,
    required String title,
    required String? value,
    required String hint,
    required String clearTooltip,
    required VoidCallback? onTap,
    required VoidCallback onClear,
  }) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: context.mp.surfaceRaised,
        borderRadius: BorderRadius.circular(MonoPulseRadius.large),
      ),
      child: Icon(icon, color: context.mp.textSecondary),
    ),
    title: Text(
      title,
      style: MonoPulseTypography.bodySmall.copyWith(
        color: context.mp.textSecondary,
      ),
    ),
    subtitle: Text(
      value ?? hint,
      style: MonoPulseTypography.bodyLarge.copyWith(
        color: value != null ? context.mp.textPrimary : context.mp.textTertiary,
      ),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value != null)
          IconButton(
            tooltip: clearTooltip,
            icon: Icon(Icons.clear, color: context.mp.textSecondary),
            onPressed: onClear,
          ),
        Icon(Icons.chevron_right, color: context.mp.textSecondary),
      ],
    ),
    onTap: onTap,
  );

  /// The newest stored copy of the setlist being edited, from the live list
  /// the app already holds; the copy this form opened with when there is none.
  Setlist? _latestStored(String? bandId) {
    final saved = bandId != null
        ? ref.read(bandSetlistsProvider(bandId)).value
        : ref.read(setlistsProvider).value;
    return saved?.where((s) => s.id == _setlistId).firstOrNull ?? _opened;
  }

  /// Writes the form. Of an edit only what differs from the copy this form
  /// opened with, on top of the newest stored one: whatever a bandmate saved in
  /// the meantime stays, and a text both changed is asked about.
  ///
  /// Both writes are started before either is awaited so that, offline, they
  /// enter Firestore's queue together and in order.
  ///
  /// Everything is read from the form here; the returned write can also run
  /// again after the form is closed.
  Future<void> Function() _setlistWrite(
    Setlist setlist, {
    required String? bandId,
    required String uid,
  }) {
    final service = ref.read(firestoreProvider);
    final original = _opened;
    final latest = _latestStored(bandId);
    _mergeNote = _noteFor(original, latest, bandId);
    // Only an edit of a setlist that is still there is saved by field; a new
    // or deleted one has nothing to be put on top of.
    final repository = ref.read(setlistRepositoryProvider);
    final isStored =
        original != null && latest != null && !_deletedMeanwhile(bandId);
    final roster = _rosterToSave(bandId);
    final kit = _eventKit ?? const EventKit();
    return () {
      final Future<void> body;
      if (isStored) {
        body = repository
            .saveSetlistEdit(setlist, original: original, uid: uid)
            .then((result) {
              final both = result.bothChanged;
              if (both.isNotEmpty) _mergeNote = '. ${bothChangedMessage(both)}';
            });
      } else {
        body = bandId != null
            ? service.saveBandSetlist(setlist, bandId)
            : service.saveSetlist(setlist, uid: uid);
      }
      if (roster == null) return body;
      final Future<void> people = isStored
          ? repository.editEventKitArea(
              setlistId: setlist.id,
              area: 'people',
              before: original.eventKit ?? const EventKit(),
              after: kit,
              bandId: bandId,
              uid: uid,
            )
          : service.updateEventKitArea(
              setlistId: setlist.id,
              area: 'people',
              value: [for (final p in roster) p.toJson()],
              bandId: bandId,
              uid: uid,
            );
      return allWrites([body, people]);
    };
  }

  final _saveId = const Uuid().v4();

  /// The setlist as text, for the user to copy if the server refuses it.
  static String _textToKeep(Setlist setlist) => [
    setlist.name,
    ?setlist.description,
    ?setlist.eventDateTime?.gigText(),
    ?setlist.eventLocation,
    for (final item in setlist.effectiveItems)
      if (item.isBreak)
        '- ${item.breakLabel ?? 'Break'}'
      else
        '- ${item.songTitle ?? 'Unavailable song'}',
    for (final person in setlist.eventKit?.people ?? const <EventPerson>[])
      person.name,
  ].join('\n');

  /// Appended to the "updated" message when this save had to be combined
  /// with someone else's: empty when nobody else touched the setlist.
  String _mergeNote = '';

  String _noteFor(Setlist? original, Setlist? latest, String? bandId) {
    if (original == null) return '';
    if (_deletedMeanwhile(bandId)) {
      return ' — it had been deleted meanwhile, so saving restored it';
    }
    if (latest == null || latest.updatedAt == original.updatedAt) return '';
    return _isBandScope
        ? " — a bandmate's changes made meanwhile were kept"
        : ' — changes from your other device were kept';
  }

  /// True when the live list has loaded and no longer holds the setlist
  /// being edited: a bandmate deleted it while this form was open.
  bool _deletedMeanwhile(String? bandId) {
    final saved = bandId != null
        ? ref.read(bandSetlistsProvider(bandId)).value
        : ref.read(setlistsProvider).value;
    return _isEditing &&
        saved != null &&
        (bandId != null || saved.isNotEmpty) &&
        saved.every((s) => s.id != _setlistId);
  }

  /// Keeps the live list this form rebases on subscribed while it is open.
  ///
  /// [bandSetlistsProvider] is autoDispose: opened from a screen that does not
  /// watch it, a save-time read found it cold (`loading`), fell back to the
  /// copy this form opened with, and the save overwrote a bandmate's changes.
  void _keepLatestStoredFresh() {
    if (!_isEditing) return;
    final bandId = _effectiveBandId;
    if (bandId != null) {
      ref.listen(bandSetlistsProvider(bandId), (_, _) {});
    } else {
      ref.listen(setlistsProvider, (_, _) {});
    }
  }

  /// The roster to write when the performer sheet added or changed people,
  /// else null.
  ///
  /// A setlist save leaves `eventKit` out on purpose (see
  /// [Setlist.toJsonForSave]), so guests added from the performer sheet were
  /// never stored: the songs kept their ids and showed nobody. Only the
  /// people this form touched are written, on top of the newest copy of the
  /// roster the app has, so a change made in the event kit editor meanwhile
  /// is kept.
  List<EventPerson>? _rosterToSave(String? bandId) {
    final before = {
      for (final p in _opened?.eventKit?.people ?? const <EventPerson>[])
        p.id: p.toJson().toString(),
    };
    final touched = [
      for (final p in _eventKit?.people ?? const <EventPerson>[])
        if (before[p.id] != p.toJson().toString()) p,
    ];
    if (touched.isEmpty) return null;

    final latest =
        _latestStored(bandId)?.eventKit?.people ?? const <EventPerson>[];
    final touchedById = {for (final p in touched) p.id: p};
    return [
      for (final p in latest) touchedById.remove(p.id) ?? p,
      ...touchedById.values,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final availableSongsAsync = _watchAvailableSongs();
    _keepLatestStoredFresh();
    final saveBar = PrimaryActionBar(
      label: _isSaving
          ? 'Saving...'
          : (_isEditing ? 'Save Changes' : 'Create Setlist'),
      onPressed: !_isSaving ? _saveSetlist : null,
      isLoading: _isSaving,
    );

    return PopScope(
      canPop: !_hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return; // Already popped

        if (_hasUnsavedChanges) {
          final confirm = await _showDiscardChangesDialog();
          if (confirm && context.mounted) {
            if (context.mounted) {
              Navigator.pop(context); // Allow pop
            }
          }
        }
      },
      child: MenuScopePublisher(
        data: MenuScopeData(
          title: _isEditing
              ? (_isBandScope ? 'Edit Band Setlist' : 'Edit Setlist')
              : (_isBandScope ? 'Create Band Setlist' : 'Create Setlist'),
          // Save rides in the shell bar (P1-8): one bar, never hidden.
          primaryAction: saveBar.shellAction(),
        ),
        child: Scaffold(
          body: SafeArea(
            bottom: false,
            child: Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.all(MonoPulseSpacing.lg),
                children: [
                  // Name + the expand/collapse arrow share one row; event details
                  // (date/place/description) reveal below when expanded.
                  const ExcludeSemantics(
                    child: FieldLabel('Setlist Name', required: true),
                  ),
                  const SizedBox(height: MonoPulseSpacing.md),
                  // Top-aligned: the field box and the button are both one
                  // touch target tall, so an error line below never moves it.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Semantics(
                          container: true, // the arrow beside it is not part
                          label: 'Setlist Name, required',
                          child: CustomTextField(
                            controller: _nameController,
                            textInputAction: TextInputAction.next,
                            onChanged: (_) => _markAsChanged(),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Required'
                                : null,
                            prefixIcon: Icons.queue_music,
                          ),
                        ),
                      ),
                      MergeSemantics(
                        child: Semantics(
                          expanded: _showEventDetails,
                          child: IconButton(
                            tooltip: _showEventDetails
                                ? 'Hide event details'
                                : 'Show event details',
                            icon: Icon(
                              _showEventDetails
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              color: context.mp.textSecondary,
                            ),
                            onPressed: () => setState(
                              () => _showEventDetails = !_showEventDetails,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_showEventDetails) ...[
                    const SizedBox(height: MonoPulseSpacing.sm),
                    _whenTile(
                      icon: Icons.calendar_today,
                      title: 'Event Date',
                      value: _eventDate == null
                          ? null
                          : DateFormat.yMMMd(
                              Localizations.localeOf(context).toString(),
                            ).format(_eventDate!),
                      hint: 'Tap to select date',
                      clearTooltip: 'Clear date',
                      onTap: _pickDate,
                      onClear: _clearDate,
                    ),
                    _whenTile(
                      icon: Icons.schedule,
                      title: 'Start Time',
                      value: _eventDate?.startTimeText,
                      hint: _eventDate == null
                          ? 'Select a date first'
                          : 'Tap to select time',
                      clearTooltip: 'Clear time',
                      onTap: _eventDate == null ? null : _pickTime,
                      onClear: _clearTime,
                    ),
                    const SizedBox(height: MonoPulseSpacing.lg),
                    CustomTextField(
                      label: 'Event Location',
                      controller: _eventLocationController,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => _markAsChanged(),
                      onSubmitted: (_) => _saveSetlist(),
                      prefixIcon: Icons.location_on,
                    ),
                    const SizedBox(height: MonoPulseSpacing.lg),
                    CustomTextField(
                      label: 'Description',
                      controller: _descriptionController,
                      maxLines: 2,
                      onChanged: (_) => _markAsChanged(),
                    ),
                  ],
                  const SizedBox(height: MonoPulseSpacing.xxl),
                  // With large text the buttons move to their own line.
                  SizedBox(
                    width: double.infinity,
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Songs (${_selectedItems.where((i) => !i.isBreak).length})',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton.icon(
                              onPressed: _addBreak,
                              icon: const Icon(Icons.horizontal_rule),
                              label: const Text('Break'),
                            ),
                            TextButton.icon(
                              onPressed: availableSongsAsync.isLoading
                                  ? null
                                  : _showSongPicker,
                              icon: const Icon(Icons.add),
                              label: const Text('Add'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: MonoPulseSpacing.sm),
                  if (availableSongsAsync.hasError) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _effectiveBandId == null
                                ? 'Songs could not be loaded.'
                                : 'Band songs could not be loaded.',
                            style: MonoPulseTypography.bodyMedium.copyWith(
                              color: MonoPulseColors.error,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _retrySongs,
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                    const SizedBox(height: MonoPulseSpacing.sm),
                  ],
                  // The rows have no drag handle (it squeezed the song name), so
                  // say how they move and go (UX audit P1-11).
                  if (_selectedItems.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(
                        bottom: MonoPulseSpacing.sm,
                      ),
                      child: Text(
                        'Hold a song to move it. Swipe left to remove it.',
                        style: MonoPulseTypography.bodySmall.copyWith(
                          color: context.mp.textSecondary,
                        ),
                      ),
                    ),
                  if (_selectedItems.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(MonoPulseSpacing.xxxl),
                      decoration: BoxDecoration(
                        border: Border.all(color: context.mp.borderDefault),
                        borderRadius: BorderRadius.circular(
                          MonoPulseRadius.medium,
                        ),
                      ),
                      child: Column(
                        children: [
                          Icon(
                            Icons.music_note,
                            size: 48,
                            color: context.mp.textTertiary,
                          ),
                          const SizedBox(height: MonoPulseSpacing.md),
                          Text(
                            'No songs added',
                            style: TextStyle(color: context.mp.textSecondary),
                          ),
                        ],
                      ),
                    )
                  else
                    ReorderableListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      // No drag-handle column (it squeezed the song name):
                      // reorder by long-press, matching the list screens.
                      buildDefaultDragHandles: false,
                      itemCount: _selectedItems.length,
                      onReorderItem: (oldIndex, newIndex) {
                        setState(() {
                          final item = _selectedItems.removeAt(oldIndex);
                          _selectedItems.insert(newIndex, item);
                          _markAsChanged();
                        });
                      },
                      itemBuilder: (context, index) {
                        final item = _selectedItems[index];
                        if (item.isBreak) {
                          return ReorderableDelayedDragStartListener(
                            key: ValueKey(item.id),
                            index: index,
                            child: Dismissible(
                              key: ValueKey('dismiss_${item.id}'),
                              direction: DismissDirection.endToStart,
                              onDismissed: (_) {
                                final removed = _selectedItems[index];
                                setState(() {
                                  _selectedItems.removeAt(index);
                                  _markAsChanged();
                                });
                                showAppSnackBar(
                                  context,
                                  'Removed break',
                                  actionLabel: 'Undo',
                                  analyticsAction: 'setlist_break_removed',
                                  onAction: () => _putBack(index, removed),
                                );
                              },
                              child: InkWell(
                                onTap: () => _editBreak(index),
                                child: SetlistBreakRow(
                                  breakType: item.breakType,
                                  label: item.breakLabel,
                                ),
                              ),
                            ),
                          );
                        }
                        final song = _songsById[item.songId];
                        // Songs number per section (reset after each break).
                        var songNumber = 0;
                        for (var i = 0; i < index; i++) {
                          if (_selectedItems[i].isBreak) {
                            songNumber = 0;
                          } else {
                            songNumber++;
                          }
                        }
                        return ReorderableDelayedDragStartListener(
                          key: ValueKey(item.id),
                          index: index,
                          child: Dismissible(
                            key: ValueKey('dismiss_${item.id}'),
                            direction: DismissDirection.endToStart,
                            background: Container(
                              alignment: Alignment.centerRight,
                              margin: const EdgeInsets.only(
                                bottom: MonoPulseSpacing.md,
                              ),
                              padding: const EdgeInsets.only(
                                right: MonoPulseSpacing.xl,
                              ),
                              decoration: BoxDecoration(
                                color: MonoPulseColors.error,
                                borderRadius: BorderRadius.circular(
                                  MonoPulseRadius.medium,
                                ),
                              ),
                              child: Icon(
                                Icons.delete,
                                color: context.mp.textPrimary,
                              ),
                            ),
                            onDismissed: (_) {
                              final removedItem = _selectedItems[index];
                              final removedSong =
                                  _songsById[removedItem.songId];
                              setState(() {
                                _selectedItems.removeAt(index);
                                _markAsChanged();
                              });

                              // Show snackbar with undo action
                              showAppSnackBar(
                                context,
                                'Removed "${removedSong?.title ?? 'Unavailable song'}"',
                                actionLabel: 'Undo',
                                analyticsAction: 'song_removed',
                                onAction: () => _putBack(index, removedItem),
                              );
                            },
                            child: SetlistSongRow(
                              index: songNumber,
                              song: song,
                              savedTitle: item.songTitle,
                              savedArtist: item.songArtist,
                              // Assigned people are always materialised into the
                              // kit roster, so it alone resolves the labels.
                              performers: performerLabel(
                                item.performerIds,
                                peopleById(_eventKit?.people ?? const []),
                              ),
                              trailing: song == null
                                  ? null
                                  : Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Who plays this',
                                          icon: Badge(
                                            isLabelVisible:
                                                item.performerIds.isNotEmpty,
                                            label: Text(
                                              '${item.performerIds.length}',
                                            ),
                                            child: const Icon(
                                              Icons.person_outline,
                                            ),
                                          ),
                                          onPressed: () => _assignPerformers(
                                            index,
                                            songNumber,
                                          ),
                                        ),
                                        SetlistKeySlot(
                                          song.ourKey,
                                          color: MonoPulseColors.accentOrange,
                                          background:
                                              MonoPulseColors.accentOrange10,
                                        ),
                                        const SizedBox(
                                          width: MonoPulseSpacing.sm,
                                        ),
                                        SetlistBpmSlot(song.ourBPM),
                                        if (song.spotifyUrl != null) ...[
                                          const SizedBox(
                                            width: MonoPulseSpacing.xs,
                                          ),
                                          InkWell(
                                            onTap: () async {
                                              final uri = Uri.parse(
                                                song.spotifyUrl!,
                                              );
                                              if (await canLaunchUrl(uri)) {
                                                await launchUrl(
                                                  uri,
                                                  mode: LaunchMode
                                                      .externalApplication,
                                                );
                                              }
                                            },
                                            child: const Icon(
                                              Icons.play_circle_fill,
                                              color: MonoPulseColors
                                                  .beatModeAccent,
                                              size: 24,
                                            ),
                                          ),
                                        ] else
                                          const SizedBox(width: 28),
                                      ],
                                    ),
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
          bottomNavigationBar: saveBar.unlessShownByShell(context),
        ),
      ),
    );
  }
}

class _SongPickerSheet extends StatefulWidget {
  const _SongPickerSheet({
    required this.songs,
    required this.selectedSongs,
    required this.scrollController,
    required this.onConfirm,
    required this.onPaste,
  });

  final VoidCallback onPaste;
  final List<Song> songs;
  final List<Song> selectedSongs;
  final ScrollController scrollController;
  final ValueChanged<List<Song>> onConfirm;

  @override
  State<_SongPickerSheet> createState() => _SongPickerSheetState();
}

class _SongPickerSheetState extends State<_SongPickerSheet> {
  late List<Song> _tempSelected;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _tempSelected = List.from(widget.selectedSongs);
  }

  @override
  Widget build(BuildContext context) {
    final filteredSongs = widget.songs
        .where(
          (s) =>
              _searchQuery.isEmpty ||
              s.title.toLowerCase().contains(_searchQuery.toLowerCase()) ||
              s.artist.toLowerCase().contains(_searchQuery.toLowerCase()),
        )
        .toList();

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.only(
            left: MonoPulseSpacing.lg,
            right: MonoPulseSpacing.lg,
            bottom: MonoPulseSpacing.lg,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Select Songs (${_tempSelected.length})',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              CustomButton(
                onPressed: () => widget.onConfirm(_tempSelected),
                label: 'Done',
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.lg),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'Search...',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ).namedByHint,
        ),
        ListTile(
          leading: const Icon(Icons.content_paste),
          title: const Text('Paste a list'),
          subtitle: const Text('From Notes, messages or a document'),
          trailing: const Icon(Icons.chevron_right),
          onTap: widget.onPaste,
        ),
        Expanded(
          child: ListView.builder(
            controller: widget.scrollController,
            itemCount: filteredSongs.length,
            itemBuilder: (context, index) {
              final song = filteredSongs[index];
              final isSelected = _tempSelected.any((s) => s.id == song.id);
              return CheckboxListTile(
                value: isSelected,
                onChanged: (v) => setState(
                  () => v == true
                      ? _tempSelected.add(song)
                      : _tempSelected.removeWhere((s) => s.id == song.id),
                ),
                title: Text(song.title),
                subtitle: Text(song.artist),
              );
            },
          ),
        ),
      ],
    );
  }
}
