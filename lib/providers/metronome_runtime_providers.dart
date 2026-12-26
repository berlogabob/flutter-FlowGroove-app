import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        VoidCallback,
        debugPrint,
        defaultTargetPlatform,
        kIsWeb,
        protected;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/beat_mode.dart';
import '../models/metronome_state.dart';
import '../services/audio/backing_engine.dart';
import '../services/audio/engine/unified_engine_playback_client.dart';
import '../services/audio/metronome_audio_engine.dart';
import '../services/audio/seq/sequencer_metronome_client.dart';
import '../services/audio/soloud_host.dart';
import '../services/audio/wall_clock_scheduler.dart';
import '../services/audio/web_audio_engine.dart';
import 'sequencer_providers.dart';

abstract class MetronomeAudioClient {
  Future<void> initialize();

  Future<void> preWarmPlayers();

  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  });

  Future<void> playTest();

  Future<void> dispose();
}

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

abstract class MetronomeHapticsClient {
  void heavyClick();
  void mediumClick();
  void tick();
  void lightImpact();
}

class SystemMetronomeHapticsClient implements MetronomeHapticsClient {
  @override
  void heavyClick() {
    unawaited(_runHeavyClick());
  }

  Future<void> _runHeavyClick() async {
    try {
      await HapticFeedback.heavyImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] heavyClick failed: $error');
    }
  }

  @override
  void mediumClick() {
    unawaited(_runMediumClick());
  }

  Future<void> _runMediumClick() async {
    try {
      await HapticFeedback.mediumImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] mediumClick failed: $error');
    }
  }

  @override
  void tick() {
    unawaited(_runTick());
  }

  Future<void> _runTick() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] tick failed: $error');
    }
  }

  @override
  void lightImpact() {
    unawaited(_runLightImpact());
  }

  Future<void> _runLightImpact() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (error) {
      debugPrint('[MetronomeHaptics] lightImpact failed: $error');
    }
  }
}

final metronomeAudioClientProvider = Provider<MetronomeAudioClient>((ref) {
  // Web has no working flutter_soloud path; use the Web Audio API engine.
  final MetronomeAudioClient client = kIsWeb
      ? WebAudioMetronomeAudioClient()
      : AudioEngineMetronomeAudioClient();
  ref.onDispose(client.dispose);
  return client;
});

final metronomeHapticsProvider = Provider<MetronomeHapticsClient>((ref) {
  return SystemMetronomeHapticsClient();
});

typedef MetronomePlaybackTickCallback = void Function(
  MetronomePlaybackTick tick,
);

class MetronomePlaybackTick {
  const MetronomePlaybackTick({
    required this.index,
    required this.beatIndex,
    required this.subdivisionIndex,
    required this.isMainBeat,
    required this.shouldPlay,
    required this.frequency,
    this.gain = 1.0,
    this.isCountIn = false,
  });

  final int index;
  final int beatIndex;
  final int subdivisionIndex;
  final bool isMainBeat;
  final bool shouldPlay;
  final double frequency;
  final double gain;
  final bool isCountIn;
}

class MetronomePlaybackConfig {
  const MetronomePlaybackConfig({
    required this.bpm,
    required this.accentBeats,
    required this.regularBeats,
    required this.beatModes,
    required this.waveType,
    required this.volume,
    required this.accentEnabled,
    required this.accentFrequency,
    required this.beatFrequency,
    required this.accentBeatFrequency,
    required this.hapticsEnabled,
    this.exactBpm,
    this.subdivisionGain = 1.4,
    this.countInBars = 0,
  });

  factory MetronomePlaybackConfig.fromState(MetronomeState state) {
    return MetronomePlaybackConfig(
      bpm: state.bpm,
      exactBpm: state.exactBpm,
      accentBeats: state.accentBeats,
      regularBeats: state.regularBeats,
      beatModes: state.beatModes,
      waveType: state.waveType,
      volume: state.volume,
      accentEnabled: state.accentEnabled,
      accentFrequency: state.accentFrequency,
      beatFrequency: state.beatFrequency,
      accentBeatFrequency: state.accentBeatFrequency,
      hapticsEnabled: state.hapticsEnabled,
      subdivisionGain: state.subdivisionGain,
      countInBars: state.countInBars,
    );
  }

  final int bpm;
  final double? exactBpm;
  final int accentBeats;
  final int regularBeats;
  final List<List<BeatMode>> beatModes;
  final String waveType;
  final double volume;
  final bool accentEnabled;
  final double accentFrequency; // primary / main-beat pitch
  final double beatFrequency; // subdivision pitch
  final double accentBeatFrequency; // marked-accent (cyan) pitch
  final bool hapticsEnabled;
  final double subdivisionGain; // relative loudness of subdivision cells
  final int countInBars;

  int get _safeAccentBeats => accentBeats.clamp(1, 12);

  int get _safeRegularBeats => regularBeats.clamp(1, 12);

  int get totalTicks => _safeAccentBeats * _safeRegularBeats;

  Duration get interval {
    final micros =
        (60000000 / (exactBpm ?? bpm).clamp(1, 600) / _safeRegularBeats)
            .round()
            .clamp(500, 1500000);
    return Duration(microseconds: micros);
  }

  MetronomePlaybackTick tickForIndex(int tickIndex) {
    final normalizedIndex = _normalizeTickIndex(tickIndex);
    final subdivisionCount = _safeRegularBeats;
    final beatIndex = normalizedIndex ~/ subdivisionCount;
    final subdivisionIndex = normalizedIndex % subdivisionCount;
    final isMainBeat = subdivisionIndex == 0;
    final mode = _modeFor(beatIndex, subdivisionIndex);
    final shouldPlay = mode != BeatMode.silent;
    final frequency = resolveClickFrequency(
      mode: mode,
      isMainBeat: isMainBeat,
      accentEnabled: accentEnabled,
      primaryFrequency: accentFrequency,
      subdivisionFrequency: beatFrequency,
      accentFrequency: accentBeatFrequency,
    );
    final gain = resolveClickGain(
      mode: mode,
      isMainBeat: isMainBeat,
      accentEnabled: accentEnabled,
      subdivisionGain: subdivisionGain,
    );

    return MetronomePlaybackTick(
      index: normalizedIndex,
      beatIndex: beatIndex,
      subdivisionIndex: subdivisionIndex,
      isMainBeat: isMainBeat,
      shouldPlay: shouldPlay,
      frequency: frequency,
      gain: gain,
    );
  }

  Map<String, Object?> toPlatformMap({required int initialTick}) {
    return <String, Object?>{
      'initialTick': initialTick,
      'bpm': exactBpm ?? bpm.toDouble(),
      'ticksPerBar': _safeAccentBeats * _safeRegularBeats,
      'intervalMicros': interval.inMicroseconds,
      'waveType': waveType,
      'volume': volume.clamp(0.0, 1.0),
      'hapticsEnabled': hapticsEnabled,
      'ticks': List<Map<String, Object?>>.generate(totalTicks, (index) {
        final tick = tickForIndex(index);
        return <String, Object?>{
          'index': tick.index,
          'shouldPlay': tick.shouldPlay,
          'frequency': tick.frequency,
          'gain': tick.gain,
        };
      }),
    };
  }

  int _normalizeTickIndex(int tickIndex) {
    final count = totalTicks;
    if (count <= 0) return 0;
    final normalized = tickIndex % count;
    return normalized < 0 ? normalized + count : normalized;
  }

  BeatMode _modeFor(int beatIndex, int subdivisionIndex) {
    if (beatIndex < beatModes.length &&
        subdivisionIndex < beatModes[beatIndex].length) {
      return beatModes[beatIndex][subdivisionIndex];
    }
    return BeatMode.normal;
  }
}

abstract class MetronomePlaybackClient {
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    VoidCallback? onStopped,
    int initialTick = -1,
  });

  Future<void> update(MetronomePlaybackConfig config);

  Future<void> resetPhase(MetronomePlaybackConfig config);

  Future<void> stop();

  void dispose();
}

class FlutterMetronomePlaybackClient implements MetronomePlaybackClient {
  FlutterMetronomePlaybackClient({
    required this._audioClient,
    required this._hapticsClient,
  });

  final MetronomeAudioClient _audioClient;
  final MetronomeHapticsClient _hapticsClient;

  final WallClockScheduler _scheduler = WallClockScheduler();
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

/// Web playback client: UI/haptics/count-in ride the (skip-safe)
/// [WallClockScheduler] via the base class with a muted audio client, while
/// the actual clicks are scheduled ahead of time on the AudioContext clock —
/// immune to Dart timer jitter and tab throttling (#152).
class WebAudioLookaheadPlaybackClient extends FlutterMetronomePlaybackClient {
  WebAudioLookaheadPlaybackClient({
    required WebAudioMetronomeAudioClient webAudioClient,
    required super.hapticsClient,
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

class PlatformMetronomePlaybackClient implements MetronomePlaybackClient {
  PlatformMetronomePlaybackClient({
    required this._fallback,
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('com.flowgroove/metronome') {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  final FlutterMetronomePlaybackClient _fallback;

  MetronomePlaybackConfig? _config;
  MetronomePlaybackTickCallback? _onTick;
  VoidCallback? _onStopped;
  bool _usingFallback = false;
  bool _isRunning = false;
  int _lastTickIndex = -1;

  bool get _canUseNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    VoidCallback? onStopped,
    int initialTick = -1,
  }) async {
    _config = config;
    _onTick = onTick;
    _onStopped = onStopped;
    _lastTickIndex = initialTick;
    _isRunning = true;

    if (!_canUseNative || _usingFallback) {
      await _startFallback(config, onTick, onStopped, initialTick);
      return;
    }

    try {
      await _channel.invokeMethod<void>(
        'start',
        config.toPlatformMap(initialTick: initialTick),
      );
    } catch (error) {
      debugPrint('[MetronomePlayback] Native start failed: $error');
      _usingFallback = true;
      await _startFallback(config, onTick, onStopped, initialTick);
    }
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) async {
    _config = config;

    if (!_isRunning) return;

    if (!_canUseNative || _usingFallback) {
      await _fallback.update(config);
      return;
    }

    try {
      await _channel.invokeMethod<void>(
        'update',
        config.toPlatformMap(initialTick: _lastTickIndex),
      );
    } catch (error) {
      debugPrint('[MetronomePlayback] Native update failed: $error');
      _usingFallback = true;
      try {
        await _channel.invokeMethod<void>('stop');
      } catch (_) {
        // Best-effort native stop before falling back to the Flutter scheduler.
      }
      final onTick = _onTick;
      if (onTick != null) {
        await _startFallback(config, onTick, _onStopped, _lastTickIndex);
      }
    }
  }

  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async {
    _config = config;
    _lastTickIndex = -1;
    if (!_isRunning) return;

    if (!_canUseNative || _usingFallback) {
      await _fallback.resetPhase(config);
      return;
    }

    try {
      await _channel.invokeMethod<void>(
        'update',
        // Without the flag the engine keeps the bar phase, as on a tempo change.
        {...config.toPlatformMap(initialTick: -1), 'resetPhase': true},
      );
    } catch (error) {
      debugPrint('[MetronomePlayback] Native phase reset failed: $error');
      _usingFallback = true;
      final onTick = _onTick;
      if (onTick != null) {
        await _startFallback(config, onTick, _onStopped, -1);
      }
    }
  }

  @override
  Future<void> stop() async {
    final wasRunning = _isRunning;
    _isRunning = false;
    _onTick = null;
    _onStopped = null;
    await _fallback.stop();

    if (_canUseNative && wasRunning) {
      try {
        await _channel.invokeMethod<void>('stop');
      } catch (error) {
        debugPrint('[MetronomePlayback] Native stop failed: $error');
      }
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(stop());
    _fallback.dispose();
  }

  Future<void> _startFallback(
    MetronomePlaybackConfig config,
    MetronomePlaybackTickCallback onTick,
    VoidCallback? onStopped,
    int initialTick,
  ) {
    return _fallback.start(
      config,
      onTick: onTick,
      onStopped: onStopped,
      initialTick: initialTick,
    );
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'tick':
        final arguments = call.arguments;
        if (arguments is Map) {
          final index = (arguments['index'] as num?)?.toInt();
          final config = _config;
          final onTick = _onTick;
          if (index != null && config != null && onTick != null) {
            _lastTickIndex = index;
            onTick(config.tickForIndex(index));
          }
        }
        return null;
      case 'stopped':
        if (_isRunning) {
          _isRunning = false;
          _onStopped?.call();
        }
        return null;
      case 'backingState':
      case 'bar':
        await backingNativeSink?.call(call);
        return null;
    }
    return null;
  }
}

/// Android plays through the native foreground service
/// ([PlatformMetronomePlaybackClient]) so the metronome survives backgrounding,
/// screen-off, and calls. All other native platforms keep the Dart unified
/// engine; web uses the Flutter/Web Audio fallback.
bool useNativeAndroidPlayback({
  required bool isWeb,
  required TargetPlatform platform,
}) => !isWeb && platform == TargetPlatform.android;

final metronomePlaybackClientProvider = Provider<MetronomePlaybackClient>((
  ref,
) {
  // The one-sequencer engine, where a build has it switched on.
  if (ref.read(sequencerEnabledProvider)) {
    final client = SequencerMetronomeClient(
      ref.read(sequencerDriverProvider),
      haptics: ref.read(metronomeHapticsProvider),
    );
    ref.onDispose(client.dispose);
    return client;
  }

  // Android: route through the native foreground service so playback survives
  // backgrounding, screen-off, and calls. Checked first so the unified engine
  // (flutter_soloud) is never constructed on Android.
  if (useNativeAndroidPlayback(
    isWeb: kIsWeb,
    platform: defaultTargetPlatform,
  )) {
    final fallback = FlutterMetronomePlaybackClient(
      audioClient: ref.read(metronomeAudioClientProvider),
      hapticsClient: ref.read(metronomeHapticsProvider),
    );
    final client = PlatformMetronomePlaybackClient(fallback: fallback);
    ref.onDispose(client.dispose);
    return client;
  }

  // iOS, macOS and other desktops: the engine that renders the click ahead.
  if (!kIsWeb) {
    final c = UnifiedEnginePlaybackClient(
      haptics: ref.read(metronomeHapticsProvider),
      // Same rate as the shared engine, so the click is not resampled.
      sampleRate: SoLoudHost.sampleRate,
    );
    ref.onDispose(c.dispose);
    return c;
  }

  // Web: flutter_soloud and the Android platform channel are both
  // unavailable. Schedule clicks ahead on the AudioContext clock.
  final webAudio = ref.read(metronomeAudioClientProvider);
  final MetronomePlaybackClient client =
      webAudio is WebAudioMetronomeAudioClient
      ? WebAudioLookaheadPlaybackClient(
          webAudioClient: webAudio,
          hapticsClient: ref.read(metronomeHapticsProvider),
        )
      : FlutterMetronomePlaybackClient(
          audioClient: webAudio,
          hapticsClient: ref.read(metronomeHapticsProvider),
        );
  ref.onDispose(client.dispose);
  return client;
});
