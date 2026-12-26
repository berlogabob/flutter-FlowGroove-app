import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../../models/beat_mode.dart';
import '../../models/gig_override.dart';
import '../../models/metronome_preset.dart';
import '../../models/metronome_runtime_state.dart';
import '../../models/metronome_session.dart';
import '../../models/metronome_state.dart';
import '../../models/metronome_tempo_range.dart';
import '../../models/setlist.dart';
import '../../models/song.dart';
import '../../models/tempo_ramp.dart';
import '../../models/time_signature.dart';
import '../../providers/metronome_runtime_providers.dart';
import '../../providers/wakelock_provider.dart';
import '../../repositories/metronome_session_repository.dart';
import '../../services/analytics_service.dart';
import '../../services/last_practice_context.dart';
import '../../services/metronome_preferences.dart';
import '../../services/wakelock_controller.dart';
import '../../utils/snackbar.dart';
import '../haptics_provider.dart';
import '../output_delay_provider.dart';
import '../permissions_provider.dart';
import 'metronome_queue_sync.dart';

/// Metronome Notifier class
///
/// Manages metronome state and provides methods to control it.
/// Uses Riverpod Notifier pattern for state management.
class MetronomeNotifier extends Notifier<MetronomeState> {
  /// Default constructor
  MetronomeNotifier();
  late MetronomeAudioClient _audioClient;
  late MetronomePlaybackClient _playbackClient;
  late WakelockController _wakelock;
  final TempoRampController _tempoRampController = TempoRampController();
  final MetronomeSessionRepository _sessionRepository =
      MetronomeSessionRepository();
  final MetronomePreferences _preferences = MetronomePreferences();

  Timer? _debounceTimer;
  bool _debouncePending = false;
  Timer? _rampTimer;

  /// The beat of a live session, from a bar line of it until Stop. Tempo and
  /// bar changed here wait until the session takes them over.
  SharedBeat? _sharedBeat;

  /// The click is another host's. The state then stays the user's own: tempo,
  /// bar and pattern are not touched, so there is nothing to put back or to
  /// save by mistake.
  bool _following = false;

  /// Counts the starts, so that a late one does not touch the next.
  int _run = 0;
  MetronomeSession? _activeSession;
  Stopwatch? _sessionStopwatch;

  late final MetronomeQueueSync _queueSync = MetronomeQueueSync(
    ref: ref,
    readState: () => state,
    writeState: (value) => state = value,
    resolveQueue: _resolveQueue,
    applySongSettings: (song) => _applySongSettings(song, resetPhase: true),
  );

  @override
  MetronomeState build() {
    _audioClient = ref.read(metronomeAudioClientProvider);
    _playbackClient = ref.read(metronomePlaybackClientProvider);
    _wakelock = ref.read(wakelockProvider);
    ref.onDispose(_cleanup);

    // Global haptics preference is the single source of truth (#129): the
    // engine state follows it, both now and on later Settings toggles.
    ref.listen<bool>(hapticsEnabledProvider, (_, enabled) {
      if (state.hapticsEnabled != enabled) setHapticsEnabled(enabled);
    });
    ref.listen<int>(outputDelayProvider.select((output) => output.delayMs), (
      _,
      delayMs,
    ) {
      state = state.copyWith(outputDelayMs: delayMs);
      if (!state.isPlaying) return;
      // On a shared beat the click itself moves: from the next bar line.
      if (_following && _sharedBeat?.grid != null && !_joinsGrid) {
        unawaited(_startPlaybackSafely(initialTick: -1));
      } else {
        unawaited(_updatePlaybackSafely());
      }
    });

    return _savedSettings().copyWith(
      hapticsEnabled: ref.read(hapticsEnabledProvider),
      outputDelayMs: ref.read(outputDelayProvider).delayMs,
    );
  }

  /// The settings of the last visit; the defaults when there are none.
  MetronomeState _savedSettings() {
    final initial = MetronomeState.initial();
    final saved = _preferences.loadManualSettings();
    try {
      double? number(String key) => (saved[key] as num?)?.toDouble();
      final beats = _clampBeats(
        number('accentBeats')?.toInt() ?? initial.accentBeats,
      );
      final timeSignature =
          TimeSignature.fromString(saved['timeSignature'] as String? ?? '') ??
          TimeSignature(
            numerator: beats,
            denominator: initial.timeSignature.denominator,
          );
      return initial.copyWith(
        bpm: _clampBpm(number('bpm')?.toInt() ?? initial.bpm),
        timeSignature: timeSignature,
        accentPattern: _accentPatternFor(timeSignature),
        accentBeats: beats,
        regularBeats: _clampBeats(
          number('regularBeats')?.toInt() ?? initial.regularBeats,
        ),
        beatModes: beatModesFromJson(saved['beatModes']),
        waveType: saved['waveType'] as String?,
        volume: number('volume')?.clamp(0.0, 1.0),
        accentEnabled: saved['accentEnabled'] as bool?,
        accentFrequency: number('accentFrequency'),
        beatFrequency: number('beatFrequency'),
        accentBeatFrequency: number('accentBeatFrequency'),
        subdivisionGain: number('subdivisionGain')?.clamp(0.5, 2.0),
        countInBars: number('countInBars')?.toInt().clamp(0, 4),
        visualFlashEnabled: saved['visualFlashEnabled'] as bool?,
      );
    } catch (error) {
      debugPrint('Metronome settings are damaged: $error');
      return initial;
    }
  }

  /// Start the metronome
  void start() {
    if (state.isPlaying) return;

    state = state.copyWith(
      isPlaying: true,
      currentBeat: -1, // Will be 0 on first tick
      playbackPhase: playbackConfig.countInBars > 0
          ? MetronomePlaybackPhase.countIn
          : MetronomePlaybackPhase.playing,
      completedBars: 0,
    );

    _startSession();

    unawaited(_startPlaybackSafely(initialTick: -1));

    // Enable wakelock to keep screen on during practice
    unawaited(_wakelock.enable());
  }

  /// What the engine is to play now.
  MetronomePlaybackConfig get playbackConfig =>
      MetronomePlaybackConfig.fromState(
        _following
            ? state.copyWith(
                beatModes: const [],
                regularBeats: 1,
                countInBars: 0,
                volume: state.volume > 0
                    ? state.volume
                    : MetronomeState.initial().volume,
              )
            : state,
        beat: _sharedBeat,
      );

  /// Plays [beat] of somebody else's live session with a plain click, in the
  /// user's own sound; from then on every change of it. The user's own click
  /// stops for it.
  void follow(SharedBeat beat) {
    if (_following) return shareBeat(beat);
    stop();
    _following = true;
    _sharedBeat = beat;
    start();
  }

  void unfollow() {
    if (_following) stop();
  }

  /// Hands tempo and bar to a live session, or takes them back with null.
  void shareBeat(SharedBeat? beat) {
    if (!state.isPlaying || _sharedBeat == beat) return;
    _sharedBeat = beat;
    if (_following && !_joinsGrid) {
      unawaited(_playbackClient.stop());
      unawaited(_startPlaybackSafely(initialTick: -1));
      return;
    }
    unawaited(_updatePlaybackSafely());
  }

  // shortcut: the iPad and Mac engine cannot join a shared grid, so there the
  // click starts on a bar line by timer, a frame or so off, and drifts until
  // the next change; remove when that engine joins a grid.
  static bool get _joinsGrid =>
      kIsWeb || defaultTargetPlatform == TargetPlatform.android;

  Duration _untilSharedBar() {
    final beat = _sharedBeat;
    final grid = beat?.grid;
    if (beat == null || grid == null || _joinsGrid) return Duration.zero;
    final barMs = beat.beatsPerBar * 60000 / beat.bpm;
    return Duration(
      // The click leaves early by the delay, and is heard on the bar line.
      milliseconds:
          ((grid.startMs - state.outputDelayMs - grid.nowMs()) % barMs).ceil(),
    );
  }

  /// Stop the metronome
  void stop() {
    if (!state.isPlaying) return;

    unawaited(_playbackClient.stop());
    _leavePlaying(MetronomeSessionCompletion.stopped);
  }

  /// Everything that ends with the click, whoever stopped it.
  void _leavePlaying(MetronomeSessionCompletion completion) {
    state = state.copyWith(
      isPlaying: false,
      currentBeat: 0,
      playbackPhase: MetronomePlaybackPhase.stopped,
    );
    _finishSession(completion);
    _sharedBeat = null;
    _following = false;
    stopTempoRamp();

    // Apply any live setlist update that arrived while we were playing.
    _queueSync.applyPendingSyncIfAny();

    // Disable wakelock when metronome stops
    unawaited(_wakelock.disable());
  }

  /// Update BPM while playing
  void setBpm(int bpm, {BpmSource source = BpmSource.manual}) {
    final clampedBpm = _clampBpm(bpm);
    if (source != BpmSource.tempoRamp) stopTempoRamp();
    state = state.copyWith(bpm: clampedBpm, bpmSource: source);
    _syncPlaybackConfig();
  }

  void setSongGridBpm(double bpm) {
    setBpm(bpm.round(), source: BpmSource.song);
    state = state.copyWith(exactBpm: bpm);
    _syncPlaybackConfig();
  }

  void clearSongGridBpm() {
    if (state.exactBpm != null) setBpm(state.bpm, source: BpmSource.song);
  }

  /// Set number of BEATS (top row, first number of time signature)
  /// Examples: 4/4 → 4 beats, 2/2 → 2 beats, 6/8 → 2 beats
  /// INDEPENDENT: Does NOT affect subdivisions count
  void setAccentBeats(int count) {
    state = state.copyWith(accentBeats: _clampBeats(count));
    _syncPlaybackConfig();
  }

  /// Set number of SUBDIVISIONS per beat (bottom row)
  /// Examples: 1 → HHHH, 2 → HlHlHlHl, 3 → HllHllHllHll
  /// Where H = High pitch (1760 Hz), l = Low pitch (880 Hz)
  /// INDEPENDENT: Does NOT affect beats count
  void setRegularBeats(int count) {
    state = state.copyWith(regularBeats: _clampBeats(count));
    _syncPlaybackConfig();
  }

  /// Set beat mode for individual beat (normal, accent, silent)
  /// [beatIndex] - index of the beat (0-based)
  /// [subdivisionIndex] - index of the subdivision within the beat (0-based)
  /// [mode] - BeatMode (normal, accent, silent)
  void setBeatMode(int beatIndex, int subdivisionIndex, BeatMode mode) {
    final newBeatModes = List<List<BeatMode>>.from(
      state.beatModes.map(List<BeatMode>.from),
    );

    // Extend outer list if needed (add new beats)
    while (newBeatModes.length <= beatIndex) {
      newBeatModes.add([]);
    }

    // Extend inner list if needed (add subdivisions to this beat)
    while (newBeatModes[beatIndex].length <= subdivisionIndex) {
      newBeatModes[beatIndex].add(BeatMode.normal);
    }

    // Set the mode for this specific subdivision
    newBeatModes[beatIndex][subdivisionIndex] = mode;

    state = state.copyWith(beatModes: List.unmodifiable(newBeatModes));
    _syncPlaybackConfig();
  }

  /// Rotate tempo using rotary dial gesture
  void rotateTempo(double degrees) {
    final bpmChange = (degrees / 288)
        .round(); // 288 degrees = 1 BPM (4x slower than 72)
    final newBpm = _clampBpm(state.bpm + bpmChange);

    // Stop at limits - don't wrap around
    if (newBpm == state.bpm &&
        (state.bpm == MetronomeTempoRange.minimum ||
            state.bpm == MetronomeTempoRange.maximum)) {
      return; // At limit, don't update
    }

    setBpm(newBpm);
  }

  /// Fine adjustment for tempo (+1, +5, +10 buttons)
  void adjustTempoFine(int delta) {
    setBpm(state.bpm + delta);
  }

  /// Load tempo and metronome settings from a song
  void loadSongTempo(Song song, {String? sourceBandId}) {
    _queueSync
      ..cancelLiveSources()
      ..clearPending();
    state = state.copyWith(
      loadedSong: song,
      loadedSetlist: null,
      loadedSetlistSongs: const [],
      sourceBandId: sourceBandId,
      currentSetlistIndex: 0,
      bpmSource: BpmSource.song,
      activePresetId: null,
      activePresetName: null,
    );

    _applySongSettings(song);
  }

  void _applySongSettings(Song song, {bool resetPhase = false}) {
    stopTempoRamp();

    // Load BPM from song (prefer ourBPM, fallback to originalBPM)
    final songBpm = song.ourBPM ?? song.originalBPM;
    if (songBpm != null) {
      final clampedBpm = _clampBpm(songBpm);
      state = state.copyWith(bpm: clampedBpm);
    }

    // Load metronome settings from song
    final accentBeats = _clampBeats(song.accentBeats);
    state = state.copyWith(
      accentBeats: accentBeats,
      regularBeats: _clampBeats(song.regularBeats),
      beatModes: song.beatModes,
      // Update time signature to match loaded accentBeats
      timeSignature: TimeSignature(
        numerator: accentBeats,
        denominator: state.timeSignature.denominator,
      ),
    );
    updateAccentPatternFromTimeSignature();

    // In a live session the new song begins on everyone's next bar line.
    if (resetPhase && state.isPlaying && _sharedBeat == null) {
      unawaited(_playbackClient.resetPhase(playbackConfig));
    } else {
      _syncPlaybackConfig();
    }
  }

  /// Save current metronome settings to the loaded song
  ///
  /// Returns the updated song with metronome settings applied.
  /// The caller is responsible for persisting the song to Firestore.
  Song? saveMetronomeToSong() {
    final song = state.activeSong;
    if (song == null) return null;

    // Create updated song with current metronome settings
    final updatedSong = song.copyWith(
      accentBeats: state.accentBeats,
      regularBeats: state.regularBeats,
      beatModes: state.beatModes,
      ourBPM: state.bpm, // Save current BPM as ourBPM
      updatedAt: DateTime.now(),
    );

    // Update loaded song in state
    replaceActiveSong(updatedSong);

    return updatedSong;
  }

  /// Resolve a setlist into an ordered song queue, skipping entries whose
  /// songId can't be matched in [availableSongs] instead of failing the whole
  /// queue — an unresolvable entry (deleted/unavailable song) shouldn't block
  /// the rest of the setlist from loading. Returns null only when the
  /// setlist has zero resolvable entries (empty, or every entry unresolved).
  List<Song>? _resolveQueue(Setlist setlist, List<Song>? availableSongs) {
    final items = setlist.effectiveItems;
    if (items.isEmpty) return null;

    final resolvedSongs =
        availableSongs ??
        items
            .map(
              (item) => Song(
                id: item.songId,
                title: item.songId,
                artist: '',
                createdAt: DateTime.fromMillisecondsSinceEpoch(0),
                updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
              ),
            )
            .toList(growable: false);
    final songsById = {for (final song in resolvedSongs) song.id: song};
    // A song plays in this gig's key and tempo when the setlist sets one
    // (UX audit P1-4); the song itself is untouched.
    final queue = [
      for (final item in items)
        if (songsById[item.songId] case final song?)
          item.applyGigOverride(song),
    ];
    if (queue.isEmpty) return null;
    return queue;
  }

  /// Load tempo from a setlist
  bool loadSetlistQueue(
    Setlist setlist, {
    List<Song>? availableSongs,
    String? sourceBandId,
    int startIndex = 0,
  }) {
    final resolvedQueue = _resolveQueue(setlist, availableSongs);
    if (resolvedQueue == null) return false;

    _queueSync.clearPending();
    final index = startIndex.clamp(0, resolvedQueue.length - 1);
    state = state.copyWith(
      loadedSong: null,
      loadedSetlist: setlist,
      loadedSetlistSongs: List.unmodifiable(resolvedQueue),
      sourceBandId: sourceBandId,
      currentSetlistIndex: index,
      bpmSource: BpmSource.setlist,
      activePresetId: null,
      activePresetName: null,
    );
    _applySongSettings(resolvedQueue[index], resetPhase: true);
    _queueSync.watchLiveSources(sourceBandId);
    return true;
  }

  /// Refresh the currently-loaded setlist from fresh data (e.g. a live Firestore
  /// update after a reorder or tempo-map edit). No-op unless [freshSetlist] is the
  /// setlist currently loaded. Preserves the active song by id. While playing, the
  /// update is stashed and applied on stop / next / prev to avoid reshuffling
  /// mid-rehearsal.
  void syncLoadedSetlist(Setlist freshSetlist, List<Song> freshSongs) =>
      _queueSync.syncLoadedSetlist(freshSetlist, freshSongs);

  /// Move to next song in setlist
  void nextSetlistSong() {
    // Apply any pending live update first so we navigate within the new order.
    _queueSync.applyPendingSyncIfAny();
    if (!state.canGoToNextSetlistSong) return;
    _activateSetlistSong(state.currentSetlistIndex + 1);
  }

  /// Move to previous song in setlist
  void previousSetlistSong() {
    _queueSync.applyPendingSyncIfAny();
    if (!state.canGoToPreviousSetlistSong) return;
    _activateSetlistSong(state.currentSetlistIndex - 1);
  }

  void _activateSetlistSong(int index) {
    final song = state.loadedSetlistSongs[index];
    _finishSession(MetronomeSessionCompletion.navigated);
    state = state.copyWith(
      currentSetlistIndex: index,
      bpmSource: BpmSource.setlist,
    );
    _applySongSettings(song, resetPhase: true);
    if (state.isPlaying) _startSession();
  }

  /// Clear loaded song/setlist. Keeps [MetronomeState.sourceBandId]: the
  /// metronome is still in that band's context, so a jam started now is
  /// tagged with the band and shows in band mates' "Live now". Every loader
  /// sets the band again.
  void clearLoadedContent() {
    stopTempoRamp();
    _queueSync
      ..cancelLiveSources()
      ..clearPending();
    state = state.copyWith(
      loadedSong: null,
      loadedSetlist: null,
      loadedSetlistSongs: const [],
      currentSetlistIndex: 0,
      // What is on the screen now is the user's own again.
      bpmSource: BpmSource.manual,
    );
  }

  void replaceActiveSong(Song updatedSong) {
    if (state.loadedSetlist != null) {
      final queue = List<Song>.from(state.loadedSetlistSongs);
      if (state.currentSetlistIndex < queue.length) {
        queue[state.currentSetlistIndex] = updatedSong;
        state = state.copyWith(loadedSetlistSongs: List.unmodifiable(queue));
      }
      return;
    }
    state = state.copyWith(loadedSong: updatedSong);
  }

  /// Set tempo directly
  void setTempoDirectly(int bpm) {
    setBpm(bpm);
  }

  /// Update beats per measure (backward compatibility)
  void setBeatsPerMeasure(int beats) {
    final timeSignature = TimeSignature(
      numerator: beats,
      denominator: state.timeSignature.denominator,
    );

    // Auto-generate new accent pattern
    List<bool> accentPattern;
    if (beats == 6 && timeSignature.denominator == 8) {
      accentPattern = [true, true];
    } else {
      accentPattern = List.generate(beats, (index) => index == 0);
    }

    state = state.copyWith(
      timeSignature: timeSignature,
      accentBeats: beats,
      accentPattern: accentPattern,
    );
    _syncPlaybackConfig();
  }

  /// Set time signature with numerator and denominator
  void setTimeSignature(TimeSignature ts) {
    int beatCount;
    List<bool> accentPattern;

    // Special handling for 6/8: 2 beats with subdivisions
    if (ts.numerator == 6 && ts.denominator == 8) {
      beatCount = 2;
      accentPattern = [true, true];
    } else {
      beatCount = ts.numerator;
      accentPattern = List.generate(beatCount, (index) => index == 0);
    }

    state = state.copyWith(
      timeSignature: ts,
      accentBeats: beatCount,
      accentPattern: accentPattern,
    );
    _syncPlaybackConfig();
  }

  /// Set wave type
  void setWaveType(String type) {
    state = state.copyWith(waveType: type);
    _syncPlaybackConfig();
  }

  /// Set volume
  void setVolume(double volume) {
    final clampedVolume = volume.clamp(0.0, 1.0);
    state = state.copyWith(volume: clampedVolume);
    _syncPlaybackConfig();
  }

  /// Toggle accent enabled
  void toggleAccent() {
    state = state.copyWith(accentEnabled: !state.accentEnabled);
    _syncPlaybackConfig();
  }

  /// Set accent enabled state
  void setAccentEnabled(bool enabled) {
    state = state.copyWith(accentEnabled: enabled);
    _syncPlaybackConfig();
  }

  /// Set accent frequency
  void setAccentFrequency(double frequency) {
    state = state.copyWith(accentFrequency: frequency);
    _syncPlaybackConfig();
  }

  /// Set beat frequency
  void setBeatFrequency(double frequency) {
    state = state.copyWith(beatFrequency: frequency);
    _syncPlaybackConfig();
  }

  /// Set the marked-accent (cyan) cell frequency.
  void setAccentBeatFrequency(double frequency) {
    state = state.copyWith(accentBeatFrequency: frequency);
    _syncPlaybackConfig();
  }

  /// Set the relative loudness of subdivision clicks.
  void setSubdivisionGain(double gain) {
    state = state.copyWith(subdivisionGain: gain.clamp(0.5, 2.0));
    _syncPlaybackConfig();
  }

  /// Toggle synchronized haptic feedback during playback.
  void toggleHaptics() {
    setHapticsEnabled(!state.hapticsEnabled);
  }

  /// Set synchronized haptic feedback during playback. Writes through to the
  /// global haptics preference (#129) so Settings and the Sound sheet agree.
  void setHapticsEnabled(bool enabled) {
    state = state.copyWith(hapticsEnabled: enabled);
    _syncPlaybackConfig();
    if (ref.read(hapticsEnabledProvider) != enabled) {
      ref.read(hapticsEnabledProvider.notifier).set(enabled);
    }
  }

  /// Set accent pattern
  void setAccentPattern(List<bool> pattern) {
    state = state.copyWith(accentPattern: List.unmodifiable(pattern));
  }

  /// Set count-in bars (0 = off, 1-4 = number of bars to count in)
  void setCountInBars(int bars) {
    final clampedBars = bars.clamp(0, 4);
    state = state.copyWith(countInBars: clampedBars);
    _syncPlaybackConfig();
  }

  void setVisualFlashEnabled(bool enabled) {
    state = state.copyWith(visualFlashEnabled: enabled);
    _persistManualSettings();
  }

  void applyPreset(MetronomePreset preset) {
    state = state.copyWith(
      beatModes: preset.beatModes,
      activePresetId: preset.id,
      activePresetName: preset.name,
    );
    setBpm(preset.bpm, source: BpmSource.preset);
    setTimeSignature(preset.timeSignature);
    setRegularBeats(preset.subdivisions);
    setWaveType(preset.waveType);
    setAccentEnabled(preset.accentEnabled);
    setVolume(preset.volume);
    setCountInBars(preset.countInBars);
    setVisualFlashEnabled(preset.visualFlashEnabled);
    setHapticsEnabled(preset.hapticsEnabled);
  }

  void startTempoRamp(TempoRamp ramp) {
    final bpm = _tempoRampController.start(ramp);
    state = state.copyWith(
      bpm: bpm,
      bpmSource: BpmSource.tempoRamp,
      activeTempoRamp: ramp,
    );
    _rampTimer?.cancel();
    if (ramp.cadence == TempoRampCadence.seconds) {
      _rampTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        // Set up before Play: it waits for the click.
        if (!state.isPlaying) return;
        final next = _tempoRampController.onSecond(state.bpm);
        if (next != null) _applyRampBpm(next);
      });
    }
    _syncPlaybackConfig();
  }

  void stopTempoRamp() {
    _rampTimer?.cancel();
    _rampTimer = null;
    _tempoRampController.stop();
    if (state.activeTempoRamp != null) {
      state = state.copyWith(activeTempoRamp: null);
    }
  }

  void _applyRampBpm(int bpm) {
    state = state.copyWith(
      bpm: _clampBpm(bpm),
      bpmSource: BpmSource.tempoRamp,
      activeTempoRamp: _tempoRampController.activeRamp,
    );
    _syncPlaybackConfig();
  }

  /// Update accent pattern from time signature
  void updateAccentPatternFromTimeSignature() {
    state = state.copyWith(
      accentPattern: _accentPatternFor(state.timeSignature),
    );
  }

  List<bool> _accentPatternFor(TimeSignature ts) =>
      ts.numerator == 6 && ts.denominator == 8
      ? [true, true]
      : List.generate(ts.numerator, (index) => index == 0);

  /// Play test sound
  Future<void> playTest() async {
    await _audioClient.playTest();
  }

  /// Toggle play/stop
  void toggle() {
    if (state.isPlaying) {
      stop();
    } else {
      start();

      // Log analytics event when starting metronome
      AnalyticsService.logMetronomeStarted(
        bpm: state.bpm,
        timeSignature:
            '${state.timeSignature.numerator}/${state.timeSignature.denominator}',
        subdivision: state.regularBeats,
      );
    }
  }

  /// Dispose resources when the provider is destroyed
  void dispose() {
    _cleanup();
  }

  int _clampBpm(int bpm) {
    return MetronomeTempoRange.clamp(bpm);
  }

  /// Songs can hold any number; the metronome shows and plays 1 to 12.
  int _clampBeats(int count) => count.clamp(1, 12);

  Future<void> _startPlaybackSafely({required int initialTick}) async {
    final run = ++_run;
    try {
      await _ensureNotificationPermission();
      // Stopped, or started again, while the permission was being asked.
      if (run != _run || !ref.mounted || !state.isPlaying) return;
      final wait = _untilSharedBar();
      if (wait > Duration.zero) {
        await Future<void>.delayed(wait);
        if (run != _run || !ref.mounted || !state.isPlaying) return;
      }
      await _playbackClient.start(
        playbackConfig,
        onTick: _handlePlaybackTick,
        onStopped: _handlePlaybackStopped,
        initialTick: initialTick,
      );
    } catch (error) {
      debugPrint('[MetronomeNotifier] Playback start failed: $error');
      if (run != _run || !ref.mounted || !state.isPlaying) return;
      unawaited(_playbackClient.stop().catchError((Object _) {}));
      _handlePlaybackStopped(ClickStopReason.cannotStart);
    }
  }

  /// Best-effort: ask for POST_NOTIFICATIONS on Android 13+ so the foreground
  /// service notification is visible. A denied permission does NOT block
  /// playback — the service still runs. Any plugin/platform failure (e.g. no
  /// platform binding in a unit test, or a transient channel error) is
  /// swallowed here so it never prevents `_playbackClient.start(...)` from
  /// running.
  Future<void> _ensureNotificationPermission() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
    } catch (error) {
      debugPrint(
        '[MetronomeNotifier] Notification permission check failed: $error',
      );
    }
  }

  Future<void> _updatePlaybackSafely() async {
    try {
      await _playbackClient.update(playbackConfig);
    } catch (error) {
      debugPrint('[MetronomeNotifier] Playback update failed: $error');
    }
  }

  /// Every changed setting comes through here: it is saved for the next visit
  /// and sent to the engine.
  void _syncPlaybackConfig() {
    _persistManualSettings();
    if (!state.isPlaying) return;
    if (_debouncePending) return;
    _debouncePending = true;
    _debounceTimer = Timer(const Duration(milliseconds: 50), () {
      _debouncePending = false;
      unawaited(_updatePlaybackSafely());
    });
    // Also schedule a microtask to flush after the current frame,
    // so that single calls are processed promptly.
    Future<void>.microtask(() {
      if (_debounceTimer?.isActive ?? false) {
        _debounceTimer?.cancel();
        _debouncePending = false;
        unawaited(_updatePlaybackSafely());
      }
    });
  }

  void _handlePlaybackTick(MetronomePlaybackTick tick) {
    if (!state.isPlaying) return;
    var completedBars = state.completedBars;
    // -1 is a start with no tick yet; a bar of one tick is always at 0.
    if (tick.index == 0 && state.currentBeat >= 0) {
      completedBars++;
      final next = _tempoRampController.onBar(state.bpm);
      if (next != null) _applyRampBpm(next);
    }
    state = state.copyWith(
      currentBeat: tick.index,
      completedBars: completedBars,
      playbackPhase: tick.isCountIn
          ? MetronomePlaybackPhase.countIn
          : MetronomePlaybackPhase.playing,
    );
  }

  void _handlePlaybackStopped([ClickStopReason? reason]) {
    if (!ref.mounted || !state.isPlaying) return;
    _leavePlaying(MetronomeSessionCompletion.playbackError);
    // No reason: Stop in the phone's notification, which needs no message.
    if (reason == null) return;
    showGlobalSnackBar(switch (reason) {
      ClickStopReason.cannotStart => "The click couldn't start. Try again.",
      ClickStopReason.blocked =>
        'The sound is blocked. Allow sound, then press play.',
      ClickStopReason.outputLost =>
        'The sound output was lost. Press play to go on.',
      ClickStopReason.interrupted =>
        'Another app took the sound. Press play to go on.',
      ClickStopReason.stoppedBySystem =>
        'The system stopped the click. Press play to go on.',
    }, error: true);
  }

  void _cleanup() {
    _queueSync.cancelLiveSources();
    _debounceTimer?.cancel();
    _rampTimer?.cancel();
    _debounceTimer = null;
    unawaited(_playbackClient.stop());
    if (!_wakelock.isDisposed && _wakelock.isEnabled) {
      unawaited(_wakelock.disable());
    }
    _activeSession = null;
    _sessionStopwatch = null;
  }

  void _startSession() {
    final song = _following ? null : state.activeSong;
    if (song != null) {
      unawaited(
        ref
            .read(lastPracticeContextStoreProvider)
            .save(
              LastPracticeContext(
                songId: song.id,
                bandId: state.sourceBandId,
                title: song.title,
                bpm: state.bpm,
                updatedAt: DateTime.now(),
              ),
            )
            .then((_) {
              if (ref.mounted) ref.invalidate(lastPracticeContextProvider);
            })
            .catchError((Object _) {}),
      );
    }
    _sessionStopwatch = Stopwatch()..start();
    _activeSession = MetronomeSession(
      id: const Uuid().v4(),
      startedAt: DateTime.now(),
      presetId: _following ? null : state.activePresetId,
      songId: song?.id,
      songTitle: song?.title,
      setlistId: _following ? null : state.loadedSetlist?.id,
      startBpm: playbackConfig.bpm,
      usedCountIn: playbackConfig.countInBars > 0,
      usedTempoRamp: state.activeTempoRamp != null,
      usedTapTempo: state.bpmSource == BpmSource.tapTempo,
    );
  }

  void _finishSession(MetronomeSessionCompletion completion) {
    final session = _activeSession;
    final stopwatch = _sessionStopwatch;
    if (session == null || stopwatch == null) return;
    stopwatch.stop();
    AnalyticsService.logPracticeSession(
      lengthMs: stopwatch.elapsedMilliseconds,
    );
    _activeSession = null;
    _sessionStopwatch = null;
    final completedSession = MetronomeSession(
      id: session.id,
      startedAt: session.startedAt,
      endedAt: DateTime.now(),
      presetId: session.presetId,
      songId: session.songId,
      songTitle: session.songTitle,
      setlistId: session.setlistId,
      startBpm: session.startBpm,
      endBpm: _following ? playbackConfig.bpm : state.bpm,
      elapsedSeconds: stopwatch.elapsed.inSeconds,
      barCount: state.completedBars,
      usedTapTempo: session.usedTapTempo,
      usedTempoRamp: session.usedTempoRamp || state.activeTempoRamp != null,
      usedCountIn: session.usedCountIn,
      completion: completion,
    );
    unawaited(_saveSessionSafely(completedSession));
  }

  Future<void> _saveSessionSafely(MetronomeSession session) async {
    if (ref.read(isDemoUserProvider)) return;
    try {
      await _sessionRepository.save(session);
    } catch (error) {
      debugPrint('Unable to persist metronome session: $error');
    }
  }

  void _persistManualSettings() {
    // The tempo and the bar of a song belong to that song; the tempo of a ramp
    // is only passing by.
    final ownBar =
        state.activeSong == null &&
        state.bpmSource != BpmSource.song &&
        state.bpmSource != BpmSource.setlist;
    unawaited(
      _saveManualSettingsSafely(<String, dynamic>{
        if (ownBar && state.bpmSource != BpmSource.tempoRamp) 'bpm': state.bpm,
        if (ownBar) ...{
          'timeSignature': state.timeSignature.displayName,
          'accentBeats': state.accentBeats,
          'regularBeats': state.regularBeats,
          'beatModes': beatModesToJson(state.beatModes),
        },
        'waveType': state.waveType,
        'volume': state.volume,
        'accentEnabled': state.accentEnabled,
        'accentFrequency': state.accentFrequency,
        'beatFrequency': state.beatFrequency,
        'accentBeatFrequency': state.accentBeatFrequency,
        'subdivisionGain': state.subdivisionGain,
        'countInBars': state.countInBars,
        'hapticsEnabled': state.hapticsEnabled,
        'visualFlashEnabled': state.visualFlashEnabled,
      }),
    );
  }

  Future<void> _saveManualSettingsSafely(Map<String, dynamic> settings) async {
    try {
      await _preferences.saveManualSettings(settings);
    } catch (error) {
      debugPrint('Unable to persist metronome settings: $error');
    }
  }
}

/// NotifierProvider for metronome state management
final metronomeProvider = NotifierProvider<MetronomeNotifier, MetronomeState>(
  () {
    return MetronomeNotifier();
  },
);

/// The metronome holds a copy of the loaded song. When [songs] (the live
/// library) has a newer save with different sections, returns the copy with those sections;
/// tempo and other metronome-side edits stay. Null when nothing changed.
Song? withFreshSections(Song active, List<Song> songs) {
  final fresh = songs.where((song) => song.id == active.id).firstOrNull;
  // Only a newer save: an older library snapshot must not undo the copy.
  if (fresh == null ||
      !fresh.updatedAt.isAfter(active.updatedAt) ||
      // By content: two sections are == as soon as their ids are.
      jsonEncode(fresh.sections) == jsonEncode(active.sections)) {
    return null;
  }
  return active.copyWith(sections: fresh.sections);
}
