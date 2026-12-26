import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../models/midi_pattern.dart';
import '../../models/song_lab.dart';
import '../../models/user_error.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/drum_practice_provider.dart';
import '../../providers/permissions_provider.dart';
import '../../repositories/firestore_lab_repository.dart';
import '../../screens/songs/components/drum_grid_editor.dart';
import '../../services/analytics_service.dart';
import '../../services/audio/midi/smf_parser.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/picked_file.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../custom_button.dart';
import '../midi/drum_kit_view.dart';
import '../midi/midi_import_flow.dart';

class DrumPracticePanel extends ConsumerStatefulWidget {
  const DrumPracticePanel({required this.songId, this.bandId, super.key});

  final String songId;
  final String? bandId;

  @override
  ConsumerState<DrumPracticePanel> createState() => _DrumPracticePanelState();
}

class _DrumPracticePanelState extends ConsumerState<DrumPracticePanel> {
  late final DrumPracticeNotifier _practice;

  @override
  void initState() {
    super.initState();
    _practice = ref.read(drumPracticeProvider.notifier);
    // Reopening the sheet keeps the loaded pattern; otherwise load the first
    // saved one so Sync with click works without an extra tap.
    _selectedId = ref.read(drumPracticeProvider).entryId;
    ref.listenManual(
      labEntriesProvider((widget.songId, widget.bandId)),
      (_, next) => next.whenData(_autoSelect),
      fireImmediately: true,
    );
  }

  void _autoSelect(List<SongLabEntry> entries) {
    if (_selectedId != null || ref.read(drumPracticeProvider).pattern != null) {
      return;
    }
    final first = entries.where(
      (e) => e.type == LabEntryType.midi && e.pattern != null,
    );
    if (first.isEmpty) return;
    final entry = first.first;
    scheduleMicrotask(() {
      if (!mounted || _selectedId != null) return;
      setState(() => _selectedId = entry.id);
      unawaited(
        _practice.loadPattern(
          entry.id,
          entry.pattern!.withName(entry.title ?? 'Drum pattern'),
        ),
      );
    });
  }

  @override
  void didUpdateWidget(covariant DrumPracticePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songId != widget.songId ||
        oldWidget.bandId != widget.bandId) {
      _preview = null;
      _selectedId = null;
      scheduleMicrotask(() {
        if (mounted) unawaited(_practice.clearPattern());
      });
    }
  }

  SongLabEntry? _preview;
  String? _error;
  String? _selectedId;
  bool _busy = false;

  bool get _canImport =>
      widget.bandId == null || ref.read(canEditBandProvider(widget.bandId!));

  @override
  void dispose() {
    // Saved patterns stay loaded so the metronome can drive them with the
    // sheet closed; only an unsaved import preview is discarded.
    if (_preview != null) unawaited(_practice.clearPattern());
    _practice.releaseUnlessSynced();
    super.dispose();
  }

  Future<void> _openEditor([SongLabEntry? entry]) async {
    final dirty = ValueNotifier<bool>(false);
    final parent = ProviderScope.containerOf(context, listen: false);
    final editorScope = ProviderContainer(
      overrides: [
        firebaseAuthProvider.overrideWithValue(
          parent.read(firebaseAuthProvider),
        ),
        drumPracticeProvider.overrideWith(() => _EditorPractice(parent)),
        // Draft editing and preview are available even without save access.
        canEditBandProvider.overrideWith((ref, bandId) => true),
        labRepositoryProvider.overrideWith(
          (ref) => _EditorRepository(
            firestore: parent.read(firebaseFirestoreProvider),
            auth: parent.read(firebaseAuthProvider),
            save: (entry, bandId) {
              if (!parent.read(canEditProvider)) {
                throw UserStateError(
                  'Cannot save: demo or read-only accounts cannot save patterns.',
                );
              }
              if (bandId != null && !parent.read(canEditBandProvider(bandId))) {
                throw UserStateError(
                  'Cannot save: you do not have permission to edit this band.',
                );
              }
              return parent
                  .read(labRepositoryProvider)
                  .saveEntry(entry, bandId: bandId);
            },
          ),
        ),
      ],
    );
    final route = MaterialPageRoute<SongLabEntry>(
      fullscreenDialog: true,
      builder: (ctx) => UncontrolledProviderScope(
        container: editorScope,
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) async {
            if (didPop) return;
            if (!dirty.value) {
              Navigator.of(ctx).pop();
              return;
            }
            final discard = await showDialog<bool>(
              context: ctx,
              builder: (dc) => AlertDialog(
                title: const Text('Discard changes?'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dc).pop(false),
                    child: const Text('Keep editing'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(dc).pop(true),
                    child: const Text('Discard'),
                  ),
                ],
              ),
            );
            if (discard == true && ctx.mounted) Navigator.of(ctx).pop();
          },
          child: Scaffold(
            appBar: AppBar(
              title: Text(entry == null ? 'New pattern' : 'Edit pattern'),
            ),
            body: DrumGridEditor(
              songId: widget.songId,
              bandId: widget.bandId,
              entry: entry,
              dirty: dirty,
            ),
          ),
        ),
      ),
    );
    try {
      await Navigator.of(context, rootNavigator: true).push(route);
      await route.completed;
      _tell(
        this,
        (editorScope.read(labRepositoryProvider) as _EditorRepository).notice,
      );
    } finally {
      editorScope.dispose();
      dirty.dispose();
    }
  }

  bool _cut = false;

  void _showError(Object error) {
    // Inline: a snackbar would render behind this bottom sheet.
    if (mounted) setState(() => _error = userMessage(error));
  }

  Future<void> _import() async {
    if (!_canImport) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // ignore: avoid_redundant_argument_values
      final file = await FilePicker.pickFile(type: FileType.any);
      if (file == null) return;
      final (pattern, cut) = await _readDrums(file);
      if (!mounted) return;
      final entry = _previewEntry(
        widget,
        file.name,
        pattern,
        ref.read(firebaseAuthProvider).currentUser?.uid,
      );
      setState(() {
        _preview = entry;
        _cut = cut;
        _selectedId = entry.id;
      });
      await _practice.loadPattern(
        entry.id,
        pattern.withName(file.name.split('.').first),
      );
      unawaited(
        AnalyticsService.logDrumPatternImported(hitCount: pattern.hits.length),
      );
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final entry = _preview;
    if (entry == null || !_canImport) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final notice = await saveOrQueue(
        'Drum pattern',
        ref.read(labRepositoryProvider).saveEntry(entry, bandId: widget.bandId),
      );
      unawaited(
        AnalyticsService.logDrumPatternSaved(
          hitCount: entry.pattern?.hits.length ?? 0,
        ),
      );
      if (!mounted) return;
      setState(() => _preview = null);
      _tell(this, notice);
    } catch (error) {
      _showError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = ref.watch(
      labEntriesProvider((widget.songId, widget.bandId)),
    );
    final state = ref.watch(drumPracticeProvider);
    final canImport =
        widget.bandId == null || ref.watch(canEditBandProvider(widget.bandId!));
    final pattern = state.entryId == _selectedId ? state.pattern : null;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, controller) => SafeArea(
        child: ListView(
          controller: controller,
          padding: const EdgeInsets.only(
            left: MonoPulseSpacing.lg,
            right: MonoPulseSpacing.lg,
            bottom: MonoPulseSpacing.lg,
          ),
          children: [
            Text('Drums', style: Theme.of(context).textTheme.titleLarge),
            entries.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, stack) => Text(
                userMessage(
                  error,
                  what: 'Could not load drums.',
                  stackTrace: stack,
                ),
              ),
              data: (entries) {
                final midi = entries.where(
                  (e) => e.type == LabEntryType.midi && e.pattern != null,
                );
                return Column(
                  children: [
                    if (midi.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: MonoPulseSpacing.md,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.queue_music,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                            const SizedBox(height: MonoPulseSpacing.sm),
                            Text(
                              'No MIDI patterns yet',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: MonoPulseSpacing.xs),
                            Text(
                              'Import a MIDI drum file or build a pattern step by step to play along with the click.',
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    for (final entry in midi)
                      ListTile(
                        title: Text(entry.title ?? 'MIDI pattern'),
                        selectedColor: Theme.of(context).colorScheme.onSurface,
                        leading: Icon(
                          _selectedId == entry.id
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                        ),
                        trailing: IconButton(
                          tooltip: 'Edit pattern',
                          icon: const Icon(Icons.edit_outlined),
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          onPressed: !_busy && entry.midi != null
                              ? () => _openEditor(entry)
                              : null,
                        ),
                        selected: _selectedId == entry.id,
                        enabled: !_busy && entry.midi != null,
                        onTap: () {
                          setState(() {
                            _preview = null;
                            _selectedId = entry.id;
                          });
                          unawaited(
                            _practice.loadPattern(
                              entry.id,
                              entry.pattern!.withName(
                                entry.title ?? 'Drum pattern',
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                );
              },
            ),
            SwitchListTile(
              title: const Text('Sync with click'),
              value: state.syncWithClick,
              onChanged: (enabled) {
                _practice.setSyncWithClick(enabled: enabled);
                unawaited(
                  AnalyticsService.logDrumSyncToggled(enabled: enabled),
                );
              },
            ),
            if (_preview != null) Text('Preview: ${_preview!.title}'),
            if (_preview != null && _cut)
              const Text('Only the first 4 bars are used'),
            if (pattern != null) ...[
              FilledButton.icon(
                onPressed: () {
                  if (state.playing) {
                    _practice.stop();
                    return;
                  }
                  unawaited(_practice.start());
                  unawaited(
                    AnalyticsService.logDrumPlayStarted(
                      syncWithClick: state.syncWithClick,
                    ),
                  );
                },
                icon: Icon(state.playing ? Icons.stop : Icons.play_arrow),
                label: Text(state.playing ? 'Stop' : 'Play'),
              ),
              Text('Speed', style: Theme.of(context).textTheme.labelMedium),
              Wrap(
                spacing: 8,
                children: [
                  for (final speed in [0.5, 0.75, 1.0])
                    ChoiceChip(
                      label: Text('${(speed * 100).round()}%'),
                      selected: state.speed == speed,
                      onSelected: (_) => _practice.setSpeed(speed),
                    ),
                ],
              ),
            ],
            if (pattern != null)
              DrumKitView(
                currentStep: state.currentStep,
                pattern: pattern,
                muted: state.muted,
                solo: state.solo,
                onToggleMute: _practice.toggleMute,
                onToggleSolo: _practice.toggleSolo,
              ),
            if (_error ?? state.error case final message?)
              Padding(
                padding: const EdgeInsets.only(bottom: MonoPulseSpacing.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: CustomButton(
                    onPressed: canImport && !_busy ? _import : null,
                    icon: Icons.file_upload_outlined,
                    label: 'Import .mid',
                    variant: ButtonVariant.outline,
                  ),
                ),
                const SizedBox(width: MonoPulseSpacing.md),
                Expanded(
                  child: CustomButton(
                    onPressed: _busy ? null : _openEditor,
                    icon: Icons.add,
                    label: 'New pattern',
                    variant: ButtonVariant.outline,
                  ),
                ),
              ],
            ),
            if (_preview != null)
              FilledButton(
                onPressed: canImport && !_busy ? _save : null,
                child: const Text('Save to Song Lab'),
              ),
          ],
        ),
      ),
    );
  }
}

/// The drum pattern in an imported file, and whether later bars were left out.
/// The picker takes any file, so this is where it is validated.
Future<(MidiPattern, bool)> _readDrums(PlatformFile file) async {
  final bytes = await readPickedBytes(file);
  var cut = false;
  final MidiPattern pattern;
  try {
    pattern = parseDrumSmf(bytes, onCut: () => cut = true);
  } on FormatException {
    throw const UserException('Not a valid MIDI file');
  }
  if (pattern.hits.isEmpty) {
    throw UserException(
      cut
          ? 'No drum notes in the first 4 bars'
          : 'No drum notes found in this file',
    );
  }
  return (pattern, cut);
}

/// The imported pattern as the entry that Save writes.
SongLabEntry _previewEntry(
  DrumPracticePanel panel,
  String title,
  MidiPattern pattern,
  String? authorId,
) {
  final now = DateTime.now();
  return SongLabEntry(
    id: const Uuid().v4(),
    songId: panel.songId,
    bandId: panel.bandId,
    type: LabEntryType.midi,
    title: title,
    authorId: authorId ?? '',
    createdAt: now,
    updatedAt: now,
    midi: pattern.toJson(),
  );
}

void _tell(State state, String? notice) {
  if (notice != null && state.mounted) {
    showAppSnackBar(state.context, notice);
  }
}

// Keep the editor's persistence guard separate from its local draft permissions.
class _EditorRepository extends FirestoreLabRepository {
  _EditorRepository({
    required super.firestore,
    required super.auth,
    required this.save,
  });

  final Future<void> Function(SongLabEntry entry, String? bandId) save;

  /// Set when the last save is only on this phone; the panel shows it.
  String? notice;

  @override
  Future<void> saveEntry(SongLabEntry entry, {String? bandId}) async =>
      notice = await saveOrQueue('Drum pattern', save(entry, bandId));
}

// Share playback while isolating draft permissions from the app's provider scope.
class _EditorPractice extends DrumPracticeNotifier {
  _EditorPractice(this.parent);

  final ProviderContainer parent;
  DrumPracticeNotifier get _practice =>
      parent.read(drumPracticeProvider.notifier);

  @override
  DrumPracticeState build() {
    final subscription = parent.listen(drumPracticeProvider, (_, next) {
      state = next;
    });
    ref.onDispose(subscription.close);
    return parent.read(drumPracticeProvider);
  }

  @override
  Future<void> loadPattern(String entryId, MidiPattern pattern) =>
      _practice.loadPattern(entryId, pattern);

  @override
  Future<void> start() => _practice.start();

  @override
  Future<void> stop() => _practice.stop();
}
