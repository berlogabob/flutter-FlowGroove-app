part of '../practice_regions_screen.dart';

/// Edits of the regions, their names and the tempo grid.
extension _RegionEditing on _PracticeRegionsScreenState {
  int _snapped(int ms) => _snap && _entry.grid != null
      ? _entry.grid!.snap(ms, durationMs: _durationMs)
      : ms.clamp(0, _durationMs);

  void _clampSelection() {
    final selection = _selection;
    if (selection == null) return;
    if (_entry.regions.isEmpty || selection.$1 >= _entry.regions.length) {
      _selection = null;
    } else {
      _selection = (
        selection.$1,
        selection.$2.clamp(0, _entry.regions.length - 1),
      );
    }
  }

  Future<void> _changeRegions(
    List<AudioRegion> edited, {
    List<AudioRegion>? undoTo,
    int? cutMs,
    (int, int)? selectionToRemap,
  }) async {
    if (!_canEdit) return;
    // The one place edited regions are committed: auto names follow badges.
    final regions = normalizeAutoSectionNames(edited);
    _update(() {
      _songMapCutMs = cutMs;
      _undoRegions = undoTo ?? _entry.regions;
      _selection = remapSelection(
        _entry.regions,
        regions,
        selectionToRemap ?? _selection,
      );
      _entry = _entry.copyWith(regions: regions);
      _clampSelection();
    });
    final loop = _applyLoop();
    if (_sync) _syncLaunch(startIfStopped: false);
    await _save(_entry);
    await loop;
  }

  Future<void> _addMarker() async {
    if (!_canEdit) return;
    final at = _snapped(_positionMs);
    final regions = splitRegions(
      _entry.regions,
      atMs: at,
      durationMs: _durationMs,
      newId: () => '${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
    );
    if (identical(regions, _entry.regions)) return;
    await _changeRegions(regions);
  }

  Future<void> _autoSlice() async {
    if (!_canEdit) return;
    final result = await showAutoSliceSheet(
      context,
      grid: _entry.grid,
      ensurePcm: _ensurePcm,
      songBpm: _songBpm,
      songSections: () => _song()?.sections.length ?? 0,
      durationMs: () => _durationMs,
      snap: () => _snap,
      time: _time,
    );
    if (!mounted || !_canEdit || result == null) return;
    if (result is AudioGrid) {
      await _setGrid(result);
    } else if (result is List<int> || result is List<AudioRegion>) {
      if (_entry.regions.isNotEmpty) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => ConfirmationDialog(
            title: 'Replace ${_entry.regions.length} regions?',
            message: 'Your current regions will be replaced.',
            confirmLabel: 'Replace',
          ),
        );
        if (replace != true || !mounted || !_canEdit) return;
      }
      await _changeRegions(
        result is List<AudioRegion>
            ? [
                for (final region in result)
                  AudioRegion(
                    id: '${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
                    name: region.name,
                    section: region.section,
                    startMs: region.startMs,
                    endMs: region.endMs,
                  ),
              ]
            : regionsFromCuts(
                result as List<int>,
                durationMs: _durationMs,
                newId: () =>
                    '${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
                keepNamesFrom: _entry.regions,
              ),
      );
    }
  }

  Future<void> _undo() async {
    final before = _undoRegions;
    if (before == null) return;
    await _changeRegions(before);
    if (mounted) _update(() => _undoRegions = null);
  }

  Future<void> _rename(String id) async {
    if (!_canEdit) return;
    final region = _entry.regions.firstWhere((region) => region.id == id);
    final name = await showRegionNameSheet(context, initialName: region.name);
    if (!mounted || !_canEdit || name == null || name.trim().isEmpty) return;
    await _changeRegions([
      for (final region in _entry.regions)
        if (region.id == id) region.copyWith(name: name.trim()) else region,
    ]);
  }

  Future<void> _renameSection(String occurrenceId) async {
    if (!_canEdit) return;
    final view = _songMap!;
    final index = view.sections.indexWhere((s) => s.id == occurrenceId);
    if (index < 0) return;
    final firstPartId = view.regions[view.sectionRange(index).$1].id;
    final groups = <String, SongMapLetter>{};
    final seen = <String>{};
    for (final (index, section) in view.sections.indexed) {
      final name = songMapGroupName(section.name);
      if (name.isNotEmpty && seen.add(name.toLowerCase())) {
        groups[name] = view.sectionLetter(index);
      }
    }
    final result = await showSectionNameSheet(
      context,
      initialName: songMapGroupName(view.sections[index].name),
      groups: groups,
    );
    if (!mounted || !_canEdit || result == null) return;

    final allSections = SongMapView(
      regions: _entry.regions,
      durationMs: _durationMs,
      includeSkipped: true,
    );
    final updated = song_map_edit.editSectionName(
      allSections,
      occurrenceId: firstPartId,
      name: result.name,
      move: result.move,
    );
    allSections.dispose();
    if (!identical(updated, _entry.regions)) await _changeRegions(updated);
  }

  Future<void> _setGrid(AudioGrid? grid) async {
    if (!_canEdit) return;
    // The loaded stem was aligned to the old grid.
    if (_sync) await _setSync(false);
    if ((_entry.grid == null) != (grid == null)) {
      _update(() {
        _preRoll = 0;
        _snap = grid != null;
      });
    }
    // Not awaited: offline the click and the sections would wait 10 seconds.
    unawaited(
      _save(
        grid == null
            ? _entry.copyWith(clearGrid: true)
            : _entry.copyWith(grid: grid),
      ),
    );
    await _applyTempoSpeed();
    await _applyLoop();
  }

  Future<void> _editGrid() async {
    if (!_canEdit) return;
    final grid = await showGridEditorDialog(
      context,
      getGrid: () => _entry.grid,
      positionMs: () => _positionMs,
      preciseTime: _preciseTime,
      onRemoveGrid: () => _setGrid(null),
    );
    if (mounted && grid != null) await _setGrid(grid);
  }

  String _name(AudioRegion region) {
    if (region.name.isNotEmpty) return region.name;
    final regions = _entry.regions;
    final index = regions.indexOf(region);
    final view = _songMap;
    if (view != null && identical(view.regions, regions)) {
      for (final (i, child) in view.children().indexed) {
        final (start, end) = view.regionRange(i);
        if (index >= start && index <= end) return songMapRegionName(child, i);
      }
    }
    return songMapRegionName(region, index);
  }

  int _barNumber(AudioGrid grid, int ms) =>
      (grid.barAt(ms) + 0.5 / grid.barMs).floor() + 1;

  void _chop(
    SongMapView view,
    AudioGrid grid,
    int position,
    bool remove,
    Set<int> selected,
  ) {
    if (!_canEdit) return;
    final regions = _entry.regions;
    final section = view.sectionIndex;
    var cut = view.level == SongMapZoom.part
        ? view.snapMs(position)
        : grid.snap(position, durationMs: view.durationMs);
    List<AudioRegion> updated;
    (int, int)? mergedRange;
    if (remove && selected.length > 1) {
      final first = selected.first;
      final last = selected.last;
      updated = song_map_edit.mergePadRange(view, first, last, grid: grid);
      mergedRange = (view.regionRange(first).$1, view.regionRange(last).$2);
    } else if (remove) {
      int? nearest;
      final count = view.children().length;
      for (var i = 0; i + 1 < count; i++) {
        final (_, end) = view.regionRange(i);
        final ms = regions[end].endMs;
        if (ms != regions[end + 1].startMs) continue;
        if (nearest == null || (ms - position).abs() < (cut - position).abs()) {
          nearest = end;
          cut = ms;
        }
      }
      if (nearest == null) return;
      updated = song_map_edit.deleteBoundary(
        regions,
        nearest,
        grid: grid,
        withinSection: section != null,
      );
    } else {
      if (section != null) {
        final span = view.sections[section];
        if (cut <= span.startMs || cut >= span.endMs) return;
      }
      updated = song_map_edit.splitAt(
        regions,
        cut,
        grid: grid,
        withinSection: section != null,
      );
    }
    if (identical(updated, regions)) return;
    // Normalised here so the Undo check below compares the committed list.
    updated = normalizeAutoSectionNames(updated);
    if (mergedRange != null) view.overviewSelection = null;
    if (!remove && section == null) {
      view.overviewSelection = view.sections.indexWhere(
        (span) => span.startMs < cut && cut < span.endMs,
      );
      if (view.overviewSelection == -1) view.overviewSelection = null;
    }
    _songMapBoundaryMs = null;
    final bar = _barNumber(grid, cut);
    final messenger = ScaffoldMessenger.of(context)..removeCurrentSnackBar();
    final notice = messenger.showSnackBar(
      SnackBar(
        content: Text(
          mergedRange != null
              ? 'Merged ${selected.length} pads'
              : '${remove ? 'Removed cut' : 'Cut'} at bar $bar',
        ),
        behavior: SnackBarBehavior.floating,
        persist: false,
        duration: const Duration(seconds: 5),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            if (mounted && identical(_entry.regions, updated)) {
              unawaited(_undo());
            }
          },
        ),
      ),
    );
    unawaited(
      _changeRegions(
        updated,
        cutMs: remove ? null : cut,
        selectionToRemap: mergedRange,
      ),
    );
    if (!remove) {
      unawaited(
        notice.closed.then((_) {
          if (mounted && identical(_entry.regions, updated)) {
            _update(() => _songMapCutMs = null);
          }
        }),
      );
    }
  }

  /// Shift + pad: the slice's start and end, rename, delete. A slice's end
  /// is the next slice's start (the map stays gapless).
  Future<void> _editSlice(int i) async {
    final regions = _entry.regions;
    final region = regions[i];
    final next = i + 1 < regions.length ? regions[i + 1] : null;
    final action = await showSliceEditSheet(
      context,
      regions: regions,
      i: i,
      name: _name,
      preciseTime: _preciseTime,
    );
    if (!mounted || !_canEdit) return;
    switch (action) {
      case 'rename':
        await _rename(region.id);
      case 'start' when i == 0:
        await _trimEdge(i, start: true);
      case 'start':
        await _fineTune(i - 1, loop: (i, i));
      case 'end' when next == null:
        await _trimEdge(i, start: false);
      case 'end':
        await _fineTune(i, loop: (i, i));
      case 'delete':
        await _changeRegions(mergeRegion(regions, i));
      case 'skip':
        await _changeRegions([
          for (final (j, r) in regions.indexed)
            j == i ? r.copyWith(skip: !r.skip) : r,
        ]);
    }
  }

  /// Start of the first slice / end of the last: splits off a skipped
  /// lead-in or tail and fine-tunes its edge. Left untouched, it is removed.
  Future<void> _trimEdge(int i, {required bool start}) async {
    final before = _entry.regions;
    final r = before[i];
    final split = splitRegions(
      before,
      atMs: start ? r.startMs + minEdgeMs : r.endMs - minEdgeMs,
      durationMs: _durationMs,
      newId: () => '${DateTime.now().microsecondsSinceEpoch}_${_idCounter++}',
    );
    if (identical(split, before)) return;
    await _changeRegions(split);
    if (!mounted) return;
    final slice = start ? i + 1 : i;
    await _fineTune(i, loop: (slice, slice));
    if (!mounted) return;
    final edge = start ? i : i + 1;
    final now = _entry.regions;
    if (edge < now.length && now[edge].endMs - now[edge].startMs <= minEdgeMs) {
      await _changeRegions(mergeRegion(now, edge), undoTo: before);
    } else {
      _update(() => _undoRegions = before);
    }
  }

  /// Shift: tap a name to give it to the first unnamed slice, in order, so a
  /// freshly chopped song gets its map in a few taps.
  Widget _nameChips() {
    final songs = _entry.songId.isEmpty || _entry.songId == '_inbox'
        ? null
        : ref
              .watch(
                widget.bandId == null
                    ? songsProvider
                    : bandSongsProvider(widget.bandId!),
              )
              .value;
    final song = songs?.where((song) => song.id == _entry.songId).firstOrNull;
    final names = {
      for (final section in song?.sections ?? <Section>[]) section.name,
      ...Section.templates,
    };
    final shortCount = _entry.regions.where(_isShort).length;
    return SizedBox(
      height: MonoPulseSpacing.massive,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: MonoPulseSpacing.lg),
        children: [
          if (shortCount > 0)
            Padding(
              padding: const EdgeInsets.only(right: MonoPulseSpacing.sm),
              child: ActionChip(
                key: const ValueKey('skip-short'),
                avatar: const Icon(Icons.warning_amber, size: 18),
                label: Text('Skip $shortCount short'),
                onPressed: () => unawaited(
                  _changeRegions([
                    for (final region in _entry.regions)
                      _isShort(region) ? region.copyWith(skip: true) : region,
                  ]),
                ),
              ),
            ),
          if (_entry.regions.any((region) => region.name.isEmpty))
            for (final name in names)
              Padding(
                padding: const EdgeInsets.only(right: MonoPulseSpacing.sm),
                child: ActionChip(
                  key: ValueKey('name-chip-$name'),
                  label: Text(name),
                  backgroundColor: _songMap?.letters
                      .forSectionName(name)
                      ?.color,
                  onPressed: () {
                    final i = _entry.regions.indexWhere((r) => r.name.isEmpty);
                    if (i < 0) return;
                    unawaited(HapticFeedback.selectionClick());
                    unawaited(
                      _changeRegions([
                        for (final (j, region) in _entry.regions.indexed)
                          j == i ? region.copyWith(name: name) : region,
                      ]),
                    );
                  },
                ),
              ),
        ],
      ),
    );
  }
}
