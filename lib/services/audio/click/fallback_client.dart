import 'dart:async';

import 'package:flutter/foundation.dart'
    show VoidCallback, debugPrint, protected;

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

class FlutterMetronomePlaybackClient implements MetronomePlaybackClient {
  FlutterMetronomePlaybackClient({
    required this._audioClient,
    required this._hapticsClient,
    WallClockScheduler? scheduler,
  }) : _scheduler = scheduler ?? WallClockScheduler();

  final MetronomeAudioClient _audioClient;
  final MetronomeHapticsClient _hapticsClient;

  final WallClockScheduler _scheduler;
  MetronomePlaybackConfig? _config;
  MetronomePlaybackTickCallback? _onTick;
  int _tickIndex = -1;
  int _countInTicks = 0;
  int _consecutiveErrors = 0;

  /// What is playing, for a client built on this one.
  @protected
  MetronomePlaybackConfig? get playbackConfig => _config;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    VoidCallback? onStopped,
    int initialTick = -1,
  }) async {
    await _audioClient.initialize();
    _config = config;
    _onTick = onTick;
    _tickIndex = initialTick;
    _countInTicks = 0;
    _scheduler.start(config.interval, _handleTick);
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) async {
    _config = config;
    // Swap interval in place: restarting the scheduler here reset the phase, so
    // the next click fired a full interval after any button tap — an audible
    // pause (worst at slow tempos) that read as playback "freezing". `_tickIndex`
    // lives on this client, so the beat sequence stays continuous.
    if (_onTick != null) {
      _scheduler.updateInterval(config.interval);
    }
  }

  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async {
    _config = config;
    _tickIndex = -1;
    _countInTicks = config.countInBars * config.totalTicks;
    if (_onTick != null) {
      _scheduler.start(config.interval, _handleTick);
    }
  }

  @override
  Future<void> stop() async {
    _scheduler.stop();
    _onTick = null;
  }

  @override
  void dispose() {
    unawaited(stop());
    _scheduler.dispose();
    _consecutiveErrors = 0;
  }

  void _handleTick() {
    try {
      final config = _config;
      final onTick = _onTick;
      if (config == null || onTick == null) return;

      // The scheduler skips (not replays) ticks missed during event-loop
      // stalls; jump the beat position by the same amount so it stays true
      // to wall time — playing only the current tick, never a burst.
      final skipped = _scheduler.lastSkippedTicks;
      _tickIndex = (_tickIndex + 1 + skipped) % config.totalTicks;
      final tick = config.tickForIndex(_tickIndex);

      // Count-in logic: skip audio playback during count-in bars
      final countInTotalTicks = config.countInBars * config.totalTicks;
      if (skipped > 0 && _countInTicks < countInTotalTicks) {
        _countInTicks += skipped;
      }
      if (_countInTicks < countInTotalTicks) {
        // During count-in: fire haptics but skip audio
        if (config.hapticsEnabled && tick.shouldPlay) {
          final beatIndex = tick.beatIndex;
          final subdivisionIndex = tick.subdivisionIndex;
          if (subdivisionIndex > 0) {
            _hapticsClient.tick();
          } else {
            final mode =
                (beatIndex < config.beatModes.length &&
                    subdivisionIndex < config.beatModes[beatIndex].length)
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
        _countInTicks++;
        onTick(tick);
        _consecutiveErrors = 0;
        return;
      }

      // Normal playback (after count-in)
      if (tick.shouldPlay) {
        if (config.hapticsEnabled) {
          final beatIndex = tick.beatIndex;
          final subdivisionIndex = tick.subdivisionIndex;
          if (subdivisionIndex > 0) {
            _hapticsClient.tick();
          } else {
            final mode =
                (beatIndex < config.beatModes.length &&
                    subdivisionIndex < config.beatModes[beatIndex].length)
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
        unawaited(
          _audioClient.playClick(
            isAccent: tick.isMainBeat,
            waveType: config.waveType,
            volume: (config.volume * tick.gain).clamp(0.0, 1.0),
            accentFrequency: tick.frequency,
            beatFrequency: tick.frequency,
          ),
        );
      }

      onTick(tick);
      _consecutiveErrors = 0;
    } catch (error, stackTrace) {
      _consecutiveErrors++;
      debugPrint(
        '[MetronomePlayback] tick error ($_consecutiveErrors consecutive): $error\n$stackTrace',
      );
    }
  }
}
