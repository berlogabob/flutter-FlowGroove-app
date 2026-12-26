import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/audio_region.dart';
import '../models/metronome_session.dart';
import '../models/midi_pattern.dart';
import '../models/section.dart';
import '../models/section_span.dart';
import '../models/song.dart';
import '../models/song_lab.dart';
import '../models/time_signature.dart';
import '../providers/data/backing_transport_provider.dart';
import '../providers/data/data_providers.dart';
import '../providers/data/metronome_provider.dart';
import '../providers/permissions_provider.dart';
import '../providers/practice_stats_provider.dart';
import '../repositories/firestore_timeout.dart';
import '../repositories/metronome_session_repository.dart';
import '../services/audio/audio_analysis.dart';
import '../services/audio/audio_markers.dart';
import '../services/audio/audio_note_edit.dart';
import '../services/audio/m4a_muxer.dart';
import '../services/audio/mp3_encoder.dart';
import '../services/audio/song_peaks.dart';
import '../services/audio/song_structure.dart' show SongStructure;
import '../theme/mono_pulse_theme.dart';
import '../utils/play_mode.dart';
import '../utils/snackbar.dart';
import '../utils/user_message.dart';
import '../widgets/app_sheet.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/stable_slot_text.dart';
import 'practice_regions/auto_slice_sheet.dart';
import 'practice_regions/entry_saver.dart';
import 'practice_regions/grid_editor_dialog.dart';
import 'practice_regions/recording_audio.dart';
import 'practice_regions/region_name_sheet.dart';
import 'practice_regions/session_clock.dart';
import 'practice_regions/slice_edit_sheet.dart';
import 'practice_regions/song_map/song_map_edit.dart' as song_map_edit;
import 'practice_regions/song_map/song_map_letters.dart';
import 'practice_regions/song_map/song_map_names.dart';
import 'practice_regions/song_map/song_map_pads.dart';
import 'practice_regions/song_map/song_map_tempo_banner.dart';
import 'practice_regions/song_map/song_map_tempo_row.dart';
import 'practice_regions/song_map/song_map_tempo_sheet.dart';
import 'practice_regions/song_map/song_map_timeline.dart';
import 'practice_regions/song_map/song_map_transport.dart';
import 'practice_regions/song_map/song_map_view.dart';
import 'practice_setup_wizard.dart';

part 'practice_regions/click_sync.dart';
part 'practice_regions/file_actions.dart';
part 'practice_regions/fine_tune_sheet.dart';
part 'practice_regions/loop_playback.dart';
part 'practice_regions/notes_panel.dart';
part 'practice_regions/pads.dart';
part 'practice_regions/region_editing.dart';

({AudioGrid? grid, SongStructure? structure, List<int> cuts})
_analyseSongRequest((Int16List, int, double?, AudioGrid?, int) request) {
  final (pcm, durationMs, hintBpm, existingGrid, songSections) = request;
  final detected = estimateGrid(pcm, 22050, hintBpm: hintBpm);
  // One tempo where the song holds one; its own bars where it does not (a
  // band recorded without a click is off any one tempo within a few bars).
  // The click then follows those bars: see [gridOfSong].
  final grid = detected == null
      ? existingGrid
      : gridOfSong(pcm, detected, durationMs, hintBpm);
  final structure = grid == null ? null : analyseStructureRequest((pcm, grid));
  if (structure != null) return (grid: grid, structure: structure, cuts: []);
  final changes = sectionCuts(pcm, 22050, grid: grid);
  final cuts = topSectionCuts(
    changes,
    suggestedSectionCuts(changes, songSections: songSections),
  );
  return (grid: grid, structure: null, cuts: cuts);
}

/// Named regions keep practice loops attached to the original recording.
class PracticeRegionsScreen extends ConsumerStatefulWidget {
  const PracticeRegionsScreen({
    required this.entry,
    this.bandId,
    @visibleForTesting this.player,
    super.key,
  });

  final SongLabEntry entry;
  final String? bandId;

  /// Loops played for less than this are taps and previews, not practice,
  /// and stay out of the practice log.
  @visibleForTesting
  static int minLoggedMs = 10000;

  @visibleForTesting
  static bool autoOpenSetup = true;

  /// Decoder for the zoom, analysis, fine-tuning, and click & drums mode.
  @visibleForTesting
  static Future<Int16List?> Function(
    Uint8List bytes, {
    required int sampleRate,
    required int durationMs,
  })
  decodePcm = decodeSongPcm;

  /// Cuts a loop to a WAV file. Null where the platform cannot.
  @visibleForTesting
  static Future<String?> Function(String path, int startMs, int endMs) cutLoop =
      loopWav;

  /// Allows widget tests to supply a player without native audio.
  final AudioPlayer? player;

  @override
  ConsumerState<PracticeRegionsScreen> createState() =>
      _PracticeRegionsScreenState();
}

class _PracticeRegionsScreenState extends ConsumerState<PracticeRegionsScreen> {
  late SongLabEntry _entry;
  String? _sessionSongTitle;
  late final TextEditingController _title;

  /// Saves the title whenever the field loses focus (tap outside, back).
  final _titleFocus = FocusNode();
  bool _busy = false;
  late final AudioPlayer _player;
  final _subs = <StreamSubscription<dynamic>>[];
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _playing = false;
  bool _loaded = false;
  bool _editing = false;
  bool? _notesExpanded;
  bool _editingTitle = false;
  bool _setupOpen = false;
  bool _showAnalyzePrompt = false;
  bool _analyzing = false;
  bool _candidateExitOpen = false;
  ({AudioGrid? grid, List<AudioRegion> regions, Set<int> boundaries})?
  _mapCandidate;

  /// The detector's tempo for [_mapCandidate]: the Tempo row's options come
  /// from it, whatever grid tempo is chosen since.
  double? _detectedBpm;

  /// The slice opened for editing in Shift mode.
  int? _focus;

  late bool _snap;
  double _speed = 1;
  late SharedPreferences _tempoPrefs;
  bool? _stretchTempo;
  int _preRoll = 0;
  bool? _loopEnabled;
  (int, int)? _selection;
  int _clipStart = 0;
  int? _clipEnd;
  // Keep the pad and lane on the outgoing clip during the source swap.
  bool? _playingBeforeClipChange;
  bool get _changingClip => _playingBeforeClipChange != null;
  set _changingClip(bool changing) {
    _playingBeforeClipChange = changing ? _player.playing : null;
  }

  late final _audio = RecordingAudio(
    url: () => mounted ? _url : null,
    fetcher: () => ref.read(audioBytesFetcherProvider),
    durationMs: () => _durationMs,
    decode: PracticeRegionsScreen.decodePcm,
    onSamples: () => setState(() {}),
  );

  // Whether the player is on a loop WAV cut from the cached song file.
  bool _onLoopWav = false;

  /// The last switch failed part way: the player may hold anything, so the
  /// next pad, or Play, loads the loop again.
  bool _loopBroken = false;
  // A loop waiting for the current pass to end (see _queueLoop).
  (int, int)? _pendingLoop;
  Future<void> _loopUpdate = Future<void>.value();
  int _idCounter = 0;
  Timer? _auditionTimer;

  /// Seam loop (fine-tune): clip-relative (head, tail); past the head of
  /// each pass playback jumps to the tail, so only the join repeats.
  (int, int)? _seam;
  static const _seamMs = 1500;

  /// One level of undo for region edits (they save immediately).
  List<AudioRegion>? _undoRegions;
  SongMapView? _songMap;
  int? _songMapBoundaryMs;
  int? _songMapCutMs;

  // Practice log: one session per loop selection, written when it changes or
  // the screen closes. Captured in initState because ref is gone by dispose.
  late final MetronomeSessionRepository _sessions;

  /// Also saves a title still pending at close (keyboard hidden with Back
  /// keeps the field focused, so focus loss never saved it). ref is gone by
  /// dispose.
  late final EntrySaver _saver;
  late final bool _editableAtOpen;
  late final bool _logSessions;
  final _clock = SessionClock();

  // Click & drums mode: the song plays as a backing stem inside the click
  // engine (sample-locked, 100% speed) instead of through just_audio.
  bool _sync = false;
  bool _withDrums = true;
  bool _preparingSync = false;
  late final MetronomeNotifier _metronome;

  int get _durationMs => _duration.inMilliseconds;

  String get _tempoPreferenceKey {
    final songId = _entry.songId;
    return songId.isEmpty || songId == '_inbox'
        ? 'practice_tempo_stretch_entry_${_entry.id}'
        : 'practice_tempo_stretch_song_${widget.bandId ?? ''}_$songId';
  }

  double? get _measuredBpm => (_mapCandidate?.grid ?? _entry.grid)?.bpm;
  double get _stretchFactor =>
      _stretchTempo == true ? songMapStretchFactor(_measuredBpm) : 1;
  bool get _stretched => _stretchFactor != 1;
  bool _tempoKeyChosen = false;

  /// Under a bar (or 2 s without a grid): usually a stray tap or count-in.
  bool _isShort(AudioRegion region) =>
      !region.skip && region.lengthMs < (_entry.grid?.barMs ?? 2000);
  int get _positionMs => _clipStart + _position.inMilliseconds;
  int get _preRollMs => _entry.grid == null
      ? _preRoll * 1000
      : (_preRoll * _entry.grid!.barMs).round();

  bool get _canEdit =>
      !ref.read(isDemoUserProvider) &&
      (widget.bandId == null || ref.read(canEditBandProvider(widget.bandId!)));

  @override
  void initState() {
    super.initState();
    _entry = widget.entry;
    _title = TextEditingController(text: _entry.title ?? '');
    _titleFocus.addListener(() {
      if (!_titleFocus.hasFocus && mounted) {
        setState(() => _editingTitle = false);
        unawaited(_saveTitle());
      }
    });
    _snap = _entry.grid != null;
    _player = widget.player ?? AudioPlayer();
    _sessions = ref.read(metronomeSessionRepositoryProvider);
    _saver = EntrySaver(
      ref.read(labRepositoryProvider),
      _entry,
      bandId: widget.bandId,
    );
    _editableAtOpen = _canEdit;
    _logSessions = !ref.read(isDemoUserProvider);
    _metronome = ref.read(metronomeProvider.notifier);
    unawaited(_load());
    unawaited(_backfillPeaks());
  }

  /// RMS bars at a usable resolution. Parts, splits and shrinks slice the
  /// parent's bars (a ninth of a long file is ~20 bars), so few bars also
  /// means re-derive.
  bool get _peaksFine => _entry.peaksRms && _entry.peaks.length >= 100;

  @override
  void dispose() {
    _songMap?.dispose();
    _auditionTimer?.cancel();
    _flushSession();
    if (_sync)
      _metronome
        ..stop()
        ..clearSongGridBpm();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    // A dispose racing a load can throw inside just_audio; nothing to recover.
    unawaited(_player.dispose().catchError((Object _) {}));
    if (_editableAtOpen) _saver.saveTitleAtClose(_entry, _title.text.trim());
    _title.dispose();
    _titleFocus.dispose();
    super.dispose();
  }

  void _update(VoidCallback change) => setState(change);

  Future<void> _save(
    SongLabEntry updated, {
    bool requireSuccess = false,
  }) async {
    if (!mounted || !_canEdit) {
      if (requireSuccess) throw StateError('Recording is no longer editable');
      return;
    }
    if (!requireSuccess) setState(() => _entry = updated);
    try {
      await _saver.save(updated, confirmed: requireSuccess);
      if (requireSuccess && mounted) {
        setState(() {
          if (_url != updated.attachmentIds.firstOrNull) _mapCandidate = null;
          _entry = updated;
          _selection = null;
          _focus = null;
          _undoRegions = null;
          _songMapCutMs = null;
        });
      }
    } catch (e, stack) {
      if (requireSuccess) rethrow;
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(e, what: "Couldn't save.", stackTrace: stack),
          error: true,
        );
      }
    }
  }

  Song? _song() {
    if (_entry.songId.isEmpty || _entry.songId == '_inbox') return null;
    final songs = ref
        .read(
          widget.bandId == null
              ? songsProvider
              : bandSongsProvider(widget.bandId!),
        )
        .value;
    return songs?.where((s) => s.id == _entry.songId).firstOrNull;
  }

  /// The song page's BPM, which picks the detected tempo's octave.
  double? _songBpm() {
    final song = _song();
    return (song?.ourBPM ?? song?.originalBPM)?.toDouble();
  }

  Future<File?> _cachedFile() => _audio.cachedFile();
  Future<Uint8List> _readAudioBytes() => _audio.readBytes();
  Future<Int16List?> _ensurePcm() => _audio.ensureSamples();

  String _time(int ms) => formatTimestamp(ms, padMinutes: false);
  String _preciseTime(int ms) =>
      '${formatTimestamp(ms)}.${(ms % 1000).toString().padLeft(3, '0')}';

  bool get _canAnalyze => _loaded && _durationMs > 0 && !_analyzing;

  Future<void> _analyze() async {
    if (!_canEdit || !_canAnalyze || _busy) return;
    final url = _url;
    final duration = _durationMs;
    setState(() {
      _showAnalyzePrompt = false;
      _analyzing = true;
    });
    try {
      final pcm = await _ensurePcm();
      if (!mounted || !_canEdit || _url != url) return;
      if (pcm == null || pcm.isEmpty) throw StateError('Missing audio');
      final result = await compute(_analyseSongRequest, (
        pcm,
        duration,
        _songBpm(),
        _entry.grid,
        _song()?.sections.length ?? 0,
      ));
      if (!mounted || !_canEdit || _url != url) return;
      final (:grid, :structure, :cuts) = result;
      if (grid == null && cuts.isEmpty) throw StateError('Missing structure');
      String newId() =>
          '${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}';
      final regions = structure == null
          ? regionsFromCuts(cuts, durationMs: duration, newId: newId)
          : regionsFromStructure(structure, newId: newId);
      final boundaries = structure == null
          ? regions.skip(1).map((region) => region.startMs).toSet()
          : structure.sections
                .skip(1)
                .map((section) => section.startMs)
                .toSet();
      while (_songMap != null && _songMap!.level != SongMapZoom.song) {
        _songMap!.zoomOut();
      }
      setState(() {
        _detectedBpm = grid?.bpm;
        _mapCandidate = (grid: grid, regions: regions, boundaries: boundaries);
        _tempoKeyChosen = false;
      });
      await _followCandidate();
    } catch (_) {
      if (mounted && _url == url && _canEdit) {
        showAppSnackBar(
          context,
          'Could not analyze this song.',
          actionLabel: 'Manual setup',
          onAction: _manualSetup,
        );
      }
    } finally {
      if (mounted) setState(() => _analyzing = false);
    }
  }

  Future<void> _useCandidate() async {
    final candidate = _mapCandidate;
    if (candidate == null || !_canEdit || _busy) return;
    final oldGrid = _entry.grid;
    final oldRegions = _entry.regions;
    setState(() => _busy = true);
    try {
      await _save(
        _entry.copyWith(grid: candidate.grid, regions: candidate.regions),
        requireSuccess: true,
      );
      if (!mounted) return;
      if (_sync) await _setSync(false);
      if (!mounted) return;
      setState(() {
        _mapCandidate = null;
        _songMapBoundaryMs = null;
        _undoRegions = oldRegions;
        if (oldGrid == null && candidate.grid != null) {
          _preRoll = 0;
          _snap = true;
        }
      });
      await _applyTempoSpeed();
      await _applyLoop();
    } catch (e, stack) {
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(e, what: "Couldn't use the new map.", stackTrace: stack),
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _leaveWithCandidate(Object? result) async {
    if (_mapCandidate == null || _busy || _candidateExitOpen) return;
    _candidateExitOpen = true;
    try {
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Save the new section map?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Discard'),
            ),
            FilledButton(
              onPressed: _canEdit ? () => Navigator.pop(context, true) : null,
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (!mounted || save == null) return;
      if (save) {
        await _useCandidate();
        if (!mounted || _mapCandidate != null) return;
      }
      if (ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(result);
      }
    } finally {
      _candidateExitOpen = false;
    }
  }

  void _discardCandidate() {
    final candidate = _mapCandidate;
    setState(() {
      _showAnalyzePrompt = false;
      _mapCandidate = null;
    });
    // The click followed the candidate's grid.
    if (_sync && candidate != null && candidate.grid != _entry.grid) {
      unawaited(_setSync(false));
    }
    unawaited(_applyTempoSpeed());
  }

  /// The Tempo row's two options while a candidate awaits review.
  ({int a, int b})? get _tempoOptions => _mapCandidate?.grid == null
      ? null
      : songMapTempoOptions(_detectedBpm, _songBpm());

  /// Height the review controls reserve above the map.
  double get _reviewHeight =>
      _mapCandidate == null ? 120 : SongMapTempoRow.height;

  /// Sets only the candidate's grid (same downbeat, regions unchanged in ms).
  /// The song's own BPM is the band's live tempo and is never written here.
  Future<void> _setCandidateBpm(int bpm, {required bool listen}) async {
    final candidate = _mapCandidate;
    if (candidate == null) return;
    final old = candidate.grid;
    final withDrums = _sync && _withDrums;
    _tempoKeyChosen = true;
    setState(
      () => _mapCandidate = (
        // The key's tempo to the fraction it was found with (the keys show
        // whole numbers), and the grid as it is when that is its own tempo.
        grid: (old ?? const AudioGrid(bpm: 120)).atTempo(
          songMapTempoOf(bpm, _detectedBpm),
        ),
        regions: candidate.regions,
        boundaries: candidate.boundaries,
      ),
    );
    await _applyTempoSpeed();
    if (mounted) await _setSync(listen, withDrums: withDrums);
  }

  /// The Tempo sheet: applies to the candidate, else to the saved map's grid.
  Future<void> _openTempoSheet() async {
    final grid = _clickGrid;
    if (!_canEdit || _busy || grid == null) return;
    final result = await showSongMapTempoSheet(
      context,
      bpm: grid.bpm.round(),
      listen: _sync,
    );
    if (result == null || !mounted) return;
    if (_mapCandidate != null) {
      await _setCandidateBpm(result.bpm, listen: result.listen);
      return;
    }
    final withDrums = _sync && _withDrums;
    await _setGrid(grid.copyWith(bpm: result.bpm.toDouble()));
    if (mounted && result.listen) {
      await _setSync(true, withDrums: withDrums);
    }
  }

  Widget? _analyzeBanner() {
    final candidate = _mapCandidate;
    if (candidate != null) {
      final options = _tempoOptions;
      final selected = candidate.grid?.bpm.round();
      if (options == null) return null;
      return SongMapTempoRow(
        a: options.a,
        b: options.b,
        selected: selected,
        onChoose: (bpm) => unawaited(_setCandidateBpm(bpm, listen: true)),
        onOther: () => unawaited(_openTempoSheet()),
      );
    }
    if (!_showAnalyzePrompt && !_analyzing) return null;
    final replacing = _entry.regions.isNotEmpty;
    return MaterialBanner(
      content: Text(_analyzing ? 'Analyzing song…' : 'Analyze song'),
      actions: [
        if (!_analyzing && !replacing)
          TextButton(
            onPressed: () => setState(() {
              _showAnalyzePrompt = false;
              _editing = true;
            }),
            child: const Text('Set up sections'),
          ),
        if (!_analyzing)
          TextButton(
            onPressed: _busy
                ? null
                : () {
                    setState(() {
                      _showAnalyzePrompt = false;
                      _mapCandidate = null;
                    });
                    unawaited(_applyTempoSpeed());
                  },
            child: const Text('Dismiss'),
          ),
        FilledButton(
          onPressed: _analyzing || _busy ? null : _analyze,
          child: const Text('Analyze'),
        ),
      ],
    );
  }

  // Recover embedded markers or mark by ear if analysis couldn't make a map.
  Future<void> _manualSetup() async {
    if (!_canEdit || !_loaded || _durationMs <= 0 || _setupOpen) return;
    _setupOpen = true;
    try {
      if (_entry.regions.isNotEmpty) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => ConfirmationDialog(
            title: 'Replace ${_entry.regions.length} sections?',
            message:
                'Your current sections will be replaced when you finish setup.',
            confirmLabel: 'Replace',
          ),
        );
        if (replace != true || !mounted || !_canEdit) return;
      }
      final songs = _entry.songId.isEmpty || _entry.songId == '_inbox'
          ? null
          : ref
                .read(
                  widget.bandId == null
                      ? songsProvider
                      : bandSongsProvider(widget.bandId!),
                )
                .value;
      final song = songs?.where((song) => song.id == _entry.songId).firstOrNull;
      final result = await showPracticeSetupWizard(
        context,
        durationMs: _durationMs,
        detectGrid: () async {
          final pcm = await _ensurePcm();
          return pcm == null || pcm.isEmpty
              ? null
              : estimateGrid(pcm, 22050, hintBpm: _songBpm());
        },
        fileMarkers: () async {
          try {
            final bytes = await _readAudioBytes();
            return readAudioMarkers(bytes);
          } catch (_) {
            return <FileMarker>[];
          }
        },
        previewGrid: (grid) =>
            _audition(grid.offsetMs, preRollMs: 0, windowMs: 4000),
        findSections: (grid) async {
          final pcm = await _ensurePcm();
          return pcm == null || pcm.isEmpty
              ? const []
              : sectionCuts(pcm, 22050, grid: grid);
        },
        findStructure: (grid) async {
          final pcm = await _ensurePcm();
          return pcm == null || pcm.isEmpty
              ? null
              : compute(analyseStructureRequest, (pcm, grid));
        },
        songSectionNames: [
          for (final section in song?.sections ?? <Section>[]) section.name,
        ],
        newId: () => '${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
      );
      _auditionTimer?.cancel();
      if (!mounted || !_canEdit) return;
      await _player.pause();
      if (!mounted || result == null) return;
      await _setGrid(result.grid);
      if (!mounted) return;
      if (result.regions != null) await _changeRegions(result.regions!);
      if (!mounted) return;
      if (result.markByEar) {
        await _changeRegions(const []);
        if (mounted) {
          setState(() {
            _editing = true;
          });
        }
      }
    } finally {
      _setupOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = ref
        .watch(
          widget.bandId == null
              ? songsProvider
              : bandSongsProvider(widget.bandId!),
        )
        .value;
    final song = songs?.where((song) => song.id == _entry.songId).firstOrNull;
    if (song != null && song.title.trim().isNotEmpty) {
      _sessionSongTitle = song.title;
    }
    final canEdit =
        !_busy &&
        !ref.watch(isDemoUserProvider) &&
        (widget.bandId == null ||
            ref.watch(canEditBandProvider(widget.bandId!)));
    final regions = _entry.regions;
    final grid = _entry.grid;
    final selection = _selection;
    final syncPlaying =
        _sync && ref.watch(metronomeProvider.select((m) => m.isPlaying));
    final syncBar = _sync
        ? ref.watch(backingTransportProvider.select((t) => t.songBar))
        : 0;
    ref.listen(metronomeProvider.select((m) => m.isPlaying), (_, playing) {
      if (_sync) _clock.run(playing: playing);
    });
    final playing = _sync ? syncPlaying : _playing;
    final looping = _loopEnabled ?? (_sync || selection != null);
    final clickGrid = _clickGrid;
    final positionMs = _sync && clickGrid != null
        ? _syncGrid.msOfBar(syncBar)
        : _positionMs;
    final editing = canEdit && _editing;
    final analyzeBanner = canEdit || _mapCandidate != null
        ? _analyzeBanner()
        : null;
    final measuredBpm = _measuredBpm;
    final stretchTarget = songMapStretchTarget(measuredBpm);
    final tempoBanner =
        // A tapped tempo key already answered the tempo question.
        _loaded &&
            !_tempoKeyChosen &&
            _stretchTempo == null &&
            stretchTarget != null
        ? SongMapTempoBanner(
            measuredBpm: measuredBpm!,
            onStretch: () => _chooseTempo(true),
            onKeep: () => _chooseTempo(false),
          )
        : null;
    final displayedBpm = _stretched ? stretchTarget : measuredBpm;
    final notes = entryNotes(_entry);
    final showPads = regions.isNotEmpty || (_canEdit && _mapCandidate != null);
    final canPlay = _loaded && _durationMs > 0 && !_busy && !_preparingSync;
    final canClick = !_stretched && songLocks(ref, clickGrid) && canPlay;
    final speedPercent = (_speed * 100).round();
    // Keep room for the full parts bank name with the tempo prompt on tall screens.
    final stackPadHeader =
        tempoBanner != null && MediaQuery.sizeOf(context).height >= 640;
    final mapContent = _pads(
      editing: editing,
      position: positionMs,
      playing: _sync ? syncPlaying : _playingBeforeClipChange ?? playing,
      stackPadHeader: stackPadHeader,
      banner: analyzeBanner,
      tempoBanner: tempoBanner,
      emptyContent: showPads
          ? null
          : Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('No sections yet'),
                    if (analyzeBanner != null)
                      analyzeBanner
                    else if (canEdit)
                      FilledButton(
                        onPressed: _canAnalyze
                            ? () => setState(() => _showAnalyzePrompt = true)
                            : null,
                        child: const Text('Analyze song'),
                      ),
                    ?tempoBanner,
                  ],
                ),
              ),
            ),
    );
    final scaffold = Scaffold(
      backgroundColor: context.mp.black,
      bottomNavigationBar: SongMapTransport(
        playing: playing,
        playLabel: playing
            ? 'Pause'
            : _speed == 1
            ? 'Play'
            : 'Play $speedPercent%',
        speedPercent: speedPercent,
        loop: looping,
        countIn: _sync
            ? ref.watch(metronomeProvider.select((m) => m.countInBars)) > 0
            : _preRoll > 0,
        click: _sync && !_withDrums,
        clickAndDrums: _sync && _withDrums,
        stretched: _stretched,
        onPlay: canPlay ? () => _setPlaying(true) : null,
        onStop: canPlay ? () => _setPlaying(false) : null,
        onPlayLongPress: _playbackOptions,
        onSpeedTap: _busy ? null : _playbackOptions,
        onLoopChanged: canPlay ? _setLoopEnabled : null,
        onCountInChanged: _busy
            ? null
            : (value) {
                if (_sync) {
                  _metronome.setCountInBars(value ? 1 : 0);
                } else {
                  _setPreRoll(value ? 1 : 0);
                }
              },
        onClickChanged: canClick
            ? (value) => _setSync(value, withDrums: false)
            : null,
        onClickAndDrumsChanged: canClick ? _setSync : null,
        clickUnavailableReason: _clickUnavailableReason(clickGrid),
      ),
      appBar: AppBar(
        titleTextStyle:
            (AppBarTheme.of(context).titleTextStyle ??
                    MonoPulseTypography.headlineLarge)
                .copyWith(color: context.mp.textPrimary),
        title: canEdit
            ? _editableTitle()
            : Text(
                _entry.title ?? 'Practice regions',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        // Below the bar, not as the title field's helper: that made the field
        // taller than the toolbar and clipped the title.
        bottom: editing
            ? PreferredSize(
                preferredSize: const Size.fromHeight(20),
                child: Text(
                  'Tap a pad to edit',
                  style: MonoPulseTypography.bodySmall.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
              )
            : null,
        actions: [
          if (displayedBpm != null && displayedBpm.isFinite && displayedBpm > 0)
            GestureDetector(
              key: const ValueKey('tempo-chip'),
              behavior: HitTestBehavior.opaque,
              onTap: canEdit ? () => unawaited(_openTempoSheet()) : null,
              child: Chip(
                label: Text(
                  // Musicians count whole BPM; the grid keeps the fraction.
                  '${displayedBpm.round()} BPM',
                ),
                backgroundColor: stretchTarget != null && !_stretched
                    ? MonoPulseColors.warning5
                    : context.mp.surfaceRaised,
                visualDensity: VisualDensity.compact,
              ),
            ),
          if (editing)
            IconButton(
              tooltip: 'Undo',
              icon: const Icon(Icons.undo),
              onPressed: _undoRegions == null ? null : _undo,
            ),
          PopupMenuButton<String>(
            tooltip: 'More',
            onSelected: (value) {
              switch (value) {
                case 'edit':
                  setState(() {
                    _editing = !_editing;
                    _focus = null;
                  });
                case 'marker':
                  unawaited(_addMarker());
                case 'note':
                  unawaited(_addMarkerAtPlayhead());
                case 'shrink':
                  unawaited(_saveTrim());
                case 'split':
                  unawaited(_splitAtPlayhead());
                case 'share':
                  unawaited(_share());
                case 'share-edges':
                  unawaited(_share(withoutSkippedEdges: true));
                case 'delete':
                  unawaited(_delete());
                case 'playback':
                  unawaited(_playbackOptions());
                case 'snap':
                  setState(() => _snap = !_snap);
                case 'grid':
                  unawaited(_editGrid());
                case 'slice':
                  unawaited(_autoSlice());
                case 'analyze':
                  setState(() => _showAnalyzePrompt = true);
              }
            },
            enabled: !_busy && !_analyzing,
            itemBuilder: (_) => [
              if (canEdit)
                PopupMenuItem(
                  key: const ValueKey('shift'),
                  value: 'edit',
                  child: Tooltip(
                    message: 'Edit',
                    child: Semantics(
                      selected: editing,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Edit'),
                          if (editing) const Icon(Icons.done),
                        ],
                      ),
                    ),
                  ),
                ),
              if (editing)
                PopupMenuItem(
                  key: const ValueKey('add-marker'),
                  value: 'marker',
                  enabled: _loaded && _durationMs >= 2 * minRegionMs,
                  child: const Tooltip(
                    message: 'Add marker',
                    child: Text('Add marker'),
                  ),
                ),
              PopupMenuItem(
                value: 'share',
                enabled: _url != null,
                child: const Text('Share'),
              ),
              if (_hasSkippedEdges)
                PopupMenuItem(
                  value: 'share-edges',
                  enabled: _url != null && _durationMs > 0,
                  child: const Text('Share without skipped edges'),
                ),
              const PopupMenuItem(
                value: 'playback',
                child: Text('Speed, pre-roll, drums'),
              ),
              if (canEdit) ...[
                const PopupMenuItem(
                  key: ValueKey('add-note'),
                  value: 'note',
                  child: Tooltip(
                    message: 'Note',
                    child: Text('Add note at playhead', semanticsLabel: 'Note'),
                  ),
                ),
                PopupMenuItem(
                  value: 'shrink',
                  enabled: _url != null && _hasSkippedEdges && _durationMs > 0,
                  child: const Text('Shrink file'),
                ),
                if (_canSplit)
                  PopupMenuItem(
                    value: 'split',
                    enabled: _loaded && _durationMs > 0,
                    child: const Text('Split at playhead'),
                  ),
                if (grid != null)
                  CheckedPopupMenuItem(
                    value: 'snap',
                    checked: _snap,
                    child: const Text('Snap to bar'),
                  ),
                const PopupMenuItem(value: 'grid', child: Text('Tempo grid')),
                PopupMenuItem(
                  value: 'slice',
                  enabled: _loaded && _durationMs > 0,
                  child: const Text('Auto slice'),
                ),
                PopupMenuItem(
                  value: 'analyze',
                  enabled: _canAnalyze && _mapCandidate == null,
                  child: const Text('Analyze song'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete recording'),
                ),
              ],
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: AbsorbPointer(
          absorbing: _busy,
          child: Column(
            children: [
              if (editing &&
                  regions.any(
                    (region) => region.name.isEmpty || _isShort(region),
                  ))
                _nameChips(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final rows =
                        (_mapCandidate?.regions.length ?? regions.length) >
                            SongMapPads.columnsForWidth(width)
                        ? 2
                        : 1;
                    final padBudget = showPads
                        ? _mapHeightForPads(
                                width,
                                rows,
                                stackHeader: stackPadHeader,
                              ) +
                              (analyzeBanner == null ? 0 : _reviewHeight) +
                              (tempoBanner == null
                                  ? 0
                                  : SongMapTempoBanner.height)
                        : 0.0;
                    final available = constraints.maxHeight;
                    final zoomBudget = showPads ? _zoomBudget : 0.0;
                    final notesRoom = available - padBudget - zoomBudget;
                    final compactNotesRoom =
                        notesRoom +
                        (showPads
                            ? 2 *
                                  (SongMapTimeline.waveformHeight -
                                      _minMapWaveformHeight)
                            : 0);
                    final notesHeight = math.min(
                      MediaQuery.sizeOf(context).height * 0.3,
                      math.max(
                        notesRoom,
                        math.min(
                          available - padBudget,
                          compactNotesRoom
                              .clamp(MonoPulseSpacing.massive, 96)
                              .toDouble(),
                        ),
                      ),
                    );
                    final notesFit =
                        (notes.length + 1) * MonoPulseSpacing.massive <=
                        (rows == 1
                            ? notesHeight
                            : math.min(notesRoom, notesHeight));
                    final expanded = _notesExpanded ?? notesFit;
                    return Column(
                      children: [
                        Expanded(child: mapContent),
                        if (notes.isEmpty && notesHeight >= 48)
                          _emptyNotes(positionMs, canEdit: canEdit)
                        else if (notes.isNotEmpty && available >= 48)
                          if (!expanded || notesHeight < 48)
                            _collapsedNotes(notes.length)
                          else
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: notesHeight,
                                    ),
                                    child: _NotesPanel(
                                      markers: notes,
                                      positionMs: positionMs,
                                      durationMs: _durationMs,
                                      onSeek: _seekNote,
                                      onAdd: canEdit
                                          ? _addMarkerAtPlayhead
                                          : null,
                                      onDelete: canEdit ? _deleteMarker : null,
                                    ),
                                  ),
                                ),
                                if (_notesExpanded == true)
                                  IconButton(
                                    tooltip: 'Collapse notes',
                                    onPressed: () =>
                                        setState(() => _notesExpanded = false),
                                    icon: const Icon(Icons.expand_less),
                                  ),
                              ],
                            ),
                      ],
                    );
                  },
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  MonoPulseSpacing.lg,
                  MonoPulseSpacing.sm,
                  MonoPulseSpacing.lg,
                  0,
                ),
                child: Row(
                  children: [
                    StableSlotText(
                      _sync
                          ? 'Bar ${syncBar + 1}'
                          : '${_time(positionMs)} / ${_time(_durationMs)}',
                      sample: '${_time(_durationMs)} / ${_time(_durationMs)}',
                      alignment: Alignment.centerLeft,
                      style: MonoPulseTypography.bodySmall.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: MonoPulseSpacing.md),
                    if (!editing && regions.any((region) => region.skip))
                      Text(
                        '${regions.where((region) => region.skip).length} skipped',
                        style: MonoPulseTypography.bodySmall.copyWith(
                          color: context.mp.textSecondary,
                        ),
                      ),
                    if (selection != null && (looping || _pendingLoop != null))
                      Expanded(
                        child: Text(
                          '${_pendingLoop == null ? 'Looping' : 'Next:'} ${_loopLabel()}',
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MonoPulseTypography.bodySmall.copyWith(
                            color: MonoPulseColors.accentOrange,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return PopScope(
      canPop: _mapCandidate == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_leaveWithCandidate(result));
      },
      child: scaffold,
    );
  }

  static const _minMapWaveformHeight = MonoPulseSpacing.sm;

  Widget _editableTitle() {
    const key = ValueKey('recording-title');
    final style = MonoPulseTypography.titleLarge.copyWith(
      color: context.mp.textPrimary,
    );
    if (!_editingTitle) {
      return InkWell(
        key: key,
        onTap: () => setState(() => _editingTitle = true),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            _title.text.isEmpty ? 'Practice regions' : _title.text,
            style: style,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    }
    return TextField(
      key: key,
      autofocus: true,
      controller: _title,
      focusNode: _titleFocus,
      style: style,
      decoration: const InputDecoration(
        hintText: 'Practice regions',
        border: InputBorder.none,
        filled: false,
        contentPadding: EdgeInsets.zero,
      ),
      onSubmitted: (_) => _saveTitle(),
      onTapOutside: (_) => _titleFocus.unfocus(),
    );
  }

  Widget _collapsedNotes(int count) => ListTile(
    key: const ValueKey('recording-notes'),
    minTileHeight: MonoPulseSpacing.massive,
    title: Text('Notes · $count', style: MonoPulseTypography.titleMedium),
    trailing: const Icon(Icons.expand_more),
    onTap: () => setState(() => _notesExpanded = true),
  );

  Widget _emptyNotes(int positionMs, {required bool canEdit}) => Padding(
    key: const ValueKey('recording-notes'),
    padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.lg),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Text('Notes', style: MonoPulseTypography.titleMedium),
        if (canEdit)
          Tooltip(
            message:
                'No notes yet. Play the take and drop one where something '
                'happens — tap it later to jump straight back.',
            child: TextButton.icon(
              onPressed: _addMarkerAtPlayhead,
              icon: const Icon(Icons.add, size: 18),
              label: _NoteTimeLabel(
                positionMs: positionMs,
                durationMs: _durationMs,
              ),
            ),
          ),
      ],
    ),
  );

  bool _webWrapping = false;
  bool _webEnding = false;
}
