import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback, debugPrint;

import '../../../models/beat_mode.dart';
import '../../../providers/metronome_runtime_providers.dart'
    show
        MetronomeHapticsClient,
        MetronomePlaybackClient,
        MetronomePlaybackConfig,
        MetronomePlaybackTick,
        MetronomePlaybackTickCallback;
import '../wall_clock_scheduler.dart';
import 'metronome_scheduler.dart';
import 'pcm_click_renderer.dart';
import 'render_config_mapper.dart';
import 'sinks/soloud_sink.dart';

/// Unified metronome playback client that drives audio through the new
/// sample-accurate engine ([MetronomeScheduler] + [PcmClickRenderer] +
/// [NativeSoLoudSink]) while keeping the existing [MetronomePlaybackClient]
/// surface (`start/update/resetPhase/stop/dispose`).
///
/// Audio and visuals are decoupled:
///   - Audio is rendered ahead of time by the scheduler/sink (sample accurate).
///   - The visual `onTick` is driven by a separate [WallClockScheduler] at
///     `config.interval`, mirroring `FlutterMetronomePlaybackClient`'s
///     index/count-in bookkeeping (including haptics, fired via the optional
///     [MetronomeHapticsClient]). The UI tick path NEVER plays audio.
///
/// The click itself has no other beat to be early for, so for a late output
/// ([MetronomePlaybackConfig.outputDelayMs]) only the tick and its haptics
/// wait. SoLoud follows the system's default output by itself.
///
/// The SoLoud engine is shared (see `SoLoudHost`); the sink only owns its
/// stream, so stopping the click leaves other players' sources alive.
class UnifiedEnginePlaybackClient implements MetronomePlaybackClient {
  UnifiedEnginePlaybackClient({
    PcmClickRenderer? renderer,
    NativeSoLoudSink? sink,
    this.haptics,
    int sampleRate = 48000,
    WallClockScheduler? uiScheduler,
    int Function()? clockMicros,
  }) : _sampleRate = sampleRate,
       _uiScheduler = uiScheduler ?? WallClockScheduler(),
       _renderer = renderer ?? PcmClickRenderer(sampleRate: sampleRate),
       _sink = sink ?? NativeSoLoudSink() {
    _scheduler = MetronomeScheduler(
      sink: _sink,
      renderer: _renderer,
      sampleRate: _sampleRate,
      clockMicros: clockMicros,
    );
  }

  final int _sampleRate;
  final PcmClickRenderer _renderer;
  final NativeSoLoudSink _sink;

  /// Optional haptics client. When non-null, [_handleUiTick] fires haptics
  /// mirroring `FlutterMetronomePlaybackClient._handleTick`'s logic.
  final MetronomeHapticsClient? haptics;
  late final MetronomeScheduler _scheduler;

  final WallClockScheduler _uiScheduler;

  MetronomePlaybackConfig? _config;
  MetronomePlaybackTickCallback? _onTick;
  VoidCallback? _onStopped;

  /// Tells a tick that waits for a late output that its click has stopped.
  int _session = 0;

  int _tickIndex = -1;
  int _countInTicks = 0;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    VoidCallback? onStopped,
    int initialTick = -1,
  }) async {
    _session++;
    // Taking over from a click that still plays: two streams would both sound.
    if (_onTick != null) {
      _uiScheduler.stop();
      await _scheduler.stop();
    }
    _config = config;
    _onTick = onTick;
    _onStopped = onStopped;
    _tickIndex = initialTick;
    _countInTicks = 0;

    await _scheduler.start(renderConfigFromPlayback(config));
    _startUiTick(config);
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) async {
    final old = _config;
    _config = config;
    _scheduler.update(renderConfigFromPlayback(config));
    // For another delay the next tick waits longer or shorter; the beat runs on.
    final onlyDelay =
        old != null &&
        old.outputDelayMs != config.outputDelayMs &&
        old.interval == config.interval &&
        old.totalTicks == config.totalTicks;
    if (_onTick != null && !onlyDelay) {
      _startUiTick(config);
    }
  }

  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async {
    _config = config;
    _tickIndex = -1;
    _countInTicks = config.countInBars * config.totalTicks;
    _scheduler.update(renderConfigFromPlayback(config));
    if (_onTick != null) {
      _startUiTick(config);
    }
  }

  @override
  Future<void> stop() async {
    _session++;
    _uiScheduler.stop();
    await _scheduler.stop();
    final onStopped = _onStopped;
    _onTick = null;
    onStopped?.call();
  }

  @override
  void dispose() {
    unawaited(stop());
    _uiScheduler.dispose();
  }

  void _startUiTick(MetronomePlaybackConfig config) {
    _uiScheduler.start(config.interval, _handleUiTick);
  }

  /// Visual-only tick. Mirrors `FlutterMetronomePlaybackClient._handleTick`
  /// index/count-in bookkeeping and haptics firing, but performs NO audio
  /// playback (audio is owned by the scheduler/sink).
  void _handleUiTick() {
    try {
      final config = _config;
      if (config == null || _onTick == null) return;

      final total = config.totalTicks;
      if (total <= 0) return;
      // The scheduler jumps past targets missed during a stall rather than
      // replaying them; advance the beat index by the same amount or the
      // animation falls permanently behind the (sample-accurate) audio.
      final skipped = _uiScheduler.lastSkippedTicks;
      _tickIndex = (_tickIndex + 1 + skipped) % total;
      final base = config.tickForIndex(_tickIndex);

      final countInTotalTicks = config.countInBars * total;
      final isCountIn = _countInTicks < countInTotalTicks;
      if (isCountIn) {
        // Count skipped ticks too, else a stall stretches the count-in past
        // its bar.
        _countInTicks += 1 + skipped;
      }
      if (config.outputDelayMs == 0) {
        _report(base);
      } else {
        final session = _session;
        Timer(Duration(milliseconds: config.outputDelayMs), () {
          if (session == _session) _report(base);
        });
      }
    } catch (error, stackTrace) {
      debugPrint('[UnifiedEngine] ui tick error: $error\n$stackTrace');
    }
  }

  /// Shows and vibrates [tick], at the moment it is heard.
  void _report(MetronomePlaybackTick tick) {
    try {
      _fireHaptics(_config!, tick);
      _onTick?.call(tick);
    } catch (error, stackTrace) {
      debugPrint('[UnifiedEngine] ui tick error: $error\n$stackTrace');
    }
  }

  /// Mirrors `FlutterMetronomePlaybackClient._handleTick`'s haptics
  /// conditions: only when `config.hapticsEnabled` and the tick
  /// `shouldPlay`; subdivision ticks get a light `tick()`, main-beat ticks
  /// are dispatched by `BeatMode` (accent/normal/silent). Fires regardless of
  /// count-in, same as the legacy client.
  void _fireHaptics(
    MetronomePlaybackConfig config,
    MetronomePlaybackTick tick,
  ) {
    final client = haptics;
    if (client == null || !config.hapticsEnabled || !tick.shouldPlay) {
      return;
    }
    final beatIndex = tick.beatIndex;
    final subdivisionIndex = tick.subdivisionIndex;
    if (subdivisionIndex > 0) {
      client.tick();
      return;
    }
    final mode =
        (beatIndex < config.beatModes.length &&
            subdivisionIndex < config.beatModes[beatIndex].length)
        ? config.beatModes[beatIndex][subdivisionIndex]
        : BeatMode.normal;
    switch (mode) {
      case BeatMode.accent:
        client.heavyClick();
      case BeatMode.normal:
        client.mediumClick();
      case BeatMode.silent:
        break;
    }
  }
}
