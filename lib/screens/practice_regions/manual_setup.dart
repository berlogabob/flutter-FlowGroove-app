part of '../practice_regions_screen.dart';

/// The setup wizard.
extension _ManualSetup on _PracticeRegionsScreenState {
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
          _update(() {
            _editing = true;
          });
        }
      }
    } finally {
      _setupOpen = false;
    }
  }
}
