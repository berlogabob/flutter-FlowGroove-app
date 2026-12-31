import 'dart:async';
import 'dart:collection';
import 'dart:math';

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

/// Web playback client: clicks are scheduled ahead of time on the AudioContext
/// clock, immune to Dart timer jitter and tab throttling (#152). The same
/// clock says when a tick has been heard and is reported, so the beat on
/// screen stands still when the sound does.
class WebAudioLookaheadPlaybackClient extends FlutterMetronomePlaybackClient {
  WebAudioLookaheadPlaybackClient({
    required WebAudioMetronomeAudioClient webAudioClient,
    required super.hapticsClient,
    super.scheduler,
    double? Function()? clock,
  }) : _webAudio = webAudioClient,
       _clock = clock ?? (() => webAudioClient.engine.currentContextTime),
       super(audioClient: webAudioClient);

  final WebAudioMetronomeAudioClient _webAudio;
  final double? Function() _clock;

  /// Called when bar times have moved, so that what is timed by
  /// [barTimeSeconds] moves with them at once.
  void Function()? onGridMoved;

  Timer? _pumpTimer;
  double _epochSeconds = 0;
  double _tickIntervalSeconds = 0;
  int _ticksPerBar = 0;

  /// Ticks that are scheduled and not reported yet, oldest first.
  final _queue = ListQueue<({double at, MetronomePlaybackTick tick})>();

  /// False from a stop until the next start anchors a new grid. The backing
  /// engine times its bars with [barTimeSeconds]; on the previous session's
  /// grid it would launch a pad at a bar that is long gone.
  bool _anchored = false;

  // The context's clock as the pump last read it.
  double _lastTime = 0;
  bool _hasRun = false;
  int _stillPumps = 0;

  /// The shared clock's zero on the context's clock, less the output's delay.
  /// The context's clock moves in steps and so reads low; the highest of
  /// several readings is the closest.
  double? _sharedZero;
  int _sharedReadings = 0;

  static const Duration _pumpInterval = Duration(milliseconds: 100);

  /// A click scheduled for this very moment loses its beginning.
  static const double _startLead = 0.05;

  /// Pumps without the context's clock moving before the click gives up.
  static const int _stillLimit = 15;

  double get epochSeconds => _epochSeconds;
  double get tickIntervalSeconds => _tickIntervalSeconds;
  int get ticksPerBar => _ticksPerBar;

  /// AudioContext time of the first tick of a transport bar, including count-in.
  double barTimeSeconds(int bar) => _anchored
      ? epochSeconds + bar * ticksPerBar * tickIntervalSeconds
      : epochSeconds;

  double get lookaheadSeconds => max(3, 2 * ticksPerBar * tickIntervalSeconds);

  double get _nextAudioTime => epochSeconds + nextTick * tickIntervalSeconds;

  @override
  bool get canPlay => _clock() != null;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    ClickStoppedCallback? onStopped,
    int initialTick = -1,
  }) {
    _webAudio.engine.playOverSilentSwitch(on: true);
    return super.start(
      config,
      onTick: onTick,
      onStopped: onStopped,
      initialTick: initialTick,
    );
  }

  @override
  Future<void> stop() async {
    await super.stop();
    // Only now: the transport sends its own stop while this await is pending,
    // and that command must still resolve on the grid it was playing on.
    if (!isPlaying) _anchored = false;
  }

  /// A phase reset (Next song, the tab coming back) keeps counting bars: the
  /// backing transport queues its launches by the metronome's running bar
  /// count, and a grid back at bar 0 left every queued pad that many bars in
  /// the future.
  @override
  void play({int? from}) {
    final config = playbackConfig!;
    final now = _clock() ?? 0;
    // Read on the old grid.
    final bar = _barAfter(now);
    _dropUnplayed(now);
    _tickIntervalSeconds = config.interval.inMicroseconds / 1e6;
    _ticksPerBar = config.totalTicks;
    _moveNextTick(
      from ?? bar * ticksPerBar,
      now + (from == null ? tickIntervalSeconds : _startLead),
    );
    _anchored = true;
    if (from != null) {
      _queue.clear();
      _lastTime = now;
      _hasRun = false;
      _stillPumps = 0;
      scheduler.start(config.interval, _reportHeard);
      _pumpTimer?.cancel();
      _pumpTimer = Timer.periodic(_pumpInterval, (_) => _pump());
    }
    if (config.grid != null) _joinGrid(now, planned: 0);
    _fill(now);
    onGridMoved?.call();
  }

  @override
  void change(MetronomePlaybackConfig old, MetronomePlaybackConfig config) {
    final now = _clock();
    if (now == null) return;
    _dropUnplayed(now);
    final interval = config.interval.inMicroseconds / 1e6;
    if (interval != tickIntervalSeconds || config.totalTicks != ticksPerBar) {
      final at = _nextAudioTime;
      _tickIntervalSeconds = interval;
      _ticksPerBar = config.totalTicks;
      _moveNextTick(
        renumberedTick(nextTick, from: old.totalTicks, to: config.totalTicks),
        at,
      );
    }
    if (FlutterMetronomePlaybackClient.movesGrid(old, config)) {
      _joinGrid(now, planned: min(_nextAudioTime - now, interval));
    }
    _fill(now);
    onGridMoved?.call();
  }

  @override
  void silence() {
    super.silence();
    _pumpTimer?.cancel();
    _pumpTimer = null;
    _queue.clear();
    _webAudio.engine
      ..cancelScheduled()
      ..playOverSilentSwitch(on: false);
  }

  /// The bar after the one playing at [contextTime], or 0 with no grid.
  int _barAfter(double contextTime) {
    final barSeconds = ticksPerBar * tickIntervalSeconds;
    if (!_anchored || barSeconds <= 0) return 0;
    return max(0, ((contextTime - epochSeconds) / barSeconds).floor() + 1);
  }

  /// Tick [number] comes next, at [at] on the context's clock.
  void _moveNextTick(int number, double at) {
    nextTick = number;
    _epochSeconds = at - number * tickIntervalSeconds;
  }

  /// Takes back every click after [now]; [nextTick] is the first of them.
  void _dropUnplayed(double now) {
    _webAudio.engine.cancelScheduled();
    while (_queue.isNotEmpty && _queue.last.at > now) {
      _queue.removeLast();
      nextTick--;
    }
  }

  void _pump() {
    final now = _clock();
    if (now == null || now == _lastTime) {
      // The browser has not let the sound start, or took it away.
      if (++_stillPumps >= _stillLimit) {
        return fail(
          _hasRun ? ClickStopReason.interrupted : ClickStopReason.blocked,
        );
      }
      unawaited(_webAudio.initialize());
      return;
    }
    _lastTime = now;
    _hasRun = true;
    _stillPumps = 0;
    if (playbackConfig?.grid != null) _followGrid(now);
    _fill(now);
  }

  void _fill(double now) {
    final horizon = now + lookaheadSeconds;
    while (_nextAudioTime < horizon) {
      _scheduleNext(now);
    }
    _aimReport(now);
  }

  void _scheduleNext(double now) {
    final config = playbackConfig!;
    final at = _nextAudioTime;
    final tick = tickAt(nextTick++);
    // If the pump itself was throttled past this tick's moment, it goes by
    // without a click.
    if (tick.shouldPlay && at >= now) {
      _webAudio.engine.scheduleClick(
        atTime: at,
        waveType: config.waveType,
        volume: (config.volume * tick.gain).clamp(0.0, 1.0),
        frequency: tick.frequency,
      );
    }
    _queue.add((at: at, tick: tick));
  }

  /// From the context's clock to the ear: what the browser tells and what the
  /// user measured on top.
  double get _latency =>
      _webAudio.engine.outputLatency +
      (playbackConfig?.outputDelayMs ?? 0) / 1000;

  double _untilHeard(double at, double now) => at + _latency - now;

  /// Wakes [_reportHeard] when the oldest tick in the queue is heard.
  void _aimReport(double now) {
    if (_queue.isEmpty) return;
    final micros = (_untilHeard(_queue.first.at, now) * 1e6).ceil();
    scheduler.retarget(Duration(microseconds: max(1000, micros)));
  }

  void _reportHeard() {
    final now = _clock();
    if (now == null) return;
    MetronomePlaybackTick? heard;
    // After a stall only the current tick is reported, never a burst.
    while (_queue.isNotEmpty && _untilHeard(_queue.first.at, now) < 0.001) {
      heard = _queue.removeFirst().tick;
    }
    if (heard != null) report(heard);
    if (isPlaying) _aimReport(now);
  }

  double _readSharedZero(double now, ClickGrid grid) =>
      now - _latency - grid.nowMs() / 1000;

  /// When tick [number] of the shared grid is due on the context's clock.
  double _gridTime(int number, double sharedZero) {
    final config = playbackConfig!;
    return sharedZero +
        config.grid!.startMs / 1000 +
        number * config.exactIntervalMicros / 1e6;
  }

  /// Puts the next tick on the shared grid, near the one due in [planned].
  void _joinGrid(double now, {required double planned}) {
    final config = playbackConfig!;
    final zero = _sharedZero = _readSharedZero(now, config.grid!);
    _sharedReadings = 0;
    final number = gridTickNear(
      elapsed: now - _gridTime(0, zero),
      planned: planned,
      interval: config.exactIntervalMicros / 1e6,
    );
    _moveNextTick(number, _gridTime(number, zero));
  }

  /// Every two seconds, moves the next bar line back onto the shared grid if
  /// the click has left it. Far off (the sound stood still, or the shared
  /// clock was set), it joins again at the next tick.
  void _followGrid(double now) {
    final reading = _readSharedZero(now, playbackConfig!.grid!);
    if ((_gridTime(nextTick, reading) - _nextAudioTime).abs() > 0.05) {
      _dropUnplayed(now);
      _joinGrid(now, planned: min(_nextAudioTime - now, tickIntervalSeconds));
      onGridMoved?.call();
      return;
    }
    final zero = _sharedZero = max(_sharedZero ?? reading, reading);
    if (++_sharedReadings < 20) return;
    _sharedZero = null;
    _sharedReadings = 0;
    // Less is not heard, and what follows the bars would be started again.
    if ((_gridTime(nextTick, zero) - _nextAudioTime).abs() < 0.005) return;
    _dropUnplayed(now);
    while (nextTick % ticksPerBar != 0) {
      _scheduleNext(now);
    }
    _moveNextTick(nextTick, _gridTime(nextTick, zero));
    onGridMoved?.call();
  }
}
