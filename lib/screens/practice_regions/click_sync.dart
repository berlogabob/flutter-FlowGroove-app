part of '../practice_regions_screen.dart';

/// Click & drums: the song plays inside the click engine.
extension _ClickSync on _PracticeRegionsScreenState {
  PlayMode get _syncLoopMode =>
      _loopEnabled == false ? PlayMode.once : PlayMode.loop;

  /// The grid moved back whole bars so its bar 0 is at or before the file
  /// start: the pickup before the first downbeat plays instead of being cut.
  AudioGrid get _syncGrid {
    final grid = _clickGrid!;
    // Done in the model, so that a song with bars of its own keeps them:
    // the bars before its first one are as long as that one.
    return grid.withPickup();
  }

  /// The grid the click follows: the candidate's while it awaits review.
  AudioGrid? get _clickGrid => _mapCandidate?.grid ?? _entry.grid;

  /// Launchable spans: each region, the whole song, and the selected run.
  List<SectionSpan> _syncSpans() {
    final grid = _syncGrid;
    final candidate = _mapCandidate;
    final spans = regionSpans(
      candidate != null && _entry.regions.isEmpty
          ? candidate.regions
          : _entry.regions,
      grid,
    );
    final songBars = grid.barAt(_durationMs).ceil();
    final selection = _selection;
    return [
      ...spans,
      if (songBars > 0)
        SectionSpan(sectionId: 'song', startBar: 0, bars: songBars),
      if (selection != null && selection.$1 != selection.$2)
        SectionSpan(
          sectionId: 'run',
          startBar: grid.barAt(_entry.regions[selection.$1].startMs).round(),
          bars:
              grid.barAt(_entry.regions[selection.$2].endMs).round() -
              grid.barAt(_entry.regions[selection.$1].startMs).round(),
        ),
    ];
  }

  String get _syncTarget {
    final selection = _selection;
    if (selection == null) return 'song';
    return selection.$1 == selection.$2
        ? _entry.regions[selection.$1].id
        : 'run';
  }

  /// Points the transport at the current selection; a running loop switches
  /// on the next bar line.
  void _syncLaunch({bool startIfStopped = true}) {
    final transport = ref.read(backingTransportProvider.notifier)
      ..setSpans(_syncSpans())
      ..setMode(_syncLoopMode);
    if (ref.read(metronomeProvider).isPlaying || startIfStopped) {
      unawaited(transport.launch(_syncTarget));
    }
  }

  Future<void> _setSync(bool on, {bool withDrums = true}) async {
    final grid = _clickGrid;
    if (!on || grid == null) {
      if (_sync) _clock.run(playing: false);
      _flushSession();
      _metronome
        ..stop()
        ..clearSongGridBpm();
      _update(() => _sync = false);
      return;
    }
    if (_preparingSync || _stretched) return;
    _update(() => _preparingSync = true);
    final resumePlayer = _player.playing; // play() is a no-op if still playing
    try {
      final transport = ref.read(backingTransportProvider.notifier);
      final rate = await transport.engineSampleRate();
      final bytes = await _readAudioBytes();
      // Stereo where the engine plays it, else this decoder (or a test's); a
      // stereo buffer carries its channel count (pcmChannels) beside it.
      final decode = PracticeRegionsScreen.decodePcm;
      final pcm = await songForClick(decode, bytes, rate, _durationMs);
      if (!mounted) return;
      if (pcm == null) {
        showAppSnackBar(
          context,
          "This file can't play with the click here — use mp3 or wav",
          error: true,
        );
        return;
      }
      final drums = withDrums ? await _songDrumsOrWarn() : null;
      if (!mounted || _clickGrid != grid || _stretched) return;
      await _player.pause();
      _clock.run(playing: false);
      _flushSession();
      _metronome
        ..stop()
        ..setSongGridBpm(grid.bpm)
        ..setTimeSignature(
          TimeSignature(numerator: grid.beatsPerBar, denominator: 4),
        );
      // The song's own tempo goes along: it plays at it, on the click's grid.
      final song = alignToDownbeat(pcm, _syncGrid.offsetMs, rate);
      final spans = _syncSpans();
      await transport.attachSong(song, spans, drums, grid.bpm, _syncGrid.bars);
      if (!mounted || _clickGrid != grid || _stretched) return;
      _update(() {
        _sync = true;
        _withDrums = withDrums;
      });
      if (resumePlayer) _syncLaunch(); // keep playing from the target bar
    } catch (e, stack) {
      if (resumePlayer) unawaited(_player.play());
      if (mounted) {
        if (ref.read(backingTransportProvider).error != null) _sync = false;
        showAppSnackBar(
          context,
          userMessage(
            e,
            what: "Couldn't start click & drums.",
            stackTrace: stack,
          ),
          error: true,
        );
      }
    } finally {
      if (mounted) _update(() => _preparingSync = false);
    }
  }

  /// The song's first Lab drum pattern, if any; lookup errors reach _setSync.
  Future<MidiPattern?> _songDrums() async {
    if (_entry.songId.isEmpty || _entry.songId == '_inbox') return null;
    final entries = await ref
        .read(labRepositoryProvider)
        .watchEntries(_entry.songId, bandId: widget.bandId)
        .first
        .timeout(const Duration(seconds: 5));
    for (final e in entries) {
      if (e.type == LabEntryType.midi && e.midi != null) return e.pattern;
    }
    return null;
  }

  /// Drums without a pattern still play the song and the click: a lookup
  /// error (offline, no Lab) is shown, not fatal.
  Future<MidiPattern?> _songDrumsOrWarn() async {
    final beatsPerBar = _syncGrid.beatsPerBar;
    try {
      return await _songDrums() ?? defaultDrumPattern(beatsPerBar: beatsPerBar);
    } catch (e, stack) {
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(
            e,
            what: "Couldn't load the drum pattern.",
            stackTrace: stack,
          ),
          error: true,
        );
      }
      return defaultDrumPattern(beatsPerBar: beatsPerBar);
    }
  }

  String? _clickUnavailableReason(AudioGrid? grid) => _stretched
      ? 'Click & drums is unavailable while audio is stretched'
      : !songLocks(ref, grid)
      ? 'Needs a whole-number BPM grid'
      : !_loaded
      ? 'Loading the take…'
      : _preparingSync
      ? 'Preparing click & drums…'
      : null;

  /// Speed, pre-roll and click & drums in one sheet.
  Future<void> _playbackOptions() async {
    if (_busy) return;
    final grid = _entry.grid;
    await showAppSheet<void>(
      context: context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, sheetSetState) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(
              left: MonoPulseSpacing.lg,
              right: MonoPulseSpacing.lg,
              bottom: MonoPulseSpacing.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Speed ${(_speed * 100).round()}%',
                  style: MonoPulseTypography.titleMedium,
                ),
                Wrap(
                  spacing: MonoPulseSpacing.sm,
                  children: [
                    for (final percent in [50, 60, 70, 75, 80, 85, 90, 100])
                      ChoiceChip(
                        label: Text('$percent%'),
                        selected: (_speed * 100).round() == percent,
                        onSelected: _sync
                            ? null
                            : (_) {
                                _update(() => _speed = percent / 100);
                                sheetSetState(() {});
                                unawaited(_applyTempoSpeed());
                              },
                      ),
                  ],
                ),
                const SizedBox(height: MonoPulseSpacing.md),
                const Text('Pre-roll', style: MonoPulseTypography.titleMedium),
                Wrap(
                  spacing: MonoPulseSpacing.sm,
                  children: [
                    for (final value in [0, 1, 2])
                      ChoiceChip(
                        label: Text(grid == null ? '$value s' : '$value bars'),
                        selected: _preRoll == value,
                        onSelected: (_) {
                          _setPreRoll(value);
                          sheetSetState(() {});
                        },
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Click & drums'),
                  subtitle: switch (_clickUnavailableReason(grid)) {
                    final reason? => Text(reason),
                    null => null,
                  },
                  value: _sync && _withDrums,
                  onChanged:
                      !_stretched &&
                          songLocks(ref, grid) &&
                          _loaded &&
                          !_preparingSync
                      ? (value) async {
                          // _setSync flags _preparingSync before its first
                          // await; repaint now so the wait is visible.
                          final pending = _setSync(value);
                          sheetSetState(() {});
                          await pending;
                          if (sheetContext.mounted) sheetSetState(() {});
                        }
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
