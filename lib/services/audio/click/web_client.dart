import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show VoidCallback;

import '../web_audio_engine.dart';
import 'contract.dart';
import 'fallback_client.dart';

/// Web metronome audio client backed by the browser Web Audio API.
///
/// On web, `flutter_soloud` (used by [AudioEngineMetronomeAudioClient]) is
/// unreliable and produces no sound without a dedicated
/// SoLoud web worker setup. This client routes clicks through the lightweight,
/// browser-safe [AudioEngine] instead, which lazily creates an `AudioContext`
/// on the first click (after a user gesture).
class WebAudioMetronomeAudioClient implements MetronomeAudioClient {
  WebAudioMetronomeAudioClient();

  final AudioEngine _engine = AudioEngine();

  /// Creates the AudioContext now (no awaits inside initialize) and returns it.
  Object? audioContextForBacking() {
    unawaited(_engine.initialize());
    return _engine.audioContext;
  }

  @override
  Future<void> initialize() => _engine.initialize();

  @override
  Future<void> preWarmPlayers() => _engine.preWarmPlayers();

  @override
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) {
    return _engine.playClick(
      isAccent: isAccent,
      waveType: waveType,
      volume: volume,
      accentFrequency: accentFrequency,
      beatFrequency: beatFrequency,
    );
  }

  @override
  Future<void> playTest() => _engine.playTest();

  @override
  Future<void> dispose() async => _engine.dispose();

  /// Direct engine access for the lookahead playback client.
  AudioEngine get engine => _engine;
}

/// Audio client that plays nothing — used by [WebAudioLookaheadPlaybackClient]
/// so the inherited tick handler keeps driving UI/haptics/count-in while the
/// audio is scheduled ahead on the AudioContext clock instead.
class _MutedMetronomeAudioClient implements MetronomeAudioClient {
  @override
  Future<void> initialize() async {}

  @override
  Future<void> preWarmPlayers() async {}

  @override
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) async {}

  @override
  Future<void> playTest() async {}

  @override
  Future<void> dispose() async {}
}

/// Web playback client: UI/haptics/count-in ride the (skip-safe)
/// [WallClockScheduler] via the base class with a muted audio client, while
/// the actual clicks are scheduled ahead of time on the AudioContext clock —
/// immune to Dart timer jitter and tab throttling (#152).
class WebAudioLookaheadPlaybackClient extends FlutterMetronomePlaybackClient {
  WebAudioLookaheadPlaybackClient({
    required WebAudioMetronomeAudioClient webAudioClient,
    required super.hapticsClient,
    super.scheduler,
    double? Function()? clock,
  }) : _webAudio = webAudioClient,
       _clock = clock ?? (() => webAudioClient.engine.currentContextTime),
       super(audioClient: _MutedMetronomeAudioClient());

  final WebAudioMetronomeAudioClient _webAudio;
  final double? Function() _clock;
  Timer? _pumpTimer;
  double _epochSeconds = 0;
  double _tickIntervalSeconds = 0;
  int _gridTickNumber = 0;
  int _audioTickIndex = -1;
  int _audioTickNumber = 0;

  /// False from a stop until the next start anchors a new grid. The backing
  /// engine times its bars with [barTimeSeconds]; on the previous session's
  /// grid it would launch a pad at a bar that is long gone.
  bool _anchored = false;

  static const Duration _pumpInterval = Duration(milliseconds: 100);

  double get epochSeconds => _epochSeconds;
  double get tickIntervalSeconds => _tickIntervalSeconds;
  int get ticksPerBar => playbackConfig?.totalTicks ?? 0;

  /// AudioContext time of the first tick of a transport bar, including count-in.
  double barTimeSeconds(int bar) => _anchored
      ? epochSeconds + bar * ticksPerBar * tickIntervalSeconds
      : epochSeconds;

  double get lookaheadSeconds => max(3, 2 * ticksPerBar * tickIntervalSeconds);

  double get _nextAudioTime =>
      epochSeconds + _gridTickNumber * tickIntervalSeconds;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    VoidCallback? onStopped,
    int initialTick = -1,
  }) async {
    await _webAudio.initialize();
    await super.start(
      config,
      onTick: onTick,
      onStopped: onStopped,
      initialTick: initialTick,
    );
    _audioTickIndex = initialTick;
    _audioTickNumber = 0;
    _anchorNextTick(config);
    _pumpTimer?.cancel();
    _pumpTimer = Timer.periodic(_pumpInterval, (_) => _pump());
    _pump();
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) async {
    final interval = config.interval.inMicroseconds / 1e6;
    if (interval != tickIntervalSeconds) {
      final nextAudioTime = _nextAudioTime;
      _tickIntervalSeconds = interval;
      _epochSeconds = nextAudioTime - _gridTickNumber * interval;
    }
    await super.update(config);
  }

  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async {
    // Read on the old grid, before the base class swaps in the new config.
    final nextBar = _barAfter(_clock() ?? 0);
    _webAudio.engine.cancelScheduled();
    await super.resetPhase(config);
    _audioTickIndex = -1;
    // Mirror the base class: resetPhase treats the count-in as consumed.
    _audioTickNumber = config.countInBars * config.totalTicks;
    _anchorNextTick(config, firstBar: nextBar);
  }

  /// The bar after the one playing at [contextTime], or 0 with no grid.
  int _barAfter(double contextTime) {
    final barSeconds = ticksPerBar * tickIntervalSeconds;
    if (!_anchored || barSeconds <= 0) return 0;
    return max(0, ((contextTime - epochSeconds) / barSeconds).floor() + 1);
  }

  @override
  Future<void> stop() async {
    _pumpTimer?.cancel();
    _pumpTimer = null;
    _webAudio.engine.cancelScheduled();
    await super.stop();
    // Only now: the transport sends its own stop while this await is pending,
    // and that command must still resolve on the grid it was playing on.
    _anchored = false;
  }

  @override
  void dispose() {
    _pumpTimer?.cancel();
    _pumpTimer = null;
    super.dispose();
  }

  /// Puts the next tick on the downbeat of bar [firstBar]. A phase reset
  /// (Next song, the tab coming back) keeps counting bars: the backing
  /// transport queues its launches by the metronome's running bar count, and a
  /// grid back at bar 0 left every queued pad that many bars in the future.
  void _anchorNextTick(MetronomePlaybackConfig config, {int firstBar = 0}) {
    final contextTime = _clock() ?? 0;
    _tickIntervalSeconds = config.interval.inMicroseconds / 1e6;
    _gridTickNumber = firstBar * config.totalTicks;
    _epochSeconds =
        contextTime +
        tickIntervalSeconds -
        _gridTickNumber * tickIntervalSeconds;
    _anchored = true;
  }

  void _pump() {
    final config = playbackConfig;
    if (config == null || config.totalTicks <= 0) return;
    final engine = _webAudio.engine;
    final contextTime = _clock();
    if (contextTime == null) return;
    if (tickIntervalSeconds <= 0) return;

    final horizon = contextTime + lookaheadSeconds;
    final countInTotal = config.countInBars * config.totalTicks;
    while (_nextAudioTime < horizon) {
      _audioTickIndex = (_audioTickIndex + 1) % config.totalTicks;
      // If the pump itself was throttled past this tick's moment, advance the
      // position without scheduling audio (the UI scheduler skips too).
      final missed = _nextAudioTime < contextTime;
      if (!missed && _audioTickNumber >= countInTotal) {
        final tick = config.tickForIndex(_audioTickIndex);
        if (tick.shouldPlay) {
          engine.scheduleClick(
            atTime: _nextAudioTime,
            waveType: config.waveType,
            volume: (config.volume * tick.gain).clamp(0.0, 1.0),
            frequency: tick.frequency,
          );
        }
      }
      _audioTickNumber++;
      _gridTickNumber++;
    }
  }
}
