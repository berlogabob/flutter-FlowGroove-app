import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../models/section.dart';
import '../../models/song.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../providers/song_form_provider.dart';
import '../../repositories/doc_patch.dart' show changedFields;
import '../../services/export/chordpro_export.dart';
import '../../services/export/pdf_service.dart';
import '../../services/export/setlist_export_sheet.dart';
import '../../services/save_state.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/chordpro.dart';
import '../../utils/snackbar.dart';
import '../../utils/song_tags.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/confirmation_dialog.dart';
import '../../widgets/error_banner.dart' show ErrorBanner;
import '../../widgets/menu_items_scope.dart';
import '../../widgets/performance_sheet_view.dart';
import '../../widgets/route_load_error.dart';
import '../../widgets/unified_item/song_card_actions.dart';
import '../performance_sheet_screen.dart';
import 'add_song_screen.dart';
import 'components/import_lyrics_dialog.dart';
import 'song_editor_screen.dart';
import 'song_lab_screen.dart';
import '../../services/analytics_service.dart';

/// Song Page tab order — enum declaration order drives both the segment row
/// and the IndexedStack, so they can't drift apart.
enum _SongTab { edit, sheet, lab }

/// The song's home: one screen with three modes — Edit (details + structure),
/// Sheet (perform/read), Lab (the song's working journal). Tapping a
/// song anywhere lands here; the shell bar's ⋮ carries the song-wide tools
/// (Metronome, Tuner, Spotify, Add to band, exports, song editor).
class SongPageScreen extends ConsumerStatefulWidget {
  const SongPageScreen({
    required this.songId,
    this.initialSong,
    this.bandId,
    this.initialTab,
    super.key,
  });

  final String songId;

  /// Snapshot passed through navigation `extra`; the live stream (personal or
  /// band library) takes over once it emits, so edits and remote changes show
  /// up without re-navigation. Null on deep links / web refresh.
  final Song? initialSong;

  final String? bandId;

  /// 'edit' | 'sheet' (default) | 'lab'.
  final String? initialTab;

  @override
  ConsumerState<SongPageScreen> createState() => _SongPageScreenState();
}

class _SongPageScreenState extends ConsumerState<SongPageScreen>
    with SongCardActions<SongPageScreen> {
  late _SongTab _tab = switch (widget.initialTab) {
    'edit' => _SongTab.edit,
    'lab' => _SongTab.lab,
    _ => _SongTab.sheet,
  };

  /// Tabs are built lazily on first visit and kept alive after (IndexedStack),
  /// so unvisited tabs (e.g. the Lab) cost nothing until opened.
  late final Set<_SongTab> _visited = {_tab};

  /// Sheet-tab transpose, forwarded to PDF export and Stage mode.
  int _transpose = 0;

  /// Bumped after the full-screen song editor saves, so an already-built
  /// Edit tab re-keys and re-inits its form from the saved song.
  int _editEpoch = 0;

  @override
  String? get songActionsBandId => widget.bandId;

  @override
  void initState() {
    super.initState();
    final bandId = widget.bandId;
    if (bandId != null) {
      unawaited(
        AnalyticsService.logBandContentViewed(bandId: bandId, type: 'song'),
      );
    }
    if (_tab == _SongTab.sheet) {
      unawaited(AnalyticsService.logPerformanceSheetOpened());
    }
  }

  /// The song as the library last had it.
  Song? _lastSeen;

  /// The library is loaded and the song is not in it.
  bool _gone = false;

  /// Its deletion here waits for the server; the page closes after that.
  bool _deleting = false;

  Song? _liveSong() {
    final async = widget.bandId == null
        ? ref.watch(songsProvider)
        : ref.watch(bandSongsProvider(widget.bandId!));
    _gone = false;
    if (async.value case final songs?) {
      for (final s in songs) {
        if (s.id == widget.songId) return _lastSeen = s;
      }
    }
    final known = _lastSeen?.id == widget.songId
        ? _lastSeen
        : widget.initialSong;
    if (!async.hasValue || async.isLoading || async.hasError || _deleting) {
      return known;
    }
    _gone = true;
    // The Edit tab holds typed text: it stays, under a message.
    final typed =
        _visited.contains(_SongTab.edit) &&
        ref.watch(songFormStateProvider.select((f) => f.hasUnsavedChanges));
    return typed ? known : null;
  }

  void _selectTab(_SongTab t) {
    if (t == _SongTab.sheet && _tab != t) {
      unawaited(AnalyticsService.logPerformanceSheetOpened());
    }
    setState(() {
      _tab = t;
      _visited.add(t);
    });
  }

  void _openStage(Song song) {
    unawaited(AnalyticsService.logStageModeEntered());
    // rootNavigator: full-screen over the shell so its bottom bar doesn't
    // stack under the stage view's own bar (the double-bar bug).
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => PerformanceSheetScreen(
          title: song.title.trim().isEmpty ? 'Song' : song.title.trim(),
          sections: song.sections,
          song: song,
          songKey: song.ourKey,
          bpm: song.ourBPM ?? song.originalBPM,
          timeTop: song.accentBeats,
          initialTranspose: _transpose,
        ),
      ),
    );
  }

  /// Full-screen map + ChordPro editor for the whole song; saves directly
  /// to the library on close (user decision — no staging through the form).
  Future<void> _openSongEditor(Song song) async {
    if (!_canEditSongNow()) {
      showAppSnackBar(context, 'Only band editors can change this song');
      return;
    }
    // The editor writes straight to the song, so refuse while the Edit tab
    // holds unsaved form changes — merging the two silently would lose one.
    if (_visited.contains(_SongTab.edit) &&
        ref.read(songFormStateProvider).hasUnsavedChanges) {
      showAppSnackBar(context, 'Save or discard your Edit changes first');
      return;
    }
    final uid = ref.read(currentUserProvider).value?.uid;
    if (uid == null) return;
    // Read now: this page may be gone when the editor closes.
    final repo = ref.read(songRepositoryProvider);
    final saves = ref.read(savesProvider.notifier);
    final bandId = widget.bandId;
    // rootNavigator: full-screen editor with its own bottom bar over the
    // shell (the double-bar bug).
    final result = await Navigator.of(context, rootNavigator: true)
        .push<ImportedSong>(
          MaterialPageRoute(
            builder: (_) => SongEditorScreen(
              title: song.title,
              sections: song.sections,
              artist: song.artist,
              songKey: song.ourKey,
              bpm: song.ourBPM ?? song.originalBPM,
              timeTop: song.accentBeats,
            ),
          ),
        );
    if (result == null) return;
    // A bandmate may have saved while the editor was open: only what was
    // changed in it is saved.
    final updated = applyEditorResult(result, opened: song, latest: song);
    if (changedFields(song.toJson(), updated.toJson()).isEmpty) return;
    final saved = await saves.save(
      account: uid,
      id: const Uuid().v4(),
      what: 'Song "${updated.title}"',
      text: songToChordPro(updated),
      write: () =>
          repo.saveSongEdit(updated, original: song, uid: uid, bandId: bandId),
    );
    if (saved.state != SaveState.synced) {
      showGlobalSnackBar(
        saved.message,
        error: saved.state == SaveState.notSaved,
      );
    }
    // A form with typed text is not replaced; its save joins the two edits.
    if (saved.state == SaveState.notSaved ||
        !mounted ||
        ref.read(songFormStateProvider).hasUnsavedChanges) {
      return;
    }
    setState(() => _editEpoch++);
  }

  Future<void> _exportPdf(Song song) async {
    final layout = await pickSongSheetPdfLayout(context);
    if (layout == null) return;
    try {
      await PdfService.exportSongSheet(
        song.title,
        song.sections,
        transpose: _transpose,
        songKey: song.ourKey,
        bpm: song.ourBPM ?? song.originalBPM,
        timeTop: song.accentBeats,
        fitOnePage: layout == SetlistPdfLayout.compact,
      );
    } catch (e, stack) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(e, what: 'Could not export the PDF.', stackTrace: stack),
      );
    }
  }

  Future<void> _exportChordPro(Song song) async {
    try {
      await shareSongChordPro(song);
    } catch (e, stack) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(
          e,
          what: 'Could not export the ChordPro file.',
          stackTrace: stack,
        ),
      );
    }
  }

  /// Can this user modify the song? Band copies need the editor/admin role
  /// (same arrays the Firestore rules read); personal songs need a signed-in
  /// non-demo user. The old band songs screen gated on this — the unified
  /// page must too, or viewers get an editor that fails only at save time.
  bool _canEditSong() {
    if (widget.bandId case final b?) {
      return ref.watch(canEditBandProvider(b));
    }
    return ref.watch(currentUserProvider).value != null &&
        !ref.watch(isDemoUserProvider);
  }

  /// Event-handler variant of [_canEditSong] — `ref.watch` outside build is
  /// invalid, so handlers re-check with `ref.read`.
  bool _canEditSongNow() {
    if (widget.bandId case final b?) {
      return ref.read(canEditBandProvider(b));
    }
    return ref.read(currentUserProvider).value != null &&
        !ref.read(isDemoUserProvider);
  }

  Future<void> _deleteSong(Song song) async {
    if (!_canEditSongNow()) return;
    final confirmed = await ConfirmationDialog.showDeleteDialog(
      context,
      title: 'Delete Song',
      message: 'Are you sure you want to delete "${song.title}"?',
    );
    if (!confirmed || !mounted || !_canEditSongNow()) return;
    final user = ref.read(currentUserProvider).value;
    if (user == null) return;
    _deleting = true;
    try {
      final repo = ref.read(songRepositoryProvider);
      final bandId = widget.bandId;
      if (bandId == null) {
        await awaitServerAck(repo.deleteSong(song.id, uid: user.uid));
      } else {
        await awaitServerAck(repo.deleteBandSong(bandId, song.id));
      }
      if (!mounted) return;
      if (context.canPop()) {
        context.pop();
      } else if (bandId == null) {
        context.goNamed('songs');
      } else {
        context.goNamed('band-songs', pathParameters: {'id': bandId});
      }
    } catch (e, stack) {
      _deleting = false;
      if (!mounted) return;
      showAppSnackBar(
        context,
        userMessage(e, what: 'Could not delete the song.', stackTrace: stack),
      );
    }
  }

  List<AppMenuItem> _menuItems(Song song) {
    // Only bands the user can write to — viewers' bands would fail at save.
    final bands = editableBands(ref.watch(bandsProvider).value ?? const []);
    return [
      AppMenuItem(
        icon: Icons.av_timer,
        label: 'Metronome',
        onTap: () => openInMetronome(song),
      ),
      AppMenuItem(
        icon: Icons.tune,
        label: 'Open in Tuner',
        onTap: () => openInTuner(song),
      ),
      if (song.spotifyUrl != null)
        AppMenuItem(
          icon: Icons.play_circle_fill,
          label: 'Play on Spotify',
          onTap: () => openSpotify(song),
        ),
      if (bands.isNotEmpty)
        AppMenuItem(
          icon: Icons.add_to_queue,
          label: 'Add to band…',
          onTap: () => pickBandAndAdd(song, bands),
        ),
      if (_canEditSong())
        AppMenuItem(
          icon: Icons.edit_note,
          label: 'Song editor',
          onTap: () => _openSongEditor(song),
        ),
      AppMenuItem(
        icon: Icons.picture_as_pdf_outlined,
        label: 'Export PDF',
        onTap: () => _exportPdf(song),
      ),
      AppMenuItem(
        icon: Icons.description_outlined,
        label: 'Export ChordPro',
        onTap: () => _exportChordPro(song),
      ),
      if (_canEditSong())
        AppMenuItem(
          icon: Icons.delete_outline,
          label: 'Delete',
          destructive: true,
          onTap: () => _deleteSong(song),
        ),
    ];
  }

  Widget _header(Song song, _SongTab activeTab) {
    final meta = [
      if (song.artist.trim().isNotEmpty) song.artist.trim(),
      if (song.ourKey ?? song.originalKey case final k? when k.isNotEmpty) k,
      if (song.ourBPM ?? song.originalBPM case final b?) '$b BPM',
      if (activeTab == _SongTab.sheet && song.capo != null) 'Capo ${song.capo}',
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MonoPulseSpacing.lg,
        MonoPulseSpacing.md,
        MonoPulseSpacing.lg,
        0,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title.trim().isEmpty ? 'Song' : song.title.trim(),
                  style: MonoPulseTypography.titleLarge.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  softWrap: true,
                ),
                if (meta.isNotEmpty)
                  Text(
                    meta,
                    style: MonoPulseTypography.labelLarge.copyWith(
                      color: context.mp.textSecondary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                if (activeTab == _SongTab.sheet && _transpose != 0)
                  if (song.ourKey ?? song.originalKey case final k?
                      when k.trim().isNotEmpty)
                    Text(
                      'Original key: ${k.trim()} → ${transposeChord(k.trim(), _transpose)}',
                      style: MonoPulseTypography.labelLarge.copyWith(
                        color: context.mp.textSecondary,
                      ),
                    ),
              ],
            ),
          ),
          if (activeTab == _SongTab.sheet && song.hasSheetContent) ...[
            // Visible, not only in Menu: export is the other thing people do
            // with a sheet (it carries the current transpose).
            IconButton.filledTonal(
              onPressed: () => _exportPdf(song),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              tooltip: 'Export PDF',
            ),
            const SizedBox(width: MonoPulseSpacing.sm),
            IconButton.filledTonal(
              onPressed: () => _openStage(song),
              icon: const Icon(Icons.fullscreen),
              tooltip: 'Stage mode',
            ),
          ],
        ],
      ),
    );
  }

  Widget _sheetTab(Song song, {required bool canEdit}) {
    return PerformanceSheetView(
      sections: song.sections,
      bpm: song.ourBPM ?? song.originalBPM,
      initialTranspose: _transpose,
      onTransposeChanged: (t) => setState(() => _transpose = t),
      emptyState: Center(
        child: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'No lyrics or chords yet.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(color: context.mp.textSecondary),
              ),
              const SizedBox(height: MonoPulseSpacing.xl),
              // Second door into the Edit tab — hidden with it for viewers.
              if (ref.watch(isDemoUserProvider))
                const Text('Demo songs are read-only.')
              else if (canEdit)
                FilledButton.icon(
                  onPressed: () => _selectTab(_SongTab.edit),
                  icon: const Icon(Icons.edit_note),
                  label: const Text('Add lyrics & chords'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final song = _liveSong();
    if (song == null) {
      final async = widget.bandId == null
          ? ref.watch(songsProvider)
          : ref.watch(bandSongsProvider(widget.bandId!));
      final failed = async.hasError && !async.isLoading;
      // Loaded, and the id is not in it: deleted, or a stale link.
      final missing = !failed && async.hasValue && !async.isLoading;
      if (failed || missing) {
        return RouteLoadError(
          message: failed
              ? 'Could not load this song.'
              : 'This song was deleted or you no longer have access.',
          onRetry: !failed
              ? null
              : () => widget.bandId == null
                    ? ref.invalidate(songsProvider)
                    : ref.invalidate(bandSongsProvider(widget.bandId!)),
        );
      }
      // Deep link / refresh before the library stream has emitted.
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    // Band copies hide the Edit tab from non-editors (the save would only be
    // rules-denied).
    // Derived per build — NOT written back to _tab — so an editor whose
    // permissions are still loading (gate temporarily false) can open Edit
    // once the bands stream emits.
    final editVisible = widget.bandId == null || _canEditSong();
    final activeTab = !editVisible && _tab == _SongTab.edit
        ? _SongTab.sheet
        : _tab;
    // The coerced Sheet must render even if only Edit was "visited".
    final built = {..._visited, activeTab};

    return MenuScopePublisher(
      data: MenuScopeData(
        title: song.title.trim().isEmpty ? 'Song' : song.title.trim(),
        items: _menuItems(song),
      ),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_gone)
                const ErrorBanner(
                  message:
                      'This song was deleted or you no longer have access. '
                      'What you typed cannot be saved: copy what you need.',
                ),
              _header(song, activeTab),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  MonoPulseSpacing.lg,
                  MonoPulseSpacing.md,
                  MonoPulseSpacing.lg,
                  MonoPulseSpacing.sm,
                ),
                child: SegmentedButton<_SongTab>(
                  showSelectedIcon: false,
                  segments: [
                    if (editVisible)
                      const ButtonSegment(
                        value: _SongTab.edit,
                        label: Text('Edit'),
                        icon: Icon(Icons.edit_outlined),
                      ),
                    const ButtonSegment(
                      value: _SongTab.sheet,
                      label: Text('Sheet'),
                      icon: Icon(Icons.queue_music),
                    ),
                    const ButtonSegment(
                      value: _SongTab.lab,
                      label: Text('Lab'),
                      icon: Icon(Icons.science_outlined),
                    ),
                  ],
                  selected: {activeTab},
                  onSelectionChanged: (s) => _selectTab(s.first),
                ),
              ),
              Expanded(
                // Fixed 3-slot stack: slots never shift when the Edit segment
                // is hidden, so Sheet/Lab keep their state and index.
                child: IndexedStack(
                  index: activeTab.index,
                  children: [
                    // Not just hidden: an embedded AddSongScreen stays a live
                    // lifecycle observer that would keep attempting saves.
                    if (editVisible && built.contains(_SongTab.edit))
                      AddSongScreen(
                        key: ValueKey('edit-${widget.songId}-$_editEpoch'),
                        song: song,
                        bandId: widget.bandId,
                        embedded: true,
                      )
                    else
                      const SizedBox.shrink(),
                    if (built.contains(_SongTab.sheet))
                      _sheetTab(song, canEdit: editVisible)
                    else
                      const SizedBox.shrink(),
                    if (built.contains(_SongTab.lab))
                      SongLabScreen(
                        key: ValueKey('lab-${widget.songId}'),
                        song: song,
                        bandId: widget.bandId,
                        embedded: true,
                      )
                    else
                      const SizedBox.shrink(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The full-screen editor's [result] on top of [latest], the newest stored
/// copy. Only what the user changed since [opened] is taken from [result], so
/// a bandmate's change to another field survives.
@visibleForTesting
Song applyEditorResult(
  ImportedSong result, {
  required Song opened,
  required Song latest,
}) {
  T? changed<T>(T? value, T? before) => value == before ? null : value;
  String? text(String? value) =>
      (value?.trim().isEmpty ?? true) ? null : value!.trim();
  String encoded(List<Section> sections) =>
      jsonEncode([for (final s in sections) s.toJson()]);

  return latest.copyWith(
    sections: encoded(result.sections) == encoded(opened.sections)
        ? null
        : result.sections,
    title: changed(text(result.title), text(opened.title)),
    artist: changed(text(result.artist), text(opened.artist)),
    ourKey: changed(result.ourKey, opened.ourKey) ?? latest.ourKey,
    ourBPM:
        changed(result.ourBpm, opened.ourBPM ?? opened.originalBPM) ??
        latest.ourBPM,
    capo: result.capo ?? latest.capo,
    accentBeats: changed(result.timeTop, opened.accentBeats),
    tags: result.tags.isEmpty
        ? null
        : {...latest.tags, ...SongTags.normalizeAll(result.tags)}.toList(),
    notes: joinNotes(latest.notes, result.notes),
  );
}
