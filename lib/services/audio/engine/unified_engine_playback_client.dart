import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../../models/beat_mode.dart';
import '../../../providers/metronome_runtime_providers.dart'
    show
        MetronomeHapticsClient,
        MetronomePlaybackClient,
        MetronomePlaybackConfig,
        MetronomePlaybackTick,
        MetronomePlaybackTickCallback;
import '../click/contract.dart' show ClickStopReason, ClickStoppedCallback;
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
/// Audio is rendered ahead of time by the scheduler, which keeps the one list
/// of ticks. [WallClockScheduler] only wakes this client when the next of them
/// is heard, to show and vibrate it. The UI tick path NEVER plays audio.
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
      onOutputLost: () => _fail(ClickStopReason.outputLost),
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
  ClickStoppedCallback? _onStopped;

  /// Tells a tick that waits for a late output that its click has stopped.
  int _session = 0;

  int _countInBars = 0;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    ClickStoppedCallback? onStopped,
    int initialTick = -1,
  }) async {
    final session = ++_session;
    // Taking over from a click that still plays: two streams would both sound.
    if (_onTick != null) {
      _uiScheduler.stop();
      _onTick = null;
      await _scheduler.stop();
      if (session != _session) return;
    }
    _config = config;
    _onStopped = onStopped;
    // Taking over in the middle of a bar does not count in again.
    _countInBars = initialTick < 0 ? config.countInBars : 0;

    final started = await _scheduler.start(
      renderConfigFromPlayback(config),
      firstTick: initialTick + 1,
    );
    if (session != _session) return;
    if (!started) return _fail(ClickStopReason.cannotStart);
    _onTick = onTick;
    _uiScheduler.start(config.interval, _handleUiTick, first: Duration.zero);
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) async =>
      _change(config, newBar: false);

  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async =>
      _change(config, newBar: true);

  void _change(MetronomePlaybackConfig config, {required bool newBar}) {
    // What was heard before the change is told before it.
    if (_onTick != null) _reportHeard();
    _config = config;
    if (newBar) _countInBars = 0;
    _scheduler.update(renderConfigFromPlayback(config), newBar: newBar);
    if (_onTick != null) _aimReport();
  }

  @override
  Future<void> stop() async {
    _session++;
    _uiScheduler.stop();
    _onTick = null;
    _onStopped = null;
    await _scheduler.stop();
  }

  @override
  void dispose() {
    unawaited(stop());
    _uiScheduler.dispose();
  }

  /// Stops and tells the owner, or it shows a beat that nobody hears.
  void _fail(ClickStopReason reason) {
    final onStopped = _onStopped;
    unawaited(stop());
    onStopped?.call(reason);
  }

  /// Visual-only: the scheduler has played the sound.
  void _handleUiTick() {
    _reportHeard();
    if (_onTick != null) _aimReport();
  }

  void _aimReport() {
    final wait = _scheduler.untilNextTick;
    // Slow ticks can lie beyond what is rendered: look again after a chunk.
    _uiScheduler.retarget(
      wait == null
          ? _scheduler.chunk
          : wait > Duration.zero
          ? wait
          : Duration.zero,
    );
  }

  void _reportHeard() {
    final number = _scheduler.takeHeardTick();
    final config = _config;
    if (number == null || config == null) return;
    final tick = config.tickForIndex(
      number,
      isCountIn: number ~/ config.totalTicks < _countInBars,
    );
    if (config.outputDelayMs == 0) return _report(tick);
    final session = _session;
    Timer(Duration(milliseconds: config.outputDelayMs), () {
      if (session == _session) _report(tick);
    });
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
