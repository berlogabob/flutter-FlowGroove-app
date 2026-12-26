part of '../practice_regions_screen.dart';

/// The player: loading the recording, loops, seeks and auditions.
extension _LoopPlayback on _PracticeRegionsScreenState {
  Future<void> _applyTempoSpeed() async {
    if (_sync && _stretched) await _setSync(false);
    if (!mounted) return;
    final speed = _stretchFactor * _speed;
    if (_player.speed != speed) await _player.setSpeed(speed);
  }

  Future<void> _chooseTempo(bool stretch) async {
    if (_stretchTempo != null) return;
    _update(() => _stretchTempo = stretch);
    try {
      await Future.wait([
        _applyTempoSpeed(),
        _tempoPrefs.setBool(_tempoPreferenceKey, stretch),
      ]);
    } catch (e, stack) {
      if (mounted) {
        showAppSnackBar(
          context,
          userMessage(
            e,
            what: "Couldn't apply the tempo choice.",
            stackTrace: stack,
          ),
          error: true,
        );
      }
    }
  }

  /// Decode missing or legacy max-sample peaks so regions can be marked
  /// against the waveform. Saved for editors, shown locally for
  /// everyone else. Silent on failure — the plain strip still works.
  Future<void> _backfillPeaks() async {
    if (_peaksFine || _entry.attachmentIds.isEmpty) return;
    try {
      final bytes = await _readAudioBytes();
      final peaks = await decodeSongPeaks(bytes);
      if (peaks == null || !mounted || _peaksFine) return;
      final updated = _entry.copyWith(peaks: peaks, peaksRms: true);
      _update(() => _entry = updated);
      if (_canEdit) await _saver.savePeaks(updated);
    } catch (_) {}
  }

  Future<void> _load() async {
    if (_entry.attachmentIds.isEmpty) return;
    try {
      final url = _entry.attachmentIds.first;
      String? path;
      try {
        path = (await _cachedFile())?.path;
      } catch (_) {}
      _audio.songPath = path;
      if (path != null && Platform.isAndroid) {
        unawaited(songWav(path).then((_) {}, onError: (_) {}));
      }
      final duration = path == null
          ? await _player.setUrl(url)
          : await _player.setFilePath(path);
      _tempoPrefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      _stretchTempo = _tempoPrefs.getBool(_tempoPreferenceKey);
      await _applyTempoSpeed();
      if (!mounted) return;
      _update(() {
        _duration = duration ?? Duration.zero;
        _loaded = true;
      });
      _subs.addAll([
        _player.durationStream.listen((duration) {
          // Clipping reports the loop's duration, not the whole recording.
          if (!mounted ||
              duration == null ||
              _changingClip ||
              _clipEnd != null) {
            return;
          }
          _update(() => _duration = duration);
        }),
        _player.positionStream.map(_clipPos).listen((position) {
          if (!mounted || _changingClip || _webLoopBack(position)) return;
          if (_pendingLoop != null &&
              (_player.playbackEvent.currentIndex ?? 0) > 0) {
            return; // The next WAV's position uses a different origin.
          }
          final ms = position.inMilliseconds;
          _clock.moveTo(ms, looping: _playing && _clipEnd != null);
          final seam = _seam;
          final end = _clipEnd;
          final pastEnd = end != null && ms >= end - _clipStart;
          if (seam != null && ms > seam.$1 && ms < seam.$2) {
            unawaited(_pseek(Duration(milliseconds: seam.$2)));
          } else if (seam == null && _playing && !_sync && !pastEnd) {
            _skipFrom(ms);
          }
          _update(() {
            _position = pastEnd || position.isNegative
                ? Duration.zero
                : position;
          });
        }),
        _player.currentIndexStream.listen(_onLoopIndex),
        _player.playerStateStream.where(_webKeep).listen((state) {
          if (!mounted) return;
          final playing =
              state.playing &&
              state.processingState != ProcessingState.completed;
          if (!_sync) _clock.run(playing: playing);
          if (_playing != playing) {
            _update(() => _playing = playing);
          }
        }),
      ]);
      await _applyLoop();
      if (mounted &&
          PracticeRegionsScreen.autoOpenSetup &&
          _durationMs > 0 &&
          _entry.regions.isEmpty &&
          _canEdit) {
        final prefs = _tempoPrefs;
        if (!mounted ||
            !_canEdit ||
            _entry.regions.isNotEmpty ||
            prefs.getBool('practice_setup_seen_${_entry.id}') == true) {
          return;
        }
        if (!_analyzing && _mapCandidate == null) {
          _update(() => _showAnalyzePrompt = true);
        }
        await prefs.setBool('practice_setup_seen_${_entry.id}', true);
      }
    } catch (e, stack) {
      if (!mounted) return;
      final message = userMessage(
        e,
        what: "Couldn't load the audio.",
        stackTrace: stack,
      );
      if (_loaded) {
        showAppSnackBar(context, message, error: true);
      } else {
        _update(() => _loadError = message);
      }
    }
  }

  /// Play is off until the recording is loaded.
  void _retryLoad() {
    _update(() => _loadError = null);
    unawaited(_load());
    unawaited(_backfillPeaks());
  }

  String? _loopLabel() {
    final selection = _selection;
    if (selection == null) return null;
    final view = _songMap;
    if (view == null) return null;
    final children = view.children();
    final (start, end) = selection;
    // The name the pad shows, so the status and the pad always agree.
    String label(int index) => songMapRegionName(children[index], index);

    var firstPad = -1;
    var lastPad = -1;
    for (var i = 0; i < children.length; i++) {
      final (a, b) = view.regionRange(i);
      if (a <= end && b >= start) {
        firstPad = firstPad < 0 ? i : firstPad;
        lastPad = i;
      }
    }
    if (firstPad < 0) return null;
    return firstPad == lastPad
        ? label(firstPad)
        : '${label(firstPad)} → ${label(lastPad)}';
  }

  /// Writes the current loop's practice to the log and starts a fresh one.
  void _flushSession() {
    final (startedAt: start, :playedMs, :reps) = _clock.restart();
    if (_logSessions &&
        start != null &&
        playedMs >= PracticeRegionsScreen.minLoggedMs) {
      final songId = _entry.songId;
      unawaited(
        _sessions
            .save(
              MetronomeSession(
                id: 'regions_${DateTime.now().microsecondsSinceEpoch}',
                startedAt: start,
                endedAt: DateTime.now(),
                startBpm: _entry.grid?.bpm.round() ?? 0,
                songId: songId.isEmpty || songId == '_inbox' ? null : songId,
                songTitle: _sessionSongTitle,
                elapsedSeconds: playedMs ~/ 1000,
                regionName: _loopLabel() ?? 'Whole song',
                loopReps: reps,
              ),
            )
            .catchError((Object _) {}),
      );
    }
  }

  /// Points the player at [start, end) of the song: a WAV slice where the
  /// platform can cut one (loops sample-exact, no gap at the seam),
  /// otherwise a clip of the song file.
  Future<void> _loopSource(int start, int end) async {
    final path = _audio.songPath;
    final wav = path == null
        ? null
        : await PracticeRegionsScreen.cutLoop(path, start, end);
    if (wav != null) {
      _onLoopWav = true;
      await _player.setFilePath(wav);
      return;
    }
    if (_onLoopWav) await _wholeSongSource();
    await _setClip(
      start: Duration(milliseconds: start),
      end: Duration(milliseconds: end),
    );
  }

  Future<void> _wholeSongSource() async {
    if (!_onLoopWav) {
      await _setClip();
      return;
    }
    final path = _audio.songPath;
    if (path == null) {
      await _player.setUrl(_entry.attachmentIds.first);
    } else {
      await _player.setFilePath(path);
    }
    _onLoopWav = false;
  }

  /// While a loop plays, a new one waits for the end of the current pass,
  /// like a launchpad block: it is queued as the playlist's next item and the
  /// current one stops repeating, so the switch is gapless and in time.
  /// False when it can't be queued (the caller switches straight away).
  Future<bool> _queueLoop((int, int) span) async {
    try {
      final path = _audio.songPath;
      final wav = path == null
          ? null
          : await PracticeRegionsScreen.cutLoop(path, span.$1, span.$2);
      if (wav == null || !mounted) return false;
      // A newer tap replaces the one waiting.
      while (_player.sequence.length > 1) {
        await _player.removeAudioSourceAt(_player.sequence.length - 1);
      }
      await _player.addAudioSource(AudioSource.file(wav));
      await _player.setLoopMode(LoopMode.off);
      if (mounted) _update(() => _pendingLoop = span);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// False when the waiting loop can't be taken back (the caller loads the
  /// playing one again).
  Future<bool> _cancelQueuedLoop() async {
    try {
      while (_player.sequence.length > 1) {
        await _player.removeAudioSourceAt(_player.sequence.length - 1);
      }
      await _player.setLoopMode(_audioLoopMode);
      if (mounted) _update(() => _pendingLoop = null);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The queued loop took over: it repeats now, and the old one leaves the
  /// playlist.
  void _onLoopIndex(int? index) {
    final pending = _pendingLoop;
    if (index == null || index == 0 || pending == null) return;
    _update(() {
      _pendingLoop = null;
      _clipStart = pending.$1;
      _clipEnd = pending.$2;
      _clock.lastPosMs = 0;
      _position = Duration.zero;
    });
    unawaited(
      _inOrder(() async {
        try {
          await _player.setLoopMode(_audioLoopMode);
          await _player.removeAudioSourceAt(0);
        } catch (_) {
          await _reloadLoop(pending);
        }
      }),
    );
  }

  /// Runs [step] after the steps before it. A step that fails says so and
  /// lets the next ones run: a failed [_loopUpdate] would stop every control.
  Future<void> _inOrder(Future<void> Function() step) =>
      _loopUpdate = _loopUpdate.then((_) async {
        try {
          await step();
        } catch (e, stack) {
          _loopFailed(e, stack);
        }
      });

  void _loopFailed(Object error, StackTrace stack) {
    if (!mounted) return;
    showAppSnackBar(
      context,
      userMessage(error, what: "Couldn't set the loop.", stackTrace: stack),
      error: true,
    );
  }

  /// Serialise clip reloads so fast taps cannot leave an older loop active.
  Future<void> _applyLoop() => _inOrder(_switchLoop);

  Future<void> _switchLoop() async {
    if (!mounted || !_loaded) return;
    final selection = _selection;
    if (selection == null && _clipEnd == null && !_loopBroken) return;
    final span = selection == null
        ? null
        : loopSpan(_entry.regions, selection, preRollMs: _preRollMs);
    // Renames and edits outside the loop must not restart playback mid-pass.
    if (_loopBroken) {
      // Nothing to keep: load it again.
    } else if (span != null && span.$1 == _clipStart && span.$2 == _clipEnd) {
      // Back to the playing loop before the switch: keep it.
      if (_pendingLoop == null || await _cancelQueuedLoop()) return;
    } else if (span != null &&
        _player.playing &&
        _onLoopWav &&
        await _queueLoop(span)) {
      return;
    }
    await _reloadLoop(span);
  }

  /// Switches to [span] (null: the whole song) straight away.
  Future<void> _reloadLoop((int, int)? span) async {
    if (!mounted) return;
    final wasPlaying = _player.playing;
    if (_pendingLoop != null) _update(() => _pendingLoop = null);
    // Leaving a loop keeps playing from where the loop was, not the top.
    final resume = Duration(milliseconds: _positionMs);
    _changingClip = _loopBroken = true;
    try {
      if (wasPlaying) await _player.pause();
      if (!mounted) return;
      if (span == null) {
        await _wholeSongSource();
      } else {
        await _loopSource(span.$1, span.$2);
      }
      if (!mounted) return;
      await _player.setLoopMode(_audioLoopMode);
      if (!mounted) return;
      final target = span == null ? resume : Duration.zero;
      await _player.seek(target + _webShift(span?.$1));
      if (!mounted) return;
      _update(() {
        _clipStart = span?.$1 ?? 0;
        _clipEnd = span?.$2;
        _position = target;
        _clock.lastPosMs = target.inMilliseconds;
        _loopBroken = false;
      });
      if (wasPlaying) unawaited(_player.play());
    } catch (e, stack) {
      _loopFailed(e, stack);
    } finally {
      if (mounted) _update(() => _changingClip = false);
    }
  }

  Future<void> _seekTo(int ms) => _pseek(
    Duration(
      milliseconds: (ms - _clipStart).clamp(
        0,
        (_clipEnd ?? _durationMs) - _clipStart,
      ),
    ),
  );

  Future<void> _seekTimeline(int ms) async {
    if (_clipEnd != null && (ms < _clipStart || ms >= _clipEnd!)) {
      _flushSession();
      _update(() => _selection = null);
      await _applyLoop();
      if (!mounted) return;
      if (_sync) _syncLaunch(startIfStopped: false);
    }
    await _seekTo(ms);
  }

  void _selectRegions((int, int)? selection) {
    _auditionTimer?.cancel();
    _flushSession();
    _update(() {
      _songMap?.overviewSelection = null;
      _selection = selection;
    });
    if (_sync) _syncLaunch(startIfStopped: false);
    unawaited(_applyLoop());
  }

  LoopMode get _audioLoopMode =>
      _playerLoopsThePart ? LoopMode.one : LoopMode.off;

  void _setLoopEnabled(bool enabled) {
    _update(() => _loopEnabled = enabled);
    if (_sync) {
      ref.read(backingTransportProvider.notifier).setMode(_syncLoopMode);
    }
    unawaited(
      _inOrder(() async {
        if (mounted && _pendingLoop == null) {
          await _player.setLoopMode(_audioLoopMode);
        }
      }),
    );
  }

  void _setPreRoll(int value) {
    _update(() => _preRoll = value);
    unawaited(_applyLoop());
  }

  Future<void> _setPlaying(bool playing) async {
    _auditionTimer?.cancel();
    if (playing) _audio.retryZoom();
    if (_sync) {
      if (playing) {
        _syncLaunch();
      } else {
        _metronome.stop();
      }
      return;
    }
    // A resume must reach the platform after the previous pause and reload.
    await _inOrder(() async {
      if (!mounted || _sync) return;
      final isPlaying =
          _player.playing &&
          _player.processingState != ProcessingState.completed;
      if (isPlaying == playing) return;
      try {
        if (!playing) {
          await _player.pause();
          return;
        }
        if (_loopBroken) await _switchLoop();
        if (_loopBroken) return; // and it said why
        if (_loopEnabled != null &&
            _pendingLoop == null &&
            _player.loopMode != _audioLoopMode) {
          await _player.setLoopMode(_audioLoopMode);
        }
        if (!mounted) return;
        if (_player.processingState == ProcessingState.completed) {
          await _pseek(Duration.zero);
        }
        if (mounted) unawaited(_player.play());
      } catch (e, stack) {
        if (!mounted) return;
        showAppSnackBar(
          context,
          userMessage(e, what: "Couldn't change playback.", stackTrace: stack),
          error: true,
        );
      }
    });
  }

  Future<void> _audition(
    int ms, {
    int preRollMs = 1000,
    int windowMs = 2000,
  }) async {
    _auditionTimer?.cancel();
    if (_sync) await _setSync(false);
    if (!mounted) return;
    _flushSession();
    _update(() => _selection = null);
    await _applyLoop();
    if (!mounted) return;
    _update(() => _speed = 1);
    await _applyTempoSpeed();
    if (!mounted) return;
    await _seekTo(ms - preRollMs);
    if (!mounted) return;
    unawaited(_player.play());
    _auditionTimer = Timer(
      Duration(milliseconds: (windowMs / _stretchFactor).round()),
      () {
        if (mounted) unawaited(_player.pause());
      },
    );
  }

  /// Loops [startMs, endMs) through the same clip practice uses, skipping
  /// the middle, so the loop's join plays over and over.
  Future<void> _loopSeam(int startMs, int endMs) async {
    _auditionTimer?.cancel();
    _pendingLoop = null;
    if (_sync) await _setSync(false);
    if (!mounted) return;
    _flushSession();
    _update(() => _selection = null);
    await _inOrder(() async {
      if (!mounted || !_loaded) return;
      _changingClip = _loopBroken = true;
      try {
        await _player.pause();
        await _loopSource(startMs, endMs);
        await _player.setLoopMode(kIsWeb ? LoopMode.off : LoopMode.one);
        if (!mounted) return;
        final length = endMs - startMs;
        final seam = length > 2 * _PracticeRegionsScreenState._seamMs
            ? (
                _PracticeRegionsScreenState._seamMs,
                length - _PracticeRegionsScreenState._seamMs,
              )
            : null;
        final target = Duration(milliseconds: seam?.$2 ?? 0);
        await _player.seek(target + _webShift(startMs));
        if (!mounted) return;
        _update(() {
          _clipStart = startMs;
          _clipEnd = endMs;
          _position = target;
          _clock.lastPosMs = target.inMilliseconds;
          _seam = seam;
          _loopBroken = false;
        });
        unawaited(_player.play());
      } catch (_) {
        // Fine-tuning still works without the preview.
      } finally {
        if (mounted) _update(() => _changingClip = false);
      }
    });
  }

  /// Jumps over skipped slices; [ms] is clip-relative.
  void _skipFrom(int ms) {
    final target = skipTarget(_entry.regions, _clipStart + ms);
    if (target == null) return;
    final end = _clipEnd ?? _durationMs;
    if (target < end) {
      unawaited(_pseek(Duration(milliseconds: target - _clipStart)));
    } else if (_clipEnd == null) {
      unawaited(_player.pause());
    } else if (skipTarget(_entry.regions, _clipStart) == null) {
      // The loop's tail is skipped: wrap to its start.
      unawaited(_pseek(Duration.zero));
    }
  }

  // --- web: the player cannot clip --------------------------------------
  // just_audio_web caches the root playlist player under the id '' (every
  // setClip sends that id), so a clip never replaces the loaded song: it keeps
  // playing the whole file with absolute positions and seeks. On web the song
  // therefore stays loaded as is, and the part loop lives here: the player's
  // position is made part-relative, and seeks add the part start back.

  Future<Duration?> _setClip({Duration? start, Duration? end}) async =>
      kIsWeb ? null : _player.setClip(start: start, end: end);

  /// The player looping the part itself (never on web, see above).
  bool get _playerLoopsThePart =>
      !kIsWeb && (_loopEnabled ?? (_selection != null));

  /// Where the plugin's own timeline starts for the current part (0 off web).
  Duration get _webOrigin =>
      kIsWeb ? Duration(milliseconds: _clipStart) : Duration.zero;

  /// Same for a part that starts at [start] but is not the current one yet.
  Duration _webShift(int? start) =>
      kIsWeb && start != null ? Duration(milliseconds: start) : Duration.zero;

  /// A plugin position as a position inside the current part.
  Duration _clipPos(Duration raw) => kIsWeb && _clipEnd != null
      ? raw - Duration(milliseconds: _clipStart)
      : raw;

  /// Seeks inside the current part.
  Future<void> _pseek(Duration inPart) => _player.seek(inPart + _webOrigin);

  /// False for the player states of a web wrap that must not show in the UI.
  /// A part that ends where the song ends reaches the file's end before the
  /// position check can wrap it: the player then completes, and the part is
  /// restarted (or left stopped, loop off) from here.
  bool _webKeep(PlayerState state) {
    if (_webWrapping) return false;
    final done = state.processingState == ProcessingState.completed;
    if (!kIsWeb || !done || _clipEnd == null || _changingClip) return true;
    if (!_webEnding) unawaited(_webEnded());
    return false;
  }

  Future<void> _webEnded() async {
    final loop = _seam != null || (_loopEnabled ?? (_selection != null));
    _webEnding = true;
    _webWrapping = loop;
    try {
      await _player.pause();
      // The web player stays "completed" until something loads again.
      await _player.setClip();
      await _pseek(Duration.zero);
      if (loop && mounted) unawaited(_player.play());
    } finally {
      _webWrapping = false;
      _webEnding = false;
    }
  }

  /// At the part's end: back to its start while looping, else stop there.
  /// True when it acted ([position] is part-relative).
  bool _webLoopBack(Duration position) {
    final end = _clipEnd;
    if (!kIsWeb || !_playing || end == null) return false;
    if (position.inMilliseconds < end - _clipStart) return false;
    if (_seam != null || (_loopEnabled ?? (_selection != null))) {
      unawaited(_pseek(Duration.zero));
    } else {
      unawaited(_player.pause().then((_) => _pseek(Duration.zero)));
    }
    return true;
  }
}
