import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/live_session.dart';
import '../../models/midi_song.dart';
import '../../models/section.dart';
import '../../models/section_span.dart';
import '../../models/song_lab.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/backing_transport_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/metronome_provider.dart';
import '../../providers/data/midi_hidden_provider.dart';
import '../../providers/data/midi_song_provider.dart';
import '../../providers/live_session_providers.dart';
import '../../providers/permissions_provider.dart';
import '../../repositories/firestore_lab_repository.dart';
import '../../services/audio/midi/midi_song_meta_builder.dart';
import '../../services/audio/midi/note_edit.dart';
import '../../services/save_state.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../app_badge.dart';
import '../app_sheet.dart';
import '../custom_button.dart';
import '../live/live_share_sheet.dart';
import '../midi/arrangement_sheet.dart';
import '../midi/midi_import_flow.dart';
import 'note_editor_sheet.dart';
import 'section_card.dart';
import 'section_pad.dart';
import 'track_console.dart';

/// A bounded practice surface: only the content scrolls, never the transport.
class LaunchpadView extends ConsumerStatefulWidget {
  const LaunchpadView({
    required this.entry,
    required this.sections,
    this.header,
    super.key,
  });

  final SongLabEntry entry;
  final List<Section> sections;
  final Widget? header;

  @override
  ConsumerState<LaunchpadView> createState() => _LaunchpadViewState();
}

class _LaunchpadViewState extends ConsumerState<LaunchpadView> {
  Object? _error;
  String? _attachedKey;
  MidiSongData? _lastSong;
  Timer? _saveDebounce;

  /// Sends the edits that wait for the debounce. It holds what it needs, so
  /// it also works from [dispose], where `ref` does not.
  void Function()? _pendingSave;
  final _console = GlobalKey<State<TrackConsole>>();

  /// The entry with the mixer and note edits made here. It is ahead of
  /// [LaunchpadView.entry] until they are saved and come back.
  late SongLabEntry _working;
  late LabEntryEdits _edits;

  @override
  void dispose() {
    _saveNow();
    super.dispose();
  }

  /// The working entry with these console tracks; the silent ones stay.
  SongLabEntry _withTracks(List<MidiTrackMeta> visible) {
    final all = [..._working.midiSong!.tracks];
    for (final t in visible) {
      final i = all.indexWhere(
        (a) => a.index == t.index && a.channel == t.channel,
      );
      i >= 0 ? all[i] = t : all.add(t);
    }
    final midi = _working.midiSong!.copyWith(tracks: all);
    return _working.copyWith(midiSong: midi);
  }

  void _persist(SongLabEntry updated) {
    setState(() => _working = updated);
    final bandId = updated.bandId;
    final canEdit = bandId == null
        ? ref.read(canEditProvider)
        : ref.read(canEditBandProvider(bandId));
    if (!canEdit) return;
    final repo = ref.read(labRepositoryProvider);
    // Keeps the edit and offers Try again if the server refuses it.
    final saves = ref.read(savesProvider.notifier);
    final account = ref.read(currentUserProvider).value?.uid ?? '';
    _pendingSave = () {
      final edits = _edits;
      final entry = _working;
      final name = 'Mix and notes of "${entry.title ?? 'MIDI song'}"';
      unawaited(
        saves.save(
          account: account,
          id: 'mix-${entry.id}-${identityHashCode(edits)}',
          what: name,
          text: name,
          write: () => edits.save(repo, entry, bandId: entry.bandId),
        ),
      );
    };
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 600), _saveNow);
  }

  /// Sends the edits that still wait for the debounce, if any.
  void _saveNow() {
    _saveDebounce?.cancel();
    final save = _pendingSave;
    _pendingSave = null;
    save?.call();
  }

  Future<void> _reRender(SongLabEntry updated) async {
    _attachedKey = _renderKey(updated);
    _persist(updated);
    final transport = ref.read(backingTransportProvider.notifier);
    final resume =
        ref.read(backingTransportProvider).playingId ??
        ref.read(backingTransportProvider).queuedId;
    await transport.attach(
      updated,
      widget.sections.isEmpty
          ? [Section(id: 'song', name: 'Song', duration: 0)]
          : widget.sections,
    );
    if (resume != null && mounted) await transport.launch(resume);
    (_console.currentState as dynamic)?.reapplyLive();
  }

  @override
  void initState() {
    super.initState();
    _edits = LabEntryEdits(_working = widget.entry);
    _scheduleAttach();
  }

  @override
  void didUpdateWidget(LaunchpadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.id != widget.entry.id) {
      _saveNow();
      _lastSong = null;
      _edits = LabEntryEdits(_working = widget.entry);
    } else if (!identical(oldWidget.entry, widget.entry)) {
      // Someone else's change, or a save of ours coming back: edits that
      // still wait here stay on top of it.
      _working = _edits.rebase(_working, widget.entry);
    }
    if (_renderKey(oldWidget.entry) != _renderKey(widget.entry) &&
            _renderKey(widget.entry) != _attachedKey ||
        !identical(oldWidget.sections, widget.sections)) {
      _scheduleAttach();
    }
  }

  void _retry() {
    retryMidiSong(ref.invalidate, widget.entry);
    setState(_scheduleAttach);
  }

  void _scheduleAttach() {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) return;
    _error = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_attach());
    });
  }

  Future<void> _attach() async {
    final entry = widget.entry;
    final sections = widget.sections;
    _attachedKey = _renderKey(entry);
    try {
      final song = await ref.read(midiSongProvider(entry).future);
      if (!mounted || widget.entry != entry) return;
      final beats = ref.read(metronomeProvider).beatsPerMeasure;
      final bars = _songBars(song, beats) ?? 0;
      await ref
          .read(backingTransportProvider.notifier)
          .attach(
            entry,
            sections.isEmpty
                ? [Section(id: 'song', name: 'Song', duration: bars)]
                : sections,
          );
    } catch (error) {
      // A failed render says why itself, and its pads can be tapped again.
      final said = !mounted || ref.read(backingTransportProvider).error != null;
      if (!said && widget.entry == entry) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return const SizedBox.shrink();
    }
    final state = ref.watch(backingTransportProvider);
    final transport = ref.read(backingTransportProvider.notifier);
    final metro = ref.watch(_launchpadMetro);
    // Keep the last parsed song while an edited entry reloads, so the strips
    // stay mounted and the page does not jump.
    final loaded = ref.watch(midiSongProvider(widget.entry)).value;
    if (loaded != null) _lastSong = loaded;
    final song = loaded ?? _lastSong;
    final sections = {for (final s in widget.sections) s.id: s};
    final bars = _songBars(song, metro.beatsPerMeasure);
    final spans = state.spans.isEmpty
        ? [SectionSpan(sectionId: 'song', startBar: 0, bars: bars ?? 0)]
        : state.spans;
    final totalBars = spans.fold<int>(
      0,
      (end, span) => math.max(end, span.startBar + span.bars),
    );
    final bpm = widget.entry.midiSong?.useFileTempo == true
        ? song?.initialBpm ?? widget.entry.midiSong!.initialBpm
        : metro.bpm.toDouble();
    final consoleTracks = <MidiTrackMeta>[];
    if (song != null) {
      final settings = buildMidiSongMeta(song, previous: _working.midiSong);
      consoleTracks.addAll(settings.tracks.where((t) => t.noteCount > 0));
    }
    // Play starts where the music starts, not on a silent lead-in section.
    var firstId = spans.first.sectionId;
    if (song != null) {
      final ticksPerBar = song.ppq * metro.beatsPerMeasure;
      final firstTick = song.tracks
          .expand((t) => t.notes)
          .fold<int?>(
            null,
            (min, n) => min == null || n.tick < min ? n.tick : min,
          );
      if (firstTick != null && ticksPerBar > 0) {
        final bar = firstTick ~/ ticksPerBar;
        firstId = spans
            .firstWhere(
              (s) => s.startBar + s.bars > bar,
              orElse: () => spans.first,
            )
            .sectionId;
      }
    }
    final current = sections[state.queuedId ?? state.playingId];
    final disabled = state.rendering || song == null || _error != null;

    void launch(String id) {
      if (!disabled) unawaited(transport.launch(id));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: const ValueKey('launchpad-content'),
            padding: const EdgeInsets.all(MonoPulseSpacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.header != null) widget.header!,
                if (widget.header != null) const Divider(),
                const LiveHostBar(),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        bars == null
                            ? 'Loading MIDI…'
                            : 'MIDI ${bpm.round()} BPM · $bars bars',
                        style: MonoPulseTypography.bodySmall,
                      ),
                    ),
                    _MidiMenu(entry: widget.entry),
                  ],
                ),
                if (bars != null && bars < totalBars)
                  Text('Covers $bars of $totalBars bars'),
                if (state.rendering) Text('Rendering ${bpm.round()} BPM…'),
                if (_error != null || state.error != null)
                  Row(
                    children: [
                      Expanded(child: Text(state.error ?? _noFile)),
                      TextButton(onPressed: _retry, child: const Text('Retry')),
                    ],
                  ),
                const SizedBox(height: MonoPulseSpacing.sm),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final columns =
                        constraints.maxWidth >= 390 &&
                            MediaQuery.textScalerOf(context).scale(1) <= 1.3
                        ? 3
                        : 2;
                    final width =
                        (constraints.maxWidth -
                            MonoPulseSpacing.sm * (columns - 1)) /
                        columns;
                    return Wrap(
                      spacing: MonoPulseSpacing.sm,
                      runSpacing: MonoPulseSpacing.sm,
                      children: [
                        for (final span in spans)
                          SizedBox(
                            width: width,
                            child: IgnorePointer(
                              ignoring: disabled,
                              child: SectionPad(
                                name: sections[span.sectionId]?.name ?? 'Song',
                                bars: span.bars,
                                color:
                                    sections[span.sectionId]?.color ??
                                    MonoPulseColors.accentOrange,
                                state: state.padState(span.sectionId),
                                mode: state.mode,
                                queuedLabel:
                                    'Next ${state.quantize.label.toLowerCase()}',
                                onTap: () => launch(span.sectionId),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const Divider(),
                if (consoleTracks.isNotEmpty)
                  TrackConsole(
                    key: _console,
                    tracks: consoleTracks,
                    onChanged: (tracks) => _persist(_withTracks(tracks)),
                    onProgramChanged: (tracks) =>
                        unawaited(_reRender(_withTracks(tracks))),
                    onEdit: (track) {
                      final song = ref
                          .read(midiSongProvider(widget.entry))
                          .value;
                      if (song == null) return;
                      final fileTrack = song.tracks
                          .where(
                            (t) =>
                                t.index == track.index &&
                                t.channel == track.channel,
                          )
                          .firstOrNull;
                      showAppSheet<void>(
                        context: context,
                        // A swipe on the body would close it unasked.
                        enableDrag: false,
                        builder: (_) => NoteEditorSheet(
                          track: track,
                          notes: track.editedNotes != null
                              ? notesFromFlat(track.editedNotes!)
                              : fileTrack?.notes ?? [],
                          ppq: song.ppq,
                          // The click's bar length, not the time signature.
                          beatsPerBar: ref
                              .read(metronomeProvider)
                              .beatsPerMeasure,
                          sections: [
                            for (final span in state.spans)
                              (
                                name: sections[span.sectionId]?.name ?? 'Song',
                                startBar: span.startBar,
                                bars: span.bars,
                              ),
                          ],
                          onApply: (flat) {
                            final now = _current(_working, track);
                            final edited = now.copyWith(editedNotes: flat);
                            unawaited(_reRender(_withTracks([edited])));
                          },
                        ),
                      );
                    },
                  ),
                if (current != null)
                  SectionCard(section: current, queued: state.queuedId != null),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(MonoPulseSpacing.sm),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Divider(),
                // Three equal columns that never move: Play/Stop, Loop, Quantize.
                Row(
                  key: const ValueKey('launchpad-transport'),
                  children: [
                    Expanded(
                      child:
                          state.playingId == null &&
                              state.queuedId == null &&
                              !metro.isPlaying
                          ? FilledButton.icon(
                              style: _transportStyle,
                              onPressed: disabled
                                  ? null
                                  : () => launch(firstId),
                              icon: const Icon(Icons.play_arrow),
                              label: const Text('Play'),
                            )
                          : Tooltip(
                              message: 'Hold to stop at the next bar',
                              child: FilledButton.icon(
                                style: _transportStyle,
                                // Tap stops everything (click + backing); hold
                                // stops the backing at the next bar and leaves
                                // the click running.
                                onPressed: () {
                                  unawaited(transport.stop());
                                  ref.read(metronomeProvider.notifier).stop();
                                },
                                onLongPress: () =>
                                    unawaited(transport.stop(atBar: true)),
                                icon: const Icon(Icons.stop),
                                label: const Text('Stop'),
                              ),
                            ),
                    ),
                    const SizedBox(width: MonoPulseSpacing.sm),
                    Expanded(
                      child: _TransportChoice(
                        title: 'Mode',
                        value: state.mode.label,
                        tooltip: 'Once, Loop, or play on through the song',
                        onPressed: () => transport.setMode(state.mode.next),
                      ),
                    ),
                    const SizedBox(width: MonoPulseSpacing.sm),
                    Expanded(
                      child: _TransportChoice(
                        title: 'Quantize',
                        value: state.quantize.label,
                        tooltip: 'Block waits for the playing section to end',
                        onPressed: () =>
                            transport.setQuantize(state.quantize.next),
                      ),
                    ),
                  ],
                ),
                if (kDebugMode || _kSyncTest)
                  CustomButton(
                    onPressed: state.rendering
                        ? null
                        : () {
                            unawaited(_startSyncCapture());
                            unawaited(transport.launchDiagnostic());
                          },
                    label: 'Sync test',
                    variant: ButtonVariant.outline,
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// flutter build ... --dart-define=SYNC_TEST=true shows the diagnostic in release.
const _kSyncTest = bool.fromEnvironment('SYNC_TEST');

/// Android sync test: the engine records its exact mixed PCM to
/// <externalFilesDir>/sync_capture.wav (adb pull, then scripts/measure_sync.py).
Future<void> _startSyncCapture() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await const MethodChannel('com.flowgroove/metronome')
        .invokeMethod<String>('syncCaptureStart', {'seconds': 130});
  } on Object {
    // Diagnostic only.
  }
}

/// A two-line cycling button: small title over the current value.
class _TransportChoice extends StatelessWidget {
  const _TransportChoice({
    required this.title,
    required this.value,
    required this.tooltip,
    required this.onPressed,
  });

  final String title;
  final String value;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip,
    child: OutlinedButton(
      style: _transportStyle,
      onPressed: onPressed,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: MonoPulseTypography.labelSmall),
          Text(value, style: MonoPulseTypography.bodyLarge),
        ],
      ),
    ),
  );
}

final _transportStyle = ButtonStyle(
  minimumSize: WidgetStateProperty.all(const Size.fromHeight(52)),
  padding: WidgetStateProperty.all(
    const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.sm),
  ),
);

int? _songBars(MidiSongData? song, int beatsPerBar) {
  if (song == null) return null;
  var endTick = 0;
  for (final track in song.tracks) {
    for (final note in track.notes) {
      if (note.tick >= 0 && note.dur > 0) {
        endTick = math.max(endTick, note.tick + note.dur);
      }
    }
  }
  return (endTick / song.ppq / beatsPerBar).ceil();
}

/// Edit / add / hide for the MIDI song under the launchpad.
class _MidiMenu extends ConsumerWidget {
  const _MidiMenu({required this.entry});

  final SongLabEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bandId = entry.bandId;
    return PopupMenuButton<String>(
      key: const ValueKey('midi-menu'),
      tooltip: 'MIDI',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        switch (value) {
          case 'edit':
            unawaited(
              showAppSheet<void>(
                context: context,
                builder: (_) => ArrangementSheet(entry: entry, bandId: bandId),
              ),
            );
          case 'add':
            unawaited(
              pickAndImportMidi(
                context,
                ref,
                songId: entry.songId,
                bandId: bandId,
              ),
            );
          case 'hide':
            ref.read(midiHiddenProvider.notifier).hide(entry.id);
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'edit', child: Text('Edit arrangement')),
        if (canImportMidi(ref, bandId))
          const PopupMenuItem(value: 'add', child: Text('Add MIDI file')),
        const PopupMenuItem(value: 'hide', child: Text('Hide MIDI')),
      ],
    );
  }
}

/// What the launchpad reads from the metronome. Watching the whole state
/// rebuilt every pad and rescanned every note on each click tick. Kept at the
/// end of the file: design specs anchor to line numbers above.
final _launchpadMetro = Provider(
  (ref) => ref.watch(
    metronomeProvider.select(
      (m) => (
        beatsPerMeasure: m.beatsPerMeasure,
        bpm: m.bpm,
        isPlaying: m.isPlaying,
      ),
    ),
  ),
);

/// Only what changes the rendered audio; mute/volume edits must not re-render.
String _renderKey(SongLabEntry e) {
  final m = e.midiSong;
  if (m == null) return e.id;
  return [
    e.id,
    m.fileUrl,
    m.startBar,
    m.useFileTempo,
    m.sectionMap.map((s) => '${s.sectionId}.${s.startBar}.${s.bars}').join(),
    for (final t in m.tracks)
      if (t.roleOverride != null ||
          t.programOverride != null ||
          t.editedNotes != null)
        '${t.index}.${t.channel}.${t.roleOverride?.name}.${t.programOverride}'
            '.${t.editedNotes == null ? '' : Object.hashAll(t.editedNotes!)}',
  ].join('|');
}

/// [track] as [entry] has it now, for an edit that started a while ago.
MidiTrackMeta _current(SongLabEntry entry, MidiTrackMeta track) =>
    entry.midiSong!.tracks
        .where((t) => t.index == track.index && t.channel == track.channel)
        .firstOrNull ??
    track;

/// Host's live-session bar above the pads: Go live, or LIVE + QR + End.
/// Going live with no song loaded starts a jam: tempo, beat and roster.
class LiveHostBar extends ConsumerWidget {
  const LiveHostBar({super.key, this.hasBacking = true});

  final bool hasBacking;

  Future<void> _goLive(BuildContext context, WidgetRef ref) async {
    final metronome = ref.read(metronomeProvider);
    final song = metronome.activeSong;
    final loadedSetlist = metronome.loadedSetlist;
    final notifier = ref.read(liveHostControllerProvider.notifier);
    try {
      final id = await notifier.start(
        song == null
            ? liveJamSong(metronome)
            : liveSongFrom(
                song,
                metronome,
                hasBacking ? ref.read(backingTransportProvider).spans : [],
              ),
        setlist: loadedSetlist == null
            ? null
            : LiveSetlist(
                title: loadedSetlist.name,
                items: [
                  for (final item in metronome.loadedSetlistSongs)
                    LiveSetlistItem(title: item.title, artist: item.artist),
                ],
                index: metronome.currentSetlistIndex,
              ),
        event: loadedSetlist == null
            ? null
            : (
                bandId: loadedSetlist.bandId.isEmpty
                    ? null
                    : loadedSetlist.bandId,
                ownerUid: loadedSetlist.bandId.isEmpty
                    ? loadedSetlist.ownerUid
                    : null,
                setlistId: loadedSetlist.id,
              ),
        // A band song played on its own, or a jam started in a band's
        // context, has no event to link: tag the session with its band so
        // band mates see it in "Live now".
        bandId: loadedSetlist == null
            ? song?.bandId ?? metronome.sourceBandId
            : null,
      );
      if (!context.mounted) return;
      await showLiveShareSheet(context, sessionId: id, onStop: notifier.end);
    } catch (e, stack) {
      if (context.mounted) {
        showAppSnackBar(
          context,
          userMessage(e, what: 'Could not go live.', stackTrace: stack),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = ref.watch(liveHostControllerProvider);
    final metronome = ref.watch(
      metronomeProvider.select(
        (s) => (
          hasSetlist: s.loadedSetlist != null,
          previous: s.canGoToPreviousSetlistSong,
          next: s.canGoToNextSetlistSong,
        ),
      ),
    );
    final notifier = ref.read(metronomeProvider.notifier);
    // One row height in both states (S1): the end-aligned button is always
    // there and sets it; a fixed height clipped the button's label.
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: MonoPulseSpacing.massive),
      child: Row(
        children: [
          if (id != null) ...[
            const AppBadge.solid(
              label: 'LIVE',
              color: MonoPulseColors.accentOrange,
              labelColor: MonoPulseColors.charcoal,
            ),
            const SizedBox(width: MonoPulseSpacing.sm),
            // The label gives way first when the row is short of room.
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                heightFactor: 1,
                child: CustomButton(
                  label: 'Live link',
                  icon: Icons.qr_code,
                  variant: ButtonVariant.text,
                  size: ButtonSize.small,
                  onPressed: () => showLiveShareSheet(
                    context,
                    sessionId: id,
                    onStop: ref.read(liveHostControllerProvider.notifier).end,
                  ),
                ),
              ),
            ),
          ] else
            const Spacer(),
          if (id != null && metronome.hasSetlist) ...[
            IconButton(
              tooltip: 'Previous song',
              icon: const Icon(Icons.skip_previous),
              onPressed: metronome.previous
                  ? notifier.previousSetlistSong
                  : null,
            ),
            IconButton(
              tooltip: 'Next song',
              icon: const Icon(Icons.skip_next),
              onPressed: metronome.next ? notifier.nextSetlistSong : null,
            ),
          ],
          CustomButton(
            label: id == null ? 'Go live' : 'End',
            icon: id == null ? Icons.podcasts : null,
            variant: ButtonVariant.text,
            onPressed: id == null
                ? () => _goLive(context, ref)
                : ref.read(liveHostControllerProvider.notifier).end,
          ),
        ],
      ),
    );
  }
}

const _noFile = 'Unable to load MIDI backing';
