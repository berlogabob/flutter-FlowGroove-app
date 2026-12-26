part of '../practice_regions_screen.dart';

/// The song map: overview, zoom wave and pads.
extension _Pads on _PracticeRegionsScreenState {
  Widget _pads({
    required bool editing,
    required int position,
    required bool playing,
    required bool stackPadHeader,
    required Widget? banner,
    required SongMapTempoBanner? tempoBanner,
    Widget? emptyContent,
  }) {
    final regions = _entry.regions;
    final candidate = _canEdit ? _mapCandidate : null;
    final preview = candidate != null && regions.isEmpty;
    final mapRegions = preview ? candidate.regions : regions;
    final grid = _entry.grid;
    final mapGrid = preview ? candidate.grid : grid;
    final duration = _durationMs > 0
        ? _durationMs
        : mapRegions.lastOrNull?.endMs ?? 0;
    final previous = _songMap;
    if (previous == null ||
        previous.regions != mapRegions ||
        previous.grid != mapGrid ||
        previous.durationMs != duration ||
        previous.includeSkipped != editing) {
      final view = SongMapView(
        regions: mapRegions,
        grid: mapGrid,
        durationMs: duration,
        includeSkipped: editing,
      );
      if (previous != null) {
        view.restoreZoom(previous);
        previous.dispose();
      }
      _songMap = view;
    }
    final view = _songMap!;
    if (emptyContent == null &&
        view.sections.isNotEmpty &&
        _loaded &&
        !_busy &&
        _durationMs > 0 &&
        !_audio.zoomAsked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _audio.zoomAsked || _songMap != view) return;
        _audio.zoomAsked = true;
        unawaited(_ensurePcm());
      });
    }
    final queuedId = _sync
        ? ref.watch(backingTransportProvider.select((t) => t.queuedId))
        : null;
    final selection = _selection;
    final canEditMap =
        candidate == null && editing && grid != null && _durationMs > 0;
    final canChop =
        _canEdit &&
        candidate == null &&
        _loaded &&
        _durationMs > 0 &&
        grid != null &&
        grid.barMs.isFinite &&
        grid.barMs >= 1 &&
        grid.beatsPerBar > 0;
    final candidateCuts = {...?candidate?.boundaries, ?_songMapCutMs};
    final boundaries = {
      if (editing && candidate == null)
        for (var i = 0; i + 1 < regions.length; i++)
          if (regions[i].endMs == regions[i + 1].startMs) regions[i].endMs: i,
    };
    final boundary = boundaries.containsKey(_songMapBoundaryMs)
        ? _songMapBoundaryMs
        : null;

    int snap(int ms) => view.level == SongMapZoom.part
        ? view.snapMs(ms)
        : grid!.snap(ms, durationMs: duration);

    void saveEdit(List<AudioRegion> updated, {int? selectedBoundary}) {
      if (identical(updated, regions)) return;
      _songMapBoundaryMs = selectedBoundary;
      unawaited(_changeRegions(updated));
    }

    return ListenableBuilder(
      listenable: view,
      builder: (context, _) {
        final children = view.children();
        final atSong = view.level == SongMapZoom.song;
        final overviewSelection = view.overviewSelection;
        final selectedSections = {?overviewSelection};
        int? editedSection;
        for (var i = 0; i < view.sections.length; i++) {
          final (start, end) = view.sectionRange(i);
          if (overviewSelection == null &&
              selection != null &&
              start <= selection.$2 &&
              end >= selection.$1) {
            selectedSections.add(i);
          }
          final focus = _focus;
          if (editing && focus != null && start <= focus && focus <= end) {
            editedSection = i;
          }
        }
        final positionSection = view.sections.indexWhere(
          (r) => r.startMs <= position && position < r.endMs,
        );
        final cursorSection = positionSection < 0 ? null : positionSection;
        final focusSection =
            editedSection ??
            overviewSelection ??
            (playing ? cursorSection : null) ??
            selectedSections.firstOrNull ??
            cursorSection;
        Widget overview([double waveHeight = SongMapTimeline.waveformHeight]) =>
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MonoPulseSpacing.sm,
              ),
              child: SongMapOverview(
                waveHeight: waveHeight,
                entry: _entry,
                view: view,
                positionMs: position,
                playing: playing,
                selectedIndices: selectedSections,
                focusSection: focusSection,
                candidateBoundariesMs: candidateCuts,
                preview: preview,
                onSectionHold: _canEdit && !preview ? _renameSection : null,
                onSectionTap: (i) {
                  _update(() => view.overviewSelection = i);
                },
                onSeek: _loaded && _durationMs > 0
                    ? (ms) => unawaited(_seekTimeline(ms))
                    : null,
                noteTicks: CustomPaint(
                  key: const ValueKey('note-ticks'),
                  painter: _NoteTicksPainter(
                    markers: entryNotes(_entry),
                    viewStart: 0,
                    viewEnd: duration,
                  ),
                ),
              ),
            );
        if (emptyContent != null) {
          return Column(
            children: [
              overview(),
              Expanded(child: emptyContent),
            ],
          );
        }
        final selected = <int>{};
        if (selection != null) {
          for (var i = 0; i < children.length; i++) {
            final (start, end) = view.regionRange(i);
            if (start <= selection.$2 && end >= selection.$1) selected.add(i);
          }
        }
        final active = playing
            ? children.indexWhere(
                (r) => r.startMs <= position && position < r.endMs,
              )
            : -1;
        final queued =
            selection != null &&
            (_sync
                ? queuedId == _syncTarget
                : _pendingLoop ==
                      loopSpan(regions, selection, preRollMs: _preRollMs));

        void selectRange((int, int) range) {
          _selectRegions((
            view.regionRange(range.$1).$1,
            view.regionRange(range.$2).$2,
          ));
        }

        final pads = SongMapPads(
          key: ValueKey((view, view.sectionIndex, view.partIndex)),
          view: view,
          stackHeader: stackPadHeader,
          reviewCount: _mapCandidate == null
              ? null
              : _mapCandidate!.boundaries.length + 1,
          onDiscard: _busy || _analyzing ? null : _discardCandidate,
          onDone: _analyzing || _busy ? null : _useCandidate,
          showChop: _canEdit,
          chopLit: _songMapCutMs != null,
          onChop: canChop
              ? (remove) => _chop(view, grid, position, remove, selected)
              : null,
          selectedIndices: selected,
          playingIndex: active < 0 ? null : active,
          queuedIndex: queued ? selected.firstOrNull : null,
          progress: active < 0
              ? 0
              : (position - children[active].startMs) /
                    children[active].lengthMs,
          onRange: editing || preview ? null : selectRange,
          onHold: preview
              ? null
              : (i) {
                  final (start, end) = view.regionRange(i);
                  if (_canEdit) {
                    if (atSong) {
                      unawaited(_renameSection(children[i].id));
                    } else {
                      unawaited(_rename(children[i].id));
                    }
                  } else if (!editing && selection != null) {
                    _selectRegions((
                      math.min(start, selection.$1),
                      math.max(end, selection.$2),
                    ));
                  }
                },
          onSelect: (i) {
            if (preview) {
              _update(() => view.overviewSelection = view.sectionIndex ?? i);
              unawaited(_seekTimeline(children[i].startMs));
              return;
            }
            final range = view.regionRange(i);
            if (editing && (!atSong || regions[range.$1].section == null)) {
              _update(() => _focus = range.$1);
              unawaited(_editSlice(range.$1));
            } else {
              _selectRegions(selection == range ? null : range);
            }
          },
        );
        Widget timeline(double waveformHeight) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.sm),
          child: SongMapTimeline(
            key: const ValueKey('song-map-zoom'),
            waveHeight: waveformHeight,
            view: view,
            focusSection: focusSection,
            peaks: _entry.peaks,
            pcm: _audio.samples,
            positionMs: position,
            playing: playing,
            candidateBoundariesMs: candidateCuts,
            preview: preview,
            cutLabel: _songMapCutMs == null || grid == null
                ? null
                : (_songMapCutMs!, 'bar ${_barNumber(grid, _songMapCutMs!)}'),
            selectedIndices: atSong ? const {} : selected,
            boundariesMs: editing ? boundaries.keys.toSet() : null,
            selectedBoundaryMs: boundary,
            editableBoundaries: boundaries,
            onFineTune: _fineTune,
            onBoundaryTap: canEditMap
                ? (ms) => _update(() => _songMapBoundaryMs = ms)
                : null,
            onBoundaryDrag: !editing || candidate != null
                ? null
                : (drag) {
                    final (from, to) = drag;
                    final index = boundaries[from];
                    if (index == null) return;
                    final cut = grid == null ? _snapped(to) : snap(to);
                    final updated =
                        grid == null || view.level == SongMapZoom.part
                        ? moveBoundary(regions, index, cut)
                        : song_map_edit.moveBoundary(
                            regions,
                            index,
                            cut,
                            grid: grid,
                          );
                    saveEdit(updated, selectedBoundary: cut);
                  },
          ),
        );
        return Column(
          children: [
            if (candidate == null) ...[
              ?banner,
              ?tempoBanner,
            ] else ...[
              ?tempoBanner,
              ?banner,
            ],
            Expanded(
              child: LayoutBuilder(
                key: ValueKey((
                  view.sectionIndex,
                  view.partIndex,
                  banner != null || tempoBanner != null,
                  candidate != null,
                )),
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final rows =
                      mapRegions.length > SongMapPads.columnsForWidth(width)
                      ? 2
                      : 1;
                  final fullHeight =
                      _mapHeightForPads(
                        width,
                        rows,
                        stackHeader: stackPadHeader,
                      ) +
                      SongMapTimeline.zoomHeight +
                      (view.level == SongMapZoom.part
                          ? MonoPulseSpacing.xxxl
                          : 0);
                  const normalWaveHeight = SongMapTimeline.waveformHeight;
                  final deficit = math.max<double>(
                    0,
                    fullHeight - constraints.maxHeight,
                  );
                  // Compress the overview first to keep the editable waveform tall.
                  final overviewReduction = math.min(
                    deficit,
                    normalWaveHeight -
                        _PracticeRegionsScreenState._minMapWaveformHeight,
                  );
                  final zoomHeight = math.max(
                    _PracticeRegionsScreenState._minMapWaveformHeight,
                    normalWaveHeight - (deficit - overviewReduction),
                  );
                  return Column(
                    children: [
                      overview(normalWaveHeight - overviewReduction),
                      timeline(zoomHeight),
                      Flexible(child: pads),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  double get _zoomBudget => SongMapTimeline.zoomHeight + MonoPulseSpacing.xxxl;

  double _mapHeightForPads(
    double width,
    int rows, {
    required bool stackHeader,
  }) =>
      SongMapOverview.height +
      (_entry.peaks.isEmpty ? 84 : 0) +
      SongMapPads.heightForRows(
        rows,
        width,
        stackHeader: stackHeader,
        review: _mapCandidate != null,
      );
}
