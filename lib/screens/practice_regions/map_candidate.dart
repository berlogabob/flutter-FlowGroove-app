part of '../practice_regions_screen.dart';

/// The map that Analyze found, until the user takes or discards it.
extension _MapCandidate on _PracticeRegionsScreenState {
  bool get _canAnalyze => _loaded && _durationMs > 0 && !_analyzing;

  Future<void> _analyze() async {
    if (!_canEdit || !_canAnalyze || _busy) return;
    final url = _url;
    final duration = _durationMs;
    _update(() {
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
      _update(() {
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
      if (mounted) _update(() => _analyzing = false);
    }
  }

  Future<void> _useCandidate() async {
    final candidate = _mapCandidate;
    if (candidate == null || !_canEdit || _busy) return;
    final oldGrid = _entry.grid;
    final oldRegions = _entry.regions;
    _update(() {
      _busy = true;
      _mapCandidate = null;
      _selection = _focus = null;
      _songMapBoundaryMs = _songMapCutMs = null;
      _undoRegions = oldRegions;
      if (oldGrid == null && candidate.grid != null) {
        _preRoll = 0;
        _snap = true;
      }
    });
    // Not awaited: offline the answer comes only after reconnecting.
    unawaited(
      _save(_entry.copyWith(grid: candidate.grid, regions: candidate.regions)),
    );
    // The map is in use, whatever the player answers.
    try {
      if (_sync) await _setSync(false);
      await _applyTempoSpeed();
      await _applyLoop();
    } catch (e, stack) {
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(e, what: "Couldn't load the audio.", stackTrace: stack),
          error: true,
        );
      }
    } finally {
      if (mounted) _update(() => _busy = false);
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
    _update(() {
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
    _update(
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
            onPressed: () => _update(() {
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
                    _update(() {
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
}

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
