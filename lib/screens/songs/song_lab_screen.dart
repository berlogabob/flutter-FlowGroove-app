import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../models/audio_region.dart';
import '../../models/band.dart';
import '../../models/song.dart';
import '../../models/song_lab.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../router/app_router.dart';
import '../../services/analytics_service.dart';
import '../../services/audio/audio_note_edit.dart' show entryNotes;
import '../../services/export/lab_markdown.dart';
import '../../services/idea_recorder.dart';
import '../../repositories/firestore_lab_repository.dart';
import '../../services/pending_storage_deletes.dart';
import '../../services/save_state.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/chordpro.dart';
import '../../utils/confirmed_write.dart';
import '../../utils/member_label.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_filter_chip.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/custom_text_field.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/error_banner.dart';
import '../../widgets/field_label.dart';
import '../../widgets/midi/midi_import_flow.dart';
import '../../widgets/midi/midi_song_panel.dart';
import '../../widgets/standard_screen_scaffold.dart';
import '../../widgets/app_dropdown_field.dart';
import 'components/lab_recording_sheet.dart';

/// Song Lab timeline (#67): a reverse-chronological journal of typed entries
/// for one song — the history of "our version" (notes, decisions,
/// experiments, problems). Quick-add covers 4 types; the model carries more.
class SongLabScreen extends ConsumerStatefulWidget {
  const SongLabScreen({
    required this.song,
    this.bandId,
    this.embedded = false,
    super.key,
  });

  final Song song;
  final String? bandId;

  /// True when hosted inside the Song Page's Lab tab: no own scaffold or
  /// shell-menu publication (the page owns those); Save version / Export
  /// surface as inline icons next to the Entries/Tasks toggle instead.
  final bool embedded;

  @override
  ConsumerState<SongLabScreen> createState() => _SongLabScreenState();
}

class _SongLabScreenState extends ConsumerState<SongLabScreen> {
  static const _uuid = Uuid();

  /// null = all types.
  LabEntryType? _typeFilter;
  bool _showTasks = false;
  bool _migrated = false;
  bool _importingMidi = false;
  (String, String?) get _key => (widget.song.id, widget.bandId);

  bool get _canEdit => widget.bandId == null
      ? ref.watch(canEditProvider)
      : ref.watch(canEditBandProvider(widget.bandId!));

  bool _canEditNow() =>
      mounted &&
      (widget.bandId == null
          ? ref.read(canEditProvider)
          : ref.read(canEditBandProvider(widget.bandId!)));

  /// How long a delete waits for a refusal before Undo is offered.
  static const _undoDelay = Duration(milliseconds: 500);

  bool _canDeleteEntry(SongLabEntry entry) {
    if (!mounted) return false;
    final user = ref.read(appUserProvider);
    return _canEditNow() ||
        (widget.bandId != null &&
            !user.isLoading &&
            !user.hasError &&
            user.value != null &&
            user.value!.accessRole != 'demo' &&
            user.value!.uid == entry.authorId);
  }

  static const _quickTypes = [
    LabEntryType.note,
    LabEntryType.decision,
    LabEntryType.experiment,
    LabEntryType.problem,
  ];

  static const _typeIcons = <LabEntryType, IconData>{
    LabEntryType.note: Icons.sticky_note_2_outlined,
    LabEntryType.idea: Icons.lightbulb_outline,
    LabEntryType.decision: Icons.gavel_outlined,
    LabEntryType.experiment: Icons.science_outlined,
    LabEntryType.problem: Icons.report_problem_outlined,
    LabEntryType.task: Icons.check_circle_outline,
    LabEntryType.rehearsalNote: Icons.event_note_outlined,
    LabEntryType.recording: Icons.mic_outlined,
    LabEntryType.versionChange: Icons.history,
    LabEntryType.reference: Icons.link,
  };

  static String _typeLabel(LabEntryType t) => switch (t) {
    LabEntryType.rehearsalNote => 'Rehearsal note',
    LabEntryType.versionChange => 'Version',
    _ => t.name[0].toUpperCase() + t.name.substring(1),
  };

  /// One-time lazy migration (#66): the song's free-text notes become the
  /// first timeline entry, so the Lab never opens empty on an annotated song.
  Future<void> _migrateNotesIfNeeded(List<SongLabEntry> entries) async {
    if (_migrated || entries.isNotEmpty || !_canEditNow()) return;
    final notes = widget.song.notes;
    if (notes == null || notes.trim().isEmpty) return;
    _migrated = true;
    final uid = ref.read(firebaseAuthProvider).currentUser?.uid ?? '';
    final repo = ref.read(labRepositoryProvider);
    final (songId, bandId) = _key;
    final now = DateTime.now();
    try {
      // Imported before: an entry the user deleted stays deleted.
      if (await repo.notesImported(songId, bandId: bandId)) return;
      if (!_canEditNow()) return;
      await allWrites([
        repo.markNotesImported(songId, bandId: bandId),
        repo.saveEntry(
          SongLabEntry(
            id: FirestoreLabRepository.importedNotesId,
            songId: songId,
            bandId: bandId,
            type: LabEntryType.note,
            title: 'Imported notes',
            body: notes,
            authorId: uid,
            createdAt: now,
            updatedAt: now,
          ),
          bandId: bandId,
        ),
      ]);
    } catch (e) {
      // The notes stay on the song; the next visit tries again.
      debugPrint('[Lab] notes not imported: $e');
    }
  }

  Future<void> _compose(LabEntryType type, {SongLabEntry? existing}) async {
    if (!_canEditNow()) return;
    final id = _uuid.v4();
    await showAppSheet<void>(
      context: context,
      builder: (_) => _ComposeEntrySheet(
        type: existing?.type ?? type,
        song: widget.song,
        existing: existing,
        onSave: (result) => _saveComposed(id, type, existing, result),
      ),
    );
  }

  /// Why the typed entry was not saved; null when it is saved or queued.
  Future<String?> _saveComposed(
    String id,
    LabEntryType type,
    SongLabEntry? existing,
    _ComposeResult result,
  ) async {
    if (!_canEditNow()) return _noLongerEditable;
    final repo = ref.read(labRepositoryProvider);
    final (songId, bandId) = _key;
    final text = [result.title, result.body].nonNulls.join('\n');
    if (existing != null) {
      // Only the text: the entry may have changed while the sheet was open.
      final edited = existing.copyWith(
        title: result.title,
        body: result.body,
        clearTitle: result.title == null,
        clearBody: result.body == null,
      );
      return _keep(
        id,
        'Your Lab entry',
        text,
        () => repo.saveChanges(existing, edited, bandId: bandId),
      );
    }
    final now = DateTime.now();
    final entry = SongLabEntry(
      id: id,
      songId: songId,
      bandId: bandId,
      type: type,
      title: result.title,
      body: result.body,
      sectionId: result.sectionId,
      status: switch (type) {
        LabEntryType.decision => 'active',
        LabEntryType.experiment => 'planned',
        _ => null,
      },
      authorId: ref.read(firebaseAuthProvider).currentUser?.uid ?? '',
      createdAt: now,
      updatedAt: now,
    );
    final refused = await _keep(
      id,
      'Your Lab entry',
      text,
      () => repo.saveEntry(entry, bandId: bandId),
    );
    if (refused == null) {
      unawaited(AnalyticsService.logLabEntryAdded(type: type.name));
    }
    return refused;
  }

  static const _noLongerEditable = "You can't edit this Lab now.";

  /// Saves what the user typed, see [Saves.save].
  Future<String?> _keep(
    String id,
    String what,
    String text,
    Future<void> Function() write, {
    String? done,
  }) async {
    final result = await ref
        .read(savesProvider.notifier)
        .save(
          account: ref.read(firebaseAuthProvider).currentUser?.uid ?? '',
          id: id,
          what: what,
          text: text,
          write: write,
        );
    if (result.state == SaveState.notSaved) return result.message;
    final said = result.state == SaveState.onThisPhone ? result.message : done;
    if (said != null && mounted) showAppSnackBar(context, said);
    return null;
  }

  /// A change without typed text. Offline it is queued and nothing is said; a
  /// refusal is shown with Retry.
  Future<void> _write(String failed, Future<void> Function() write) async {
    void report(Object error, StackTrace? stackTrace) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(error, what: failed, stackTrace: stackTrace),
        error: true,
        actionLabel: 'Retry',
        onAction: () {
          if (_canEditNow()) unawaited(_write(failed, write));
        },
      );
    }

    try {
      await awaitServerAck(
        write(),
        onLate: (error, stackTrace) {
          if (error != null) report(error, stackTrace);
        },
      );
    } catch (error, stackTrace) {
      report(error, stackTrace);
    }
  }

  bool get _canImportMidi => canImportMidi(ref, widget.bandId);

  Future<void> _importMidi() async {
    if (_importingMidi || !_canImportMidi) return;
    setState(() => _importingMidi = true);
    try {
      await pickAndImportMidi(
        context,
        ref,
        songId: widget.song.id,
        bandId: widget.bandId,
      );
    } finally {
      if (mounted) setState(() => _importingMidi = false);
    }
  }

  /// Links the take's named regions to the song's structure (building one
  /// when the song has none), so the drums and launchpad can share the map.
  Future<void> _useAsSongMap(SongLabEntry entry) async {
    if (!_canEditNow()) return;
    final song = widget.song;
    final result = linkToSongMap(entry.regions, song.sections, newId: _uuid.v4);
    final songs = result.created == null
        ? null
        : ref.read(songRepositoryProvider);
    final uid = ref.read(currentUserProvider).value?.uid;
    final lab = ref.read(labRepositoryProvider);
    try {
      // Both at once: offline the first one is answered only much later.
      final ack = await awaitServerAck(
        allWrites([
          if (result.created case final sections?)
            // On top of the stored song: a bandmate may have changed it since.
            songs!.saveSongEdit(
              song.copyWith(sections: sections),
              original: song,
              uid: uid,
              bandId: widget.bandId,
            ),
          lab.saveChanges(
            entry,
            entry.copyWith(regions: result.regions),
            bandId: widget.bandId,
          ),
        ]),
        onLate: (error, stackTrace) {
          if (error == null || !mounted) return;
          showAppSnackBar(
            context,
            userMessage(error, what: 'Could not save.', stackTrace: stackTrace),
            error: true,
          );
        },
      );
      if (ack == WriteAck.queued) {
        if (mounted) {
          showAppSnackBar(
            context,
            'Song map is saved on this phone. It will sync when you are online.',
          );
        }
        return;
      }
      if (!mounted) return;
      showAppSnackBar(
        context,
        result.created != null
            ? 'Song map built from ${result.created!.length} regions'
            : result.unmatched == 0
            ? 'Regions linked to the song map'
            : result.unmatched == 1
            ? 'Linked; 1 region has no matching section'
            : 'Linked; ${result.unmatched} regions have no matching section',
      );
    } catch (e, stack) {
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(e, what: 'Could not save.', stackTrace: stack),
          error: true,
        );
      }
    }
  }

  Future<void> _delete(SongLabEntry entry) async {
    if (!_canDeleteEntry(entry)) return;
    final recording = entry.type == LabEntryType.recording;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => ConfirmationDialog(
        title: recording ? 'Delete recording?' : 'Delete entry?',
        message: recording
            ? 'The audio and its notes are gone for good — there is no undo '
                  'from here.'
            : 'The entry and its notes are gone for good — there is no undo '
                  'from here.',
        confirmLabel: 'Delete',
      ),
    );
    if (confirmed != true || !_canDeleteEntry(entry)) return;
    final repo = ref.read(labRepositoryProvider);
    final pending = ref.read(pendingStorageDeletesProvider);
    final uid = ref.read(appUserProvider).value?.uid;
    final key = _key;
    bool canRestore() =>
        mounted &&
        _key == key &&
        _canEditNow() &&
        ref.read(appUserProvider).value?.uid == uid &&
        ref.read(firebaseAuthProvider).currentUser?.uid == uid;
    // A recording's audio has to outlive the snackbar for Undo's restored
    // entry to still play; delete it only once the undo window shuts.
    final url =
        entry.type == LabEntryType.recording && entry.attachmentIds.isNotEmpty
        ? entry.attachmentIds.first
        : null;
    if (url != null) await pending.enqueue(url);
    if (!_canDeleteEntry(entry)) {
      if (url != null) await pending.cancel(url);
      return;
    }
    // Before the delete, so an emptied Lab does not import the notes again.
    if (widget.song.notes?.trim().isNotEmpty ?? false) {
      unawaited(
        repo
            .markNotesImported(widget.song.id, bandId: widget.bandId)
            .catchError((Object _) {}),
      );
    }
    void flush() {
      if (url != null) {
        unawaited(pending.flushAfter(url, undoGracePeriod));
      }
    }

    Future<void> failed() async {
      if (url != null) await pending.cancel(url);
      if (mounted) {
        showAppSnackBar(context, 'Could not delete entry. Try again.');
      }
    }

    try {
      // Undo must not wait for the server: offline it answers much later.
      final ack = await awaitServerAck(
        repo.deleteEntry(widget.song.id, entry.id, bandId: widget.bandId),
        deadline: _undoDelay,
        onLate: (error, _) => error == null ? flush() : unawaited(failed()),
      );
      if (ack == WriteAck.confirmed) flush();
    } catch (_) {
      await failed();
      return;
    }
    if (!mounted) return;
    Future<void> undo() async {
      if (!canRestore()) return;
      try {
        if (url != null) await pending.cancel(url);
        if (!canRestore()) return;
        await awaitServerAck(repo.saveEntry(entry, bandId: key.$2));
      } catch (_) {
        if (mounted) {
          showAppSnackBar(
            context,
            "Couldn't restore — try again",
            error: true,
            actionLabel: canRestore() ? 'Retry' : null,
            onAction: undo,
          );
        }
      }
    }

    showAppSnackBar(
      context,
      'Entry deleted',
      actionLabel: canRestore() ? 'Undo' : null,
      onAction: undo,
    );
  }

  Future<void> _setStatus(SongLabEntry entry, String status) async {
    if (!_canEditNow()) return;
    final repo = ref.read(labRepositoryProvider);
    final updated = entry.copyWith(status: status);
    await _write(
      'Could not change the status.',
      () => repo.saveChanges(entry, updated, bandId: widget.bandId),
    );
  }

  // ---- Versions (#70) ----

  Future<void> _saveVersion() async {
    if (!_canEditNow()) return;
    final (id, entryId) = (_uuid.v4(), _uuid.v4());
    await showAppSheet<void>(
      context: context,
      builder: (_) => _SaveVersionSheet(
        onSave: (result) => _writeVersion(id, entryId, result),
      ),
    );
  }

  Future<String?> _writeVersion(
    String id,
    String entryId,
    (String, String?, bool) result,
  ) async {
    if (!_canEditNow()) return _noLongerEditable;
    final (name, notes, makeCurrent) = result;
    final repo = ref.read(labRepositoryProvider);
    final (songId, bandId) = _key;
    final now = DateTime.now();
    final version = SongVersion(
      id: id,
      songId: songId,
      bandId: bandId,
      name: name,
      status: makeCurrent ? 'current' : 'archived',
      bpm: widget.song.ourBPM ?? widget.song.originalBPM,
      key: widget.song.ourKey ?? widget.song.originalKey,
      structureSnapshot: songMapSummary(
        widget.song.sections.map((s) => s.name).toList(),
      ),
      lyricsSnapshot: songToChordPro(widget.song),
      notes: notes,
      createdAt: now,
    );
    // The changelog lives in the timeline (never silently overwritten).
    final log = SongLabEntry(
      id: entryId,
      songId: songId,
      bandId: bandId,
      type: LabEntryType.versionChange,
      title: 'Version: $name',
      body: notes,
      versionId: id,
      authorId: ref.read(firebaseAuthProvider).currentUser?.uid ?? '',
      createdAt: now,
      updatedAt: now,
    );
    // A retry may run after this screen is gone; the server still checks.
    bool allowed() => !mounted || _canEditNow();
    return _keep(
      id,
      'Version "$name"',
      [name, ?notes].join('\n'),
      // All sent at once: offline none of them waits for another.
      () => allWrites([
        repo.saveVersion(version, bandId: bandId),
        if (makeCurrent && allowed())
          repo.setCurrentVersion(songId, id, bandId: bandId),
        if (allowed()) repo.saveEntry(log, bandId: bandId),
      ]),
      done: 'Version "$name" saved',
    );
  }

  Future<void> _exportMarkdown() async {
    // The open tab watches only its own list; without a listener the others
    // are disposed while they load.
    final held = [
      ref.listenManual(labEntriesProvider(_key), (_, _) {}),
      ref.listenManual(labTasksProvider(_key), (_, _) {}),
      ref.listenManual(labVersionsProvider(_key), (_, _) {}),
    ];
    try {
      final md = buildLabMarkdown(
        song: widget.song,
        entries: await ref.read(labEntriesProvider(_key).future),
        tasks: await ref.read(labTasksProvider(_key).future),
        versions: await ref.read(labVersionsProvider(_key).future),
      );
      final ok = await shareLabMarkdown(md, widget.song.title);
      if (!ok && mounted) showAppSnackBar(context, 'Export failed');
    } catch (e, stackTrace) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(
          e,
          what: 'Could not export the history.',
          stackTrace: stackTrace,
        ),
      );
    } finally {
      for (final list in held) {
        list.close();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canEdit = _canEdit;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            MonoPulseSpacing.lg,
            MonoPulseSpacing.md,
            MonoPulseSpacing.lg,
            0,
          ),
          child: Row(
            children: [
              Expanded(
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Entries')),
                    ButtonSegment(value: true, label: Text('Tasks')),
                  ],
                  selected: {_showTasks},
                  onSelectionChanged: (s) =>
                      setState(() => _showTasks = s.first),
                ),
              ),
              // Embedded: the page's ⋮ is for song-wide tools, so the Lab's
              // own two actions live here instead of a menu sheet.
              if (widget.embedded) ...[
                IconButton(
                  onPressed: canEdit ? _saveVersion : null,
                  icon: const Icon(Icons.bookmark_add_outlined),
                  tooltip: 'Save version',
                ),
                IconButton(
                  onPressed: _exportMarkdown,
                  icon: const Icon(Icons.description_outlined),
                  tooltip: 'Export history (Markdown)',
                ),
              ],
            ],
          ),
        ),
        Expanded(child: _showTasks ? _tasksTab() : _entriesTab()),
      ],
    );

    if (widget.embedded) return body;
    return StandardScreenScaffold(
      title: 'Lab — ${widget.song.title}',
      menuItems: [
        if (canEdit)
          AppMenuItem(
            icon: Icons.bookmark_add_outlined,
            label: 'Save version',
            onTap: _saveVersion,
          ),
        AppMenuItem(
          icon: Icons.description_outlined,
          label: 'Export history (Markdown)',
          onTap: _exportMarkdown,
        ),
      ],
      body: body,
    );
  }

  Widget _entriesTab() {
    final entriesAsync = ref.watch(labEntriesProvider(_key));
    return entriesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, stack) => Center(
        child: Text(
          userMessage(e, what: 'Could not load the Lab.', stackTrace: stack),
        ),
      ),
      data: (entries) {
        _migrateNotesIfNeeded(entries);
        final visible = _typeFilter == null
            ? entries
            : entries.where((e) => e.type == _typeFilter).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _quickAddRow(),
            if (entries.isNotEmpty) _filterRow(),
            Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MonoPulseSpacing.xxl,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: EmptyState(
                            icon: Icons.science_outlined,
                            message: entries.isEmpty
                                ? 'The story of this song starts here'
                                : 'Nothing of this type yet',
                            hint: entries.isEmpty
                                ? 'Capture ideas, decisions ("why we play it '
                                      'this way"), experiments and problems — '
                                      'so the band never loses the context.'
                                : null,
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(
                        bottom: MonoPulseSpacing.fabClearance,
                      ),
                      itemCount: visible.length,
                      findChildIndexCallback: (key) {
                        final i = visible.indexWhere(
                          (e) => ValueKey(e.id) == key,
                        );
                        return i < 0 ? null : i;
                      },
                      itemBuilder: (context, i) => _entryCard(visible[i]),
                    ),
            ),
          ],
        );
      },
    );
  }

  // ---- Tasks tab (#68) ----

  Widget _tasksTab() {
    final tasksAsync = ref.watch(labTasksProvider(_key));
    return tasksAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, stack) => Center(
        child: Text(
          userMessage(e, what: 'Could not load tasks.', stackTrace: stack),
        ),
      ),
      data: (tasks) {
        final open = tasks.where((t) => t.isOpen).toList();
        final closed = tasks.where((t) => !t.isOpen).toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(MonoPulseSpacing.md),
              child: _canEdit
                  ? ActionChip(
                      avatar: const Icon(Icons.add, size: 18),
                      label: const Text('Add task'),
                      onPressed: _composeTask,
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: tasks.isEmpty
                  ? const EmptyState(
                      icon: Icons.check_circle_outline,
                      message: 'No homework yet',
                      hint:
                          'Tasks are song-scoped: "learn the solo", '
                          '"transcribe the bridge" — so everyone knows what '
                          'to prepare.',
                    )
                  : ListView(
                      padding: const EdgeInsets.only(
                        bottom: MonoPulseSpacing.fabClearance,
                      ),
                      children: [
                        for (final t in open) _taskCard(t),
                        if (closed.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.all(MonoPulseSpacing.md),
                            child: Text(
                              'Done',
                              style: MonoPulseTypography.bodySmall.copyWith(
                                color: context.mp.textSecondary,
                              ),
                            ),
                          ),
                        for (final t in closed) _taskCard(t),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  static const _statusOrder = [
    SongTaskStatus.todo,
    SongTaskStatus.doing,
    SongTaskStatus.done,
    SongTaskStatus.blocked,
    SongTaskStatus.skipped,
  ];

  Future<void> _cycleStatus(SongTask task) {
    if (!_canEditNow()) return Future.value();
    final next =
        _statusOrder[(_statusOrder.indexOf(task.status) + 1) %
            _statusOrder.length];
    final repo = ref.read(labRepositoryProvider);
    final updated = task.copyWith(status: next);
    return _write(
      'Could not change the status.',
      () => repo.saveTask(updated, bandId: widget.bandId),
    );
  }

  Widget _taskCard(SongTask t) {
    return Card(
      margin: const EdgeInsets.symmetric(
        horizontal: MonoPulseSpacing.lg,
        vertical: MonoPulseSpacing.xs,
      ),
      child: ListTile(
        dense: true,
        title: Text(
          t.title,
          style: t.isOpen
              ? null
              : TextStyle(
                  decoration: TextDecoration.lineThrough,
                  color: context.mp.textSecondary,
                ),
        ),
        subtitle: Text(
          [
            if (t.assignedToUserId != null) _memberName(t.assignedToUserId!),
            if (t.dueAt != null) 'due ${t.dueAt!.day}/${t.dueAt!.month}',
          ].join(' · '),
        ),
        // Tap the chip to cycle the status.
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ActionChip(
              label: Text(t.status.name),
              onPressed: _canEdit ? () => _cycleStatus(t) : null,
            ),
            if (_canEdit)
              IconButton(
                tooltip: 'Delete task',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _deleteTask(t),
              ),
          ],
        ),
        onLongPress: !_canEdit ? null : () => _deleteTask(t),
      ),
    );
  }

  Future<void> _deleteTask(SongTask t) async {
    if (!_canEditNow()) return;
    final repo = ref.read(labRepositoryProvider);
    void failed() {
      if (mounted) {
        showAppSnackBar(context, 'Could not delete task. Try again.');
      }
    }

    try {
      await awaitServerAck(
        repo.deleteTask(widget.song.id, t.id, bandId: widget.bandId),
        deadline: _undoDelay,
        onLate: (error, _) {
          if (error != null) failed();
        },
      );
    } catch (_) {
      failed();
      return;
    }
    if (!mounted) return;
    showAppSnackBar(
      context,
      'Task deleted',
      actionLabel: 'Undo',
      onAction: () {
        if (!_canEditNow()) return;
        unawaited(
          _write(
            "Couldn't restore.",
            () => repo.saveTask(t, bandId: widget.bandId),
          ),
        );
      },
    );
  }

  String _memberName(String uid) {
    final bands = ref.read(bandsProvider).value ?? [];
    for (final band in bands) {
      for (final m in band.members) {
        if (m.uid == uid) {
          return memberLabel(displayName: m.displayName, email: m.email);
        }
      }
    }
    return 'Member';
  }

  Future<void> _composeTask() async {
    if (!_canEditNow()) return;
    final band = widget.bandId == null
        ? null
        : (ref.read(bandsProvider).value ?? [])
              .where((b) => b.id == widget.bandId)
              .firstOrNull;
    await showAppSheet<void>(
      context: context,
      builder: (_) => _ComposeTaskSheet(
        songId: widget.song.id,
        bandId: widget.bandId,
        members: band?.members ?? const [],
        onSave: (task) async {
          if (!_canEditNow()) return _noLongerEditable;
          final repo = ref.read(labRepositoryProvider);
          final bandId = widget.bandId;
          return _keep(
            task.id,
            'Your task',
            task.title,
            () => repo.saveTask(task, bandId: bandId),
          );
        },
      ),
    );
  }

  Widget _quickAddRow() {
    final canEdit = _canEdit;
    if (!canEdit) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MonoPulseSpacing.lg,
        MonoPulseSpacing.md,
        MonoPulseSpacing.lg,
        0,
      ),
      child: Wrap(
        spacing: MonoPulseSpacing.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          PopupMenuButton<LabEntryType>(
            tooltip: 'Add',
            onSelected: (t) =>
                t == LabEntryType.recording ? _composeRecording() : _compose(t),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: LabEntryType.recording,
                child: Text('Record'),
              ),
              for (final t in _quickTypes)
                PopupMenuItem(value: t, child: Text(_typeLabel(t))),
            ],
            child: Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.all(MonoPulseSpacing.sm),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add, size: 18),
                  SizedBox(width: MonoPulseSpacing.sm),
                  Text('Add'),
                ],
              ),
            ),
          ),
          if (!kIsWeb && (widget.bandId != null || ref.watch(canEditProvider)))
            TextButton.icon(
              onPressed: _importingMidi ? null : _importMidi,
              icon: const Icon(Icons.file_upload_outlined),
              label: const Text('Import MIDI'),
            ),
        ],
      ),
    );
  }

  /// Record/attach an audio idea (#69) — shared capture path (#145).
  Future<void> _composeRecording() async {
    if (!_canEditNow()) return;
    await captureIdea(
      context,
      ref,
      songId: widget.song.id,
      bandId: widget.bandId,
    );
  }

  Widget _filterRow() => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: MonoPulseSpacing.lg,
      vertical: MonoPulseSpacing.sm,
    ),
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          AppFilterChip(
            label: 'All',
            selected: _typeFilter == null,
            onSelected: (_) => setState(() => _typeFilter = null),
          ),
          const SizedBox(width: MonoPulseSpacing.sm),
          for (final t in _quickTypes) ...[
            AppFilterChip(
              label: _typeLabel(t),
              selected: _typeFilter == t,
              onSelected: (sel) => setState(() => _typeFilter = sel ? t : null),
            ),
            const SizedBox(width: MonoPulseSpacing.sm),
          ],
        ],
      ),
    ),
  );

  String _sectionName(String? sectionId) {
    if (sectionId == null) return '';
    final match = widget.song.sections.where((s) => s.id == sectionId);
    return match.isEmpty ? '' : match.first.name;
  }

  Widget _entryCard(SongLabEntry e) {
    final section = _sectionName(e.sectionId);
    final superseded = e.status == 'superseded';
    final canEdit = _canEdit;
    final notes = entryNotes(e);
    final user = ref.watch(appUserProvider);
    final canDelete =
        canEdit ||
        (widget.bandId != null &&
            !user.isLoading &&
            !user.hasError &&
            user.value != null &&
            user.value!.accessRole != 'demo' &&
            user.value!.uid == e.authorId);
    return Card(
      key: ValueKey(e.id),
      margin: const EdgeInsets.symmetric(
        horizontal: MonoPulseSpacing.lg,
        vertical: MonoPulseSpacing.xs,
      ),
      child: ListTile(
        onTap: !kIsWeb && e.type == LabEntryType.midi && e.midiSong != null
            ? () => showAppSheet<void>(
                context: context,
                builder: (_) => MidiSongPanel(entry: e, bandId: widget.bandId),
              )
            : e.type == LabEntryType.recording && e.attachmentIds.isNotEmpty
            ? () => context.goAudioNote(e, bandId: widget.bandId)
            : null,
        leading: Icon(
          _typeIcons[e.type],
          color: superseded
              ? context.mp.textSecondary
              : MonoPulseColors.accentOrange,
        ),
        title: Text(
          e.title?.isNotEmpty == true ? e.title! : _typeLabel(e.type),
          style: superseded
              ? TextStyle(
                  decoration: TextDecoration.lineThrough,
                  color: context.mp.textSecondary,
                )
              : null,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (e.body?.isNotEmpty == true)
              Text(e.body!, maxLines: 4, overflow: TextOverflow.ellipsis),
            if (e.type == LabEntryType.recording && e.attachmentIds.isNotEmpty)
              // A new file gets a new player.
              LabAudioPlayer(
                key: ValueKey(e.attachmentIds.first),
                url: e.attachmentIds.first,
              ),
            Text(
              [
                _typeLabel(e.type),
                if (e.status != null) e.status!,
                if (section.isNotEmpty) section,
                if (notes.isNotEmpty)
                  '${notes.length} note${notes.length == 1 ? '' : 's'}',
                if (e.regions.isNotEmpty)
                  '${e.regions.length} region${e.regions.length == 1 ? '' : 's'}',
                '${e.createdAt.day}/${e.createdAt.month}/${e.createdAt.year}',
              ].join(' · '),
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
          ],
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (v) => switch (v) {
            'edit' => _compose(e.type, existing: e),
            'supersede' => _setStatus(e, 'superseded'),
            'accepted' || 'rejected' || 'tried' => _setStatus(e, v),
            'delete' => _delete(e),
            'songmap' => _useAsSongMap(e),
            _ => null,
          },
          itemBuilder: (_) => [
            if (canEdit && e.regions.any((r) => r.name.trim().isNotEmpty))
              const PopupMenuItem(
                value: 'songmap',
                child: Text('Use as song map'),
              ),
            if (canEdit)
              const PopupMenuItem(value: 'edit', child: Text('Edit')),
            if (canEdit &&
                e.type == LabEntryType.decision &&
                e.status == 'active')
              const PopupMenuItem(
                value: 'supersede',
                child: Text('Mark superseded'),
              ),
            if (canEdit && e.type == LabEntryType.experiment) ...[
              const PopupMenuItem(value: 'tried', child: Text('Tried it')),
              const PopupMenuItem(value: 'accepted', child: Text('Accepted')),
              const PopupMenuItem(value: 'rejected', child: Text('Rejected')),
            ],
            if (canDelete)
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
        ),
      ),
    );
  }
}

class _ComposeResult {
  _ComposeResult(this.title, this.body, this.sectionId);
  final String? title;
  final String? body;
  final String? sectionId;
}

/// A sheet that stays open, with everything typed, until the save worked.
mixin _KeepsDraft<T extends StatefulWidget> on State<T> {
  bool _saving = false;
  String? _refused;

  Future<void> _submit(Future<String?> Function() save) async {
    if (_saving) return;
    setState(() => _saving = true);
    final refused = await save();
    if (!mounted) return;
    if (refused == null) return Navigator.pop(context);
    setState(() {
      _saving = false;
      _refused = refused;
    });
  }

  Widget _refusal() => _refused == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: MonoPulseSpacing.md),
          child: ErrorBanner(message: _refused!, style: ErrorBannerStyle.card),
        );

  Widget _saveButton(String label, VoidCallback onPressed) => CustomButton(
    onPressed: onPressed,
    isLoading: _saving,
    label: _refused == null ? label : 'Retry',
  );
}

class _ComposeEntrySheet extends StatefulWidget {
  const _ComposeEntrySheet({
    required this.type,
    required this.song,
    required this.onSave,
    this.existing,
  });

  final Future<String?> Function(_ComposeResult) onSave;

  final LabEntryType type;
  final Song song;
  final SongLabEntry? existing;

  @override
  State<_ComposeEntrySheet> createState() => _ComposeEntrySheetState();
}

class _ComposeEntrySheetState extends State<_ComposeEntrySheet>
    with _KeepsDraft<_ComposeEntrySheet> {
  late final _title = TextEditingController(text: widget.existing?.title);
  late final _body = TextEditingController(text: widget.existing?.body);
  String? _sectionId;

  @override
  void initState() {
    super.initState();
    _sectionId = widget.existing?.sectionId;
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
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
              widget.existing == null
                  ? 'New ${widget.type.name}'
                  : 'Edit ${widget.type.name}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(label: 'Title (optional)', controller: _title),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(
              label: 'What happened?',
              controller: _body,
              maxLines: 5,
              minLines: 2,
              autofocus: true,
            ),
            if (widget.song.sections.isNotEmpty && widget.existing == null) ...[
              const SizedBox(height: MonoPulseSpacing.md),
              LabeledField(
                label: 'Section (optional)',
                child: AppDropdownField<String?>(
                  initialValue: _sectionId,

                  items: [
                    const DropdownMenuItem(child: Text('—')),
                    for (final s in widget.song.sections)
                      DropdownMenuItem(value: s.id, child: Text(s.name)),
                  ],
                  onChanged: (v) => setState(() => _sectionId = v),
                ),
              ),
            ],
            _refusal(),
            const SizedBox(height: MonoPulseSpacing.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                _saveButton(
                  'Save',
                  () => _submit(
                    () => widget.onSave(
                      _ComposeResult(
                        _title.text.trim().isEmpty ? null : _title.text.trim(),
                        _body.text.trim().isEmpty ? null : _body.text.trim(),
                        _sectionId,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Add-task sheet (#68): title, optional due date, optional assignee (band
/// songs only — members come from the band).
class _ComposeTaskSheet extends StatefulWidget {
  const _ComposeTaskSheet({
    required this.songId,
    required this.bandId,
    required this.members,
    required this.onSave,
  });

  final Future<String?> Function(SongTask) onSave;
  final String songId;
  final String? bandId;
  final List<BandMember> members;

  @override
  State<_ComposeTaskSheet> createState() => _ComposeTaskSheetState();
}

class _ComposeTaskSheetState extends State<_ComposeTaskSheet>
    with _KeepsDraft<_ComposeTaskSheet> {
  /// One id per sheet: a retry writes the same task.
  final _id = const Uuid().v4();
  final _title = TextEditingController();
  DateTime? _dueAt;
  String? _assignee;

  @override
  void dispose() {
    _title.dispose();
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
            Text('New task', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(
              label: 'What needs to be prepared?',
              controller: _title,
              autofocus: true,
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            Row(
              children: [
                Expanded(
                  child: CustomButton(
                    icon: Icons.event,
                    label: _dueAt == null
                        ? 'Due date (optional)'
                        : 'Due ${_dueAt!.day}/${_dueAt!.month}',
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: DateTime.now(),
                        firstDate: DateTime.now(),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (picked != null) setState(() => _dueAt = picked);
                    },
                    variant: ButtonVariant.outline,
                  ),
                ),
              ],
            ),
            if (widget.members.isNotEmpty) ...[
              const SizedBox(height: MonoPulseSpacing.md),
              LabeledField(
                label: 'Assignee (optional)',
                child: AppDropdownField<String?>(
                  initialValue: _assignee,

                  items: [
                    const DropdownMenuItem(child: Text('—')),
                    for (final m in widget.members)
                      DropdownMenuItem(
                        value: m.uid,
                        child: Text(
                          memberLabel(
                            displayName: m.displayName,
                            email: m.email,
                          ),
                        ),
                      ),
                  ],
                  onChanged: (v) => setState(() => _assignee = v),
                ),
              ),
            ],
            _refusal(),
            const SizedBox(height: MonoPulseSpacing.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                _saveButton('Add', () {
                  final title = _title.text.trim();
                  if (title.isEmpty) return;
                  final now = DateTime.now();
                  unawaited(
                    _submit(
                      () => widget.onSave(
                        SongTask(
                          id: _id,
                          songId: widget.songId,
                          bandId: widget.bandId,
                          title: title,
                          assignedToUserId: _assignee,
                          dueAt: _dueAt,
                          createdAt: now,
                          updatedAt: now,
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Save-version sheet (#70): name, optional notes, mark-current flag.
class _SaveVersionSheet extends StatefulWidget {
  const _SaveVersionSheet({required this.onSave});

  final Future<String?> Function((String, String?, bool)) onSave;

  @override
  State<_SaveVersionSheet> createState() => _SaveVersionSheetState();
}

class _SaveVersionSheetState extends State<_SaveVersionSheet>
    with _KeepsDraft<_SaveVersionSheet> {
  final _name = TextEditingController();
  final _notes = TextEditingController();
  bool _makeCurrent = true;

  @override
  void dispose() {
    _name.dispose();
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
            Text('Save version', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: MonoPulseSpacing.xs),
            Text(
              'A named snapshot of the song as it is right now — key, BPM, '
              'structure and the full chord chart.',
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textSecondary,
              ),
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(
              label: 'Name (e.g. v0.3, Live, Acoustic)',
              controller: _name,
              autofocus: true,
            ),
            const SizedBox(height: MonoPulseSpacing.md),
            CustomTextField(
              label: 'What changed? (optional)',
              controller: _notes,
              maxLines: 2,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Mark as current version'),
              value: _makeCurrent,
              onChanged: (v) => setState(() => _makeCurrent = v),
            ),
            _refusal(),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: MonoPulseSpacing.sm),
                _saveButton('Save', () {
                  final name = _name.text.trim();
                  if (name.isEmpty) return;
                  final notes = _notes.text.trim();
                  unawaited(
                    _submit(
                      () => widget.onSave((
                        name,
                        notes.isEmpty ? null : notes,
                        _makeCurrent,
                      )),
                    ),
                  );
                }),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
