import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../models/section.dart';
import '../../services/export/chordpro_export.dart';
import '../../services/export/pdf_service.dart';
import '../../services/export/setlist_export_sheet.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/chordpro.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/bottom_nav_or_action_bar.dart';
import '../../widgets/custom_button.dart';
import 'chordpro_sync_controller.dart';
import 'components/import_lyrics_dialog.dart';
import 'components/song_constructor/widgets/edit_section_dialog.dart';
import 'components/song_constructor/widgets/section_card.dart';
import 'components/song_constructor/widgets/section_picker.dart';

/// Full-screen editor where the visual song map and the ChordPro text are two
/// live-synced views of one store (the song's sections). Reorder/edit the map
/// and the text updates instantly; edit the text and the map reconciles back
/// (see [ChordProSyncController]). Returns the final sections + metadata as an
/// [ImportedSong] so the song form can apply them.
class SongEditorScreen extends StatefulWidget {
  const SongEditorScreen({
    required this.title,
    required this.sections,
    this.artist,
    this.songKey,
    this.bpm,
    this.timeTop,
    super.key,
  });

  final String title;
  final List<Section> sections;
  final String? artist;
  final String? songKey;
  final int? bpm;
  final int? timeTop;

  @override
  State<SongEditorScreen> createState() => _SongEditorScreenState();
}

class _SongEditorScreenState extends State<SongEditorScreen> {
  late final ChordProSyncController _sync;
  late final TextEditingController _textCtrl;
  late bool _mapExpanded = widget.sections.length >= 2;
  static const _uuid = Uuid();

  @override
  void initState() {
    super.initState();
    _sync = ChordProSyncController(
      sections: widget.sections,
      title: widget.title,
      artist: widget.artist,
      ourKey: widget.songKey,
      ourBpm: widget.bpm,
      timeTop: widget.timeTop,
    );
    _textCtrl = TextEditingController(text: _sync.text);
    _sync.addListener(_onSync);
  }

  void _onSync() {
    // Only push text into the field when it actually changed (a map edit); this
    // avoids yanking the caret while the user is typing in the field itself.
    if (_textCtrl.text != _sync.text) {
      _textCtrl.value = TextEditingValue(
        text: _sync.text,
        selection: TextSelection.collapsed(offset: _sync.text.length),
      );
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sync
      ..removeListener(_onSync)
      ..dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  ImportedSong _result() {
    final m = _sync.meta;
    return ImportedSong(
      sections: _sync.sections,
      title: m.title,
      artist: m.artist,
      ourKey: m.ourKey,
      ourBpm: m.ourBpm,
      timeTop: m.timeTop,
    );
  }

  void _close() {
    _sync.flushPending();
    Navigator.pop(context, _result().withExtras(_tags, _notes, _sync.capo));
  }

  Future<void> _editSection(Section s) async {
    final result = await showAppSheet<Map<String, dynamic>>(
      context: context,
      showDragHandle: false,
      builder: (_) => EditSectionDialog(section: s),
    );
    if (result == null || !mounted) return;
    final edited = s.copyWith(
      name: result['name'] as String?,
      notes: result['notes'] as String?,
      duration: result['duration'] as int?,
      chordChart: result['chordChart'] as String?,
    );

    // By id: the list may have another order by now, and a section that is
    // gone from the text stays gone.
    _sync.editMap(
      (sections) => [for (final x in sections) x.id == s.id ? edited : x],
    );
  }

  void _addSection() {
    showDialog<void>(
      context: context,
      builder: (dctx) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(MonoPulseSpacing.xxl),
          child: SectionPicker(
            onSectionSelected: (name) {
              Navigator.pop(dctx);
              // Not from the sections on screen: text typed just now is not
              // in them yet.
              final added = Section(id: _uuid.v4(), name: name, duration: 2);
              _sync.editMap((sections) => [...sections, added]);
            },
          ),
        ),
      ),
    );
  }

  Future<void> _import() async {
    final meta = _sync.meta;
    final imported = await showAppSheet<ImportedSong>(
      context: context,
      builder: (_) =>
          ImportLyricsDialog(seedTitle: meta.title, seedArtist: meta.artist),
    );
    if (imported == null || !mounted) return;

    // A paste with details only adds no sections and leaves the map alone.
    var mode = imported.sections.isEmpty
        ? ImportMode.append
        : ImportMode.replace;
    if (imported.sections.isNotEmpty && _sync.sections.isNotEmpty) {
      final choice = await showDialog<ImportMode>(
        context: context,
        builder: (dctx) => AlertDialog(
          title: const Text('You already have a song map'),
          content: const Text(
            'Replace it with the imported one, or append the imported sections?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dctx),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dctx, ImportMode.append),
              child: const Text('Append'),
            ),
            CustomButton(
              onPressed: () => Navigator.pop(dctx, ImportMode.replace),
              label: 'Replace',
            ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      mode = choice;
    }
    _tags.addAll(imported.tags);
    _notes = joinNotes(_notes, imported.notes);
    _sync.applyImport(
      imported.sections,
      mode,
      meta: ChordProSyncMeta(
        title: imported.title,
        artist: imported.artist,
        ourKey: imported.ourKey,
        ourBpm: imported.ourBpm,
        capo: imported.capo,
        timeTop: imported.timeTop,
      ),
    );
  }

  /// Opens [s] with the text typed so far.
  Future<void> _openSection(Section s) async {
    _sync.flushPending();
    for (final x in _sync.sections) {
      if (x.id == s.id) return _editSection(x);
    }
  }

  /// Undo works in here only, so its message leaves with the editor.
  bool _undoOffered = false;

  void _leave() {
    if (_undoOffered) ScaffoldMessenger.of(context).clearSnackBars();
    _close();
  }

  void _deleteSection(Section s) {
    var index = -1;
    var deleted = s;
    _sync.editMap((sections) {
      index = sections.indexWhere((x) => x.id == s.id);
      if (index == -1) return sections;
      deleted = sections[index];
      return [...sections]..removeAt(index);
    });
    if (index == -1) return;
    _undoOffered = true;
    showAppSnackBar(
      context,
      'Section "${deleted.name}" deleted',
      actionLabel: 'Undo',
      analyticsAction: 'section_delete',
      onAction: () {
        if (!mounted) return;
        _sync.editMap(
          (sections) =>
              [...sections]..insert(index.clamp(0, sections.length), deleted),
        );
      },
    );
  }

  // The editor does not show these; they go back to the song with the map.
  final _tags = <String>{};
  String? _notes;

  String get _exportTitle {
    final t = _sync.meta.title;
    return (t?.isNotEmpty ?? false) ? t! : widget.title;
  }

  Future<void> _exportPdf() async {
    final layout = await pickSongSheetPdfLayout(context);
    if (layout == null) return;
    final m = _sync.meta;
    try {
      await PdfService.exportSongSheet(
        _exportTitle,
        _sync.sections,
        songKey: m.ourKey,
        bpm: m.ourBpm,
        timeTop: m.timeTop,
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

  Future<void> _exportChordPro() async {
    _sync.flushPending();
    final ok = await shareChordProText(_sync.text, _exportTitle);
    if (!ok && mounted) {
      showAppSnackBar(context, 'ChordPro export failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = _sync.meta;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _leave();
      },
      child: Scaffold(
        // Pushed imperatively (Navigator.push), so it lives outside go_router
        // and can't use the shell's bottom bar — this screen renders its own
        // pushed-mode bar (Back/title/Menu). There is no top app bar.
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _mapSection(m),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(MonoPulseSpacing.md),
                  child: TextField(
                    controller: _textCtrl,
                    onChanged: _sync.updateFromText,
                    expands: true,
                    maxLines: null,
                    textAlignVertical: TextAlignVertical.top,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      hintText: '{title: …}\n{key: …}\n{start_of_verse: Verse 1}\n[Am]…\n{end_of_verse}',
                      alignLabelWithHint: true,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: AppBottomBar.actions(
          onBack: _leave,
          title: (m.title?.isNotEmpty ?? false) ? m.title! : 'Song editor',
          onMenu: () => showAppMenuSheet(
            context,
            title: (m.title?.isNotEmpty ?? false) ? m.title! : 'Song editor',
            items: [
              AppMenuItem(
                icon: Icons.add,
                label: 'Add section',
                onTap: _addSection,
              ),
              AppMenuItem(
                icon: Icons.playlist_add,
                label: 'Import lyrics & chords',
                onTap: _import,
              ),
              AppMenuItem(
                icon: Icons.picture_as_pdf_outlined,
                label: 'Export PDF',
                onTap: _exportPdf,
              ),
              AppMenuItem(
                icon: Icons.description_outlined,
                label: 'Export ChordPro',
                onTap: _exportChordPro,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Collapsible map header — mirrors the in-form SongConstructor: an always-
  /// visible meta line (key·scale · BPM · time) with a collapse toggle on the
  /// right, a thin proportional song-map graph on the second line, and (when
  /// expanded) the full reorderable section list.
  Widget _mapSection(ChordProSyncMeta m) {
    final sections = _sync.sections;
    final bits = <String>[
      if (m.ourKey != null && m.ourKey!.isNotEmpty)
        '${m.ourKey} · ${keyToScale(m.ourKey!).quality}',
      if (m.ourBpm != null) '${m.ourBpm} BPM',
      if (m.timeTop != null) '${m.timeTop}/4',
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.mp.borderDefault)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Main line: meta + collapse/expand toggle.
          InkWell(
            onTap: sections.isEmpty
                ? null
                : () => setState(() => _mapExpanded = !_mapExpanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                MonoPulseSpacing.lg,
                MonoPulseSpacing.md,
                MonoPulseSpacing.sm,
                MonoPulseSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      bits.isEmpty ? 'Song map' : bits.join('   ·   '),
                      style: MonoPulseTypography.bodyMedium.copyWith(
                        color: MonoPulseColors.accentOrange,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (sections.isNotEmpty)
                    AnimatedRotation(
                      turns: _mapExpanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        Icons.expand_more,
                        color: context.mp.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ),
          // Second line: thin proportional song-map graph.
          if (sections.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(
                left: MonoPulseSpacing.lg,
                right: MonoPulseSpacing.lg,
                bottom: MonoPulseSpacing.md,
              ),
              child: _thinMap(sections),
            )
          else
            Padding(
              padding: const EdgeInsets.only(
                left: MonoPulseSpacing.lg,
                right: MonoPulseSpacing.lg,
                bottom: MonoPulseSpacing.sm,
              ),
              child: Text(
                'No sections yet. Type lyrics below with chords in brackets, '
                'for example [Am]Hello. To add a section or import lyrics '
                'and chords, open Menu at the bottom.',
                style: MonoPulseTypography.bodySmall.copyWith(
                  color: context.mp.textSecondary,
                ),
              ),
            ),
          // Collapsible: the full reorderable section list.
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeInOut,
            child: (_mapExpanded && sections.isNotEmpty)
                ? ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.30,
                    ),
                    child: _reorderList(sections),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  /// A thin bar of section colours whose widths track each section's duration.
  Widget _thinMap(List<Section> sections) {
    return SizedBox(
      height: 8,
      child: Row(
        children: [
          for (final s in sections)
            Expanded(
              flex: s.duration > 0 ? s.duration : 1,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 1),
                decoration: BoxDecoration(
                  color: s.color,
                  borderRadius: BorderRadius.circular(MonoPulseRadius.handle),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _reorderList(List<Section> sections) {
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.sm),
      itemCount: sections.length,
      onReorderItem: (oldIndex, newIndex) {
        final id = sections[oldIndex].id;
        _sync.editMap((current) {
          final from = current.indexWhere((x) => x.id == id);
          if (from == -1) return current;
          final list = [...current];
          final item = list.removeAt(from);
          return list..insert(newIndex.clamp(0, list.length), item);
        });
      },
      itemBuilder: (context, i) {
        final s = sections[i];
        return Dismissible(
          key: ValueKey('dismiss_${s.id}'),
          direction: DismissDirection.endToStart,
          background: Container(
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: MonoPulseSpacing.xl),
            color: MonoPulseColors.error,
            child: Icon(Icons.delete, color: context.mp.textPrimary),
          ),
          onDismissed: (_) => _deleteSection(s),
          child: SectionCard(
            section: s,
            enableDrag: true,
            dragIndex: i,
            onTap: () => _openSection(s),
          ),
        );
      },
    );
  }
}
