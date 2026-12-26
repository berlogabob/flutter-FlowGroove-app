import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/midi_song.dart';
import '../../models/section.dart';
import '../../models/section_span.dart';
import '../../models/song_lab.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/midi_song_provider.dart';
import '../../providers/permissions_provider.dart';
import '../../services/audio/midi/midi_song_facts.dart';
import '../../services/save_state.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/split_bars.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../app_dropdown_field.dart';
import '../../widgets/field_label.dart';

class ArrangementSheet extends ConsumerStatefulWidget {
  ArrangementSheet({required this.entry, this.bandId, super.key})
    : assert(entry.midiSong != null, 'A MIDI song is required');

  final SongLabEntry entry;
  final String? bandId;

  @override
  ConsumerState<ArrangementSheet> createState() => _ArrangementSheetState();
}

class _ArrangementSheetState extends ConsumerState<ArrangementSheet> {
  late int _startBar;
  late bool _useFileTempo;
  late String _endBehavior;

  final _bars = <String, int>{};
  late final _saveId =
      'arrangement-${widget.entry.id}-${identityHashCode(this)}';
  bool _saving = false;
  String? _error;

  String? get _bandId => widget.bandId ?? widget.entry.bandId;

  @override
  void initState() {
    super.initState();
    final meta = widget.entry.midiSong!;
    _startBar = meta.startBar;
    _useFileTempo = meta.useFileTempo;
    _endBehavior = meta.endBehavior;
  }

  /// Saves the arrangement and nothing else.
  ///
  /// The entry is as old as this sheet: its title, notes and tracks may have
  /// changed since on another device, so they stay as they are stored.
  Future<void> _save(List<SectionSpan> spans) async {
    final canEdit = _bandId == null
        ? ref.read(canEditProvider)
        : ref.read(canEditBandProvider(_bandId!));
    if (!canEdit || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final updated = widget.entry.copyWith(
      midiSong: widget.entry.midiSong!.copyWith(
        startBar: _startBar,
        sectionMap: spans,
        useFileTempo: _useFileTempo,
        endBehavior: _endBehavior,
      ),
    );
    final result = await _store(ref, _saveId, widget.entry, updated, _bandId);
    if (!mounted) return;
    if (result.state == SaveState.notSaved) {
      setState(() {
        _saving = false;
        _error = userMessage(
          result.error!,
          what: 'Could not save.',
          stackTrace: result.stackTrace,
        );
      });
      return;
    }
    if (result.state == SaveState.onThisPhone) {
      showAppSnackBar(context, result.message);
    }
    Navigator.of(context).pop(updated);
  }

  Widget _stepper(String label, int value, ValueChanged<int>? onChanged) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        tooltip: 'Decrease $label',
        onPressed: onChanged != null && value > 0
            ? () => onChanged(value - 1)
            : null,
        icon: const Icon(Icons.remove),
      ),
      Text('$value'),
      IconButton(
        tooltip: 'Increase $label',
        onPressed: onChanged == null ? null : () => onChanged(value + 1),
        icon: const Icon(Icons.add),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final canEdit = _bandId == null
        ? ref.watch(canEditProvider)
        : ref.watch(canEditBandProvider(_bandId!));
    final songs = ref.watch(
      _bandId == null ? songsProvider : bandSongsProvider(_bandId!),
    );
    final midi = ref.watch(midiSongProvider(widget.entry));
    if (songs.hasError || midi.hasError) {
      return SafeArea(
        child: Text(
          userMessage(
            (songs.error ?? midi.error)!,
            what: 'Could not load the arrangement.',
          ),
        ),
      );
    }
    if (songs.isLoading || midi.isLoading) {
      return const SafeArea(child: Center(child: CircularProgressIndicator()));
    }
    final song = songs.value
        ?.where((song) => song.id == widget.entry.songId)
        .firstOrNull;
    final data = midi.value;
    if (song == null || data == null) {
      return const SafeArea(child: Text('Song or MIDI file unavailable'));
    }
    final facts = factsOf(data, beatsPerBar: song.accentBeats);
    final sections = song.sections;
    final songBpm = song.ourBPM ?? song.originalBPM;
    final prefill = splitBars(facts.bars, sections.length);
    _fillBars(_bars, sections, widget.entry.midiSong!, prefill);
    final editable = canEdit && !_saving;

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
            const Text(
              'MIDI arrangement',
              style: MonoPulseTypography.titleLarge,
            ),
            Text(
              '${facts.bars} bars · ${data.tracks.length} instruments · '
              '${facts.leadInBars} lead-in bars',
              style: MonoPulseTypography.bodySmall,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Use ${facts.bpm.round()} BPM?'),
              subtitle: Text(
                'Otherwise keep song BPM'
                '${songBpm == null ? '' : ' ($songBpm)'}',
              ),
              value: _useFileTempo,
              onChanged: editable
                  ? (value) => setState(() => _useFileTempo = value)
                  : null,
            ),
            _stepper(
              'File starts at bar $_startBar',
              _startBar,
              editable ? (value) => setState(() => _startBar = value) : null,
            ),
            for (var i = 0; i < sections.length; i++)
              _stepper(
                '${sections[i].name} bars',
                _bars[sections[i].id]!,
                editable
                    ? (value) => setState(() => _bars[sections[i].id] = value)
                    : null,
              ),
            LabeledField(
              label: 'At end of file',
              child: AppDropdownField<String>(
                initialValue: _endBehavior,

                items: [
                  for (final behavior in LoopBehavior.values)
                    DropdownMenuItem(
                      value: behavior.name,
                      child: Text(behavior.name),
                    ),
                ],
                onChanged: editable
                    ? (value) => setState(() => _endBehavior = value!)
                    : null,
              ),
            ),
            if (_error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: MonoPulseSpacing.md),
            if (canEdit)
              FilledButton(
                onPressed: editable && sections.isNotEmpty
                    ? () {
                        var start = 0;
                        final spans = <SectionSpan>[];
                        for (var i = 0; i < sections.length; i++) {
                          final bars = _bars[sections[i].id]!;
                          spans.add(
                            SectionSpan(
                              sectionId: sections[i].id,
                              startBar: start,
                              bars: bars,
                            ),
                          );
                          start += bars;
                        }
                        _save(spans);
                      }
                    : null,
                child: Text(_saving ? 'Saving…' : 'Save'),
              ),
          ],
        ),
      ),
    );
  }
}

/// Saves what changed; reports where it is after 10 seconds at most. At the
/// end of the file: design specs anchor to line numbers above.
Future<SaveResult> _store(
  WidgetRef ref,
  String id,
  SongLabEntry before,
  SongLabEntry after,
  String? bandId,
) {
  final repo = ref.read(labRepositoryProvider);
  final name = 'Arrangement of "${before.title ?? 'MIDI song'}"';
  return ref
      .read(savesProvider.notifier)
      .save(
        account: ref.read(currentUserProvider).value?.uid ?? '',
        id: id,
        what: name,
        text: name,
        write: () => repo.saveChanges(before, after, bandId: bandId),
      );
}

/// Gives each section without a draft its saved length, or a share of the file.
void _fillBars(
  Map<String, int> bars,
  List<Section> sections,
  MidiSongMeta meta,
  List<int> prefill,
) {
  for (var i = 0; i < sections.length; i++) {
    bars.putIfAbsent(
      sections[i].id,
      () =>
          meta.sectionMap
              .where((span) => span.sectionId == sections[i].id)
              .firstOrNull
              ?.bars ??
          (prefill.isEmpty ? 0 : prefill[i]),
    );
  }
}
