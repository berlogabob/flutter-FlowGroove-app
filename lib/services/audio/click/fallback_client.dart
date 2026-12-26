import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint, protected;

import '../../../models/beat_mode.dart';
import '../metronome_audio_engine.dart';
import '../wall_clock_scheduler.dart';
import 'contract.dart';

class AudioEngineMetronomeAudioClient implements MetronomeAudioClient {
  AudioEngineMetronomeAudioClient();

  @override
  Future<void> initialize() {
    return MetronomeAudioEngine.instance.init();
  }

  @override
  Future<void> preWarmPlayers() {
    return MetronomeAudioEngine.instance.init();
  }

  @override
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) {
    return MetronomeAudioEngine.instance.playClick(
      isAccent: isAccent,
      volume: volume,
      frequency: accentFrequency ?? beatFrequency,
    );
  }

  @override
  Future<void> playTest() {
    return MetronomeAudioEngine.instance.playClick(
      isAccent: false,
      volume: 0.8,
      frequency: 800,
    );
  }

  @override
  Future<void> dispose() {
    return MetronomeAudioEngine.instance.dispose();
  }
}

/// The number of the grid tick nearest to the one that was due in [planned],
/// but never one that is over. All in one unit; [elapsed] is the age of the
/// grid.
int gridTickNear({
  required double elapsed,
  required double planned,
  required double interval,
}) => [
  0,
  ((elapsed + planned) / interval).round(),
  (elapsed / interval).ceil(),
].reduce(max);

/// The click timed in Dart, and what the browser's click shares with it.
///
/// Ticks are numbered through the bars, `bar * totalTicks + place in the bar`.
class FlutterMetronomePlaybackClient implements MetronomePlaybackClient {
  FlutterMetronomePlaybackClient({
    required this._audioClient,
    required this._hapticsClient,
    WallClockScheduler? scheduler,
  }) : scheduler = scheduler ?? WallClockScheduler();

  final MetronomeAudioClient _audioClient;
  final MetronomeHapticsClient _hapticsClient;

  @protected
  final WallClockScheduler scheduler;

  /// The number of the next tick to play.
  @protected
  int nextTick = 0;

  MetronomePlaybackConfig? _config;
  MetronomePlaybackTickCallback? _onTick;
  ClickStoppedCallback? _onStopped;
  int _countInBars = 0;
  int _failedClicks = 0;

  // Bumped by start and stop: a start that waited across one of them ends.
  int _session = 0;

  /// What is playing, for a client built on this one.
  @protected
  MetronomePlaybackConfig? get playbackConfig => _config;

  @protected
  bool get isPlaying => _onTick != null;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    ClickStoppedCallback? onStopped,
    int initialTick = -1,
  }) async {
    final session = ++_session;
    _config = config;
    _onStopped = onStopped;
    try {
      await _audioClient.initialize();
      if (session != _session) return;
      if (!canPlay) throw StateError('no sound output');
    } on Object catch (error) {
      debugPrint('[MetronomePlayback] start failed: $error');
      if (session == _session) fail(ClickStopReason.cannotStart);
      return;
    }
    _onTick = onTick;
    // Taking over in the middle of a bar does not count in again.
    _countInBars = initialTick < 0 ? _config!.countInBars : 0;
    _failedClicks = 0;
    play(from: initialTick + 1);
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) async {
    final old = _config;
    _config = config;
    if (isPlaying && old != null) change(old, config);
  }

  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async {
    _config = config;
    _countInBars = 0;
    if (isPlaying) play();
  }

  @override
  Future<void> stop() async {
    _session++;
    _onTick = null;
    _onStopped = null;
    silence();
  }

  @override
  void dispose() {
    unawaited(stop());
    scheduler.dispose();
  }

  /// Whether there is anything to play on, once the audio client is ready.
  @protected
  bool get canPlay => true;

  /// Plays from tick [from] at once; without it, from a new bar one tick from
  /// now. A shared grid decides both itself.
  @protected
  void play({int? from}) {
    final config = _config!;
    nextTick = from ?? 0;
    scheduler.start(
      config.interval,
      _handleTick,
      first: from == null ? null : Duration.zero,
    );
    if (config.grid != null) _joinGrid(Duration.zero);
  }

  /// Goes on with [config] from the next tick, which stays where it was.
  @protected
  void change(MetronomePlaybackConfig old, MetronomePlaybackConfig config) {
    final due = scheduler.untilNext;
    nextTick = renumbered(nextTick, old, config);
    // Swap interval in place: restarting the scheduler here reset the phase, so
    // the next click fired a full interval after any button tap — an audible
    // pause (worst at slow tempos) that read as playback "freezing".
    scheduler.updateInterval(config.interval);
    if (movesGrid(old, config)) {
      _joinGrid(due < config.interval ? due : config.interval);
    }
  }

  @protected
  void silence() => scheduler.stop();

  /// Stops and tells the owner, or it shows a beat that nobody hears.
  @protected
  void fail(ClickStopReason reason) {
    final onStopped = _onStopped;
    unawaited(stop());
    onStopped?.call(reason);
  }

  /// [tick] when bars have another length: the same place in the same bar, or
  /// the next bar when that place is gone.
  @protected
  static int renumbered(
    int tick,
    MetronomePlaybackConfig old,
    MetronomePlaybackConfig config,
  ) {
    final place = tick % old.totalTicks;
    final bar = tick ~/ old.totalTicks;
    return place < config.totalTicks
        ? bar * config.totalTicks + place
        : (bar + 1) * config.totalTicks;
  }

  @protected
  static bool movesGrid(
    MetronomePlaybackConfig old,
    MetronomePlaybackConfig config,
  ) =>
      config.grid != null &&
      (old.grid?.startMs != config.grid!.startMs ||
          old.outputDelayMs != config.outputDelayMs ||
          old.exactIntervalMicros != config.exactIntervalMicros ||
          old.totalTicks != config.totalTicks);

  @protected
  MetronomePlaybackTick tickAt(int number) {
    final config = _config!;
    return config.tickForIndex(
      number,
      isCountIn: number ~/ config.totalTicks < _countInBars,
    );
  }

  /// Puts the next tick on the shared grid, near the one due in [planned].
  void _joinGrid(Duration planned) {
    final config = _config!;
    final grid = config.grid!;
    final interval = config.exactIntervalMicros;
    // What is played now is heard that much later.
    final elapsed =
        (grid.nowMs() + config.outputDelayMs - grid.startMs) * 1000.0;
    nextTick = gridTickNear(
      elapsed: elapsed,
      planned: planned.inMicroseconds.toDouble(),
      interval: interval,
    );
    scheduler.retarget(
      Duration(microseconds: (nextTick * interval - elapsed).round()),
    );
  }

  void _handleTick() {
    // The scheduler skips (not replays) ticks missed during event-loop
    // stalls; jump the beat position by the same amount so it stays true
    // to wall time — playing only the current tick, never a burst.
    nextTick += scheduler.lastSkippedTicks;
    final tick = tickAt(nextTick++);
    if (tick.shouldPlay) unawaited(_playClick(tick));
    final config = _config!;
    if (config.outputDelayMs == 0) {
      report(tick);
    } else {
      final session = _session;
      Timer(Duration(milliseconds: config.outputDelayMs), () {
        if (session == _session) report(tick);
      });
    }
    if (isPlaying && config.grid != null && nextTick % config.totalTicks == 0) {
      _joinGrid(config.interval);
    }
  }

  Future<void> _playClick(MetronomePlaybackTick tick) async {
    final session = _session;
    final config = _config!;
    try {
      await _audioClient.playClick(
        isAccent: tick.isMainBeat,
        waveType: config.waveType,
        volume: (config.volume * tick.gain).clamp(0.0, 1.0),
        accentFrequency: tick.frequency,
        beatFrequency: tick.frequency,
      );
      if (session == _session) _failedClicks = 0;
    } on Object catch (error) {
      debugPrint('[MetronomePlayback] click failed: $error');
      // One lost click is a hiccup, three in a row are no sound.
      if (session == _session && ++_failedClicks == 3) {
        fail(ClickStopReason.outputLost);
      }
    }
  }

  /// Shows and vibrates [tick], at the moment it is heard.
  @protected
  void report(MetronomePlaybackTick tick) {
    try {
      _vibrate(tick);
      _onTick?.call(tick);
    } catch (error, stackTrace) {
      debugPrint('[MetronomePlayback] tick error: $error\n$stackTrace');
    }
  }

  void _vibrate(MetronomePlaybackTick tick) {
    final config = _config!;
    if (!config.hapticsEnabled || !tick.shouldPlay) return;
    final MetronomePlaybackTick(:beatIndex, :subdivisionIndex) = tick;
    if (subdivisionIndex > 0) return _hapticsClient.tick();
    final mode =
        beatIndex < config.beatModes.length &&
            subdivisionIndex < config.beatModes[beatIndex].length
        ? config.beatModes[beatIndex][subdivisionIndex]
        : BeatMode.normal;
    switch (mode) {
      case BeatMode.accent:
        _hapticsClient.heavyClick();
      case BeatMode.normal:
        _hapticsClient.mediumClick();
      case BeatMode.silent:
        break;
    }
  }
}
