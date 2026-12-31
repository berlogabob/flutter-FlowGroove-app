import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../click/fallback_client.dart' show renumberedTick;
import 'audio_sink.dart';
import 'pcm_click_renderer.dart';
import 'render_config.dart';

/// Ticks [first] up to [end] (open for the running one) of one tempo and bar.
/// Tick n is at frame [epoch] + n * the gap.
typedef _Grid = ({RenderConfig config, double epoch, int first, int? end});

/// Renders the click ahead of time. Frames count from the start of the
/// session, and a change goes on from the tick that is next, where it was.
class MetronomeScheduler {
  MetronomeScheduler({
    required this._sink,
    required this._renderer,
    this.chunk = const Duration(milliseconds: 200),
    this._sampleRate = 48000,
    this._testMode = false,
    this._clockMicros,
    this.onOutputLost,
  });

  final AudioSink _sink;
  final PcmClickRenderer _renderer;
  final Duration chunk;
  final int _sampleRate;
  final bool _testMode;

  /// The output is gone and could not be opened again.
  final void Function()? onOutputLost;

  /// Injectable monotonic clock (microseconds). Tests drive it directly; in
  /// production it is [_stopwatch]. The feeder is anchored to the SAME Dart
  /// monotonic clock the UI's WallClockScheduler uses, so audio and the beat
  /// animation agree by construction (closing the loop on the device clock
  /// would let them free-run apart).
  final int Function()? _clockMicros;
  final Stopwatch _stopwatch = Stopwatch();

  StreamSubscription<SinkEvent>? _sub;

  /// The running grid is last; the ones before it still ring out.
  final _grids = <_Grid>[];

  /// Ticks that are rendered and not taken yet, oldest first.
  final _ticks = ListQueue<({int frame, int number})>();
  int _nextTick = 0;
  int _frame = 0;
  int _startMicros = 0;

  /// Changes with every start and stop.
  int _session = 0;
  bool _running = false;
  bool _recovering = false;
  Timer? _pump;

  /// Look-ahead depth kept ahead of the play head (3 * chunk = ~600ms at the
  /// 200ms default). Also the start prime. Deeper would absorb longer stalls
  /// but makes tempo changes land later, and stalls past it now degrade
  /// gracefully (resync) instead of failing permanently — so 3 stands.
  static const int _lookaheadChunks = 3;

  /// Invariant guard: the resync rule already bounds real work to ~4 chunks,
  /// so tripping this means the arithmetic is wrong. Never render more than
  /// 1.2s in one callback.
  static const int _maxChunksPerPump = 6;

  /// A recover() switches the output device and rebuilds the stream. Retry a transient
  /// failure a few times, then stop; the budget is restored by a `recovered`
  /// event (i.e. proof that a recovery actually worked).
  static const int _maxRecoverAttempts = 3;
  static const Duration _recoverBackoffBase = Duration(milliseconds: 250);

  /// Cap on resync log lines per session (counters keep counting past it).
  static const int _maxStarvationLogs = 20;

  int _recoverAttempts = 0;

  // Diagnostics (see debugStats). Never gate rendering on these.
  int _pumpCount = 0;
  int _pushedChunks = 0;
  int _starvationEvents = 0;
  int _droppedFrames = 0;
  int _cappedPumps = 0;
  int _recoverCount = 0;
  int _recoverGiveUps = 0;
  int _lastQueuedFrames = 0;

  int get currentFrame => _frame;
  int get _chunkFrames => (_sampleRate * chunk.inMilliseconds / 1000).round();
  int get _lookaheadFrames => _lookaheadChunks * _chunkFrames;

  int _nowMicros() =>
      (_clockMicros?.call() ?? _stopwatch.elapsedMicroseconds) - _startMicros;

  int get _elapsedFrames => (_nowMicros() * _sampleRate) ~/ 1000000;

  /// Time until the oldest tick that is not taken is heard.
  Duration? get untilNextTick => _ticks.isEmpty
      ? null
      : Duration(
          microseconds:
              (_ticks.first.frame * 1000000 / _sampleRate).ceil() -
              _nowMicros(),
        );

  /// The number of the tick that is heard now, or null if it was taken
  /// before. After a stall only the current one is given, never a burst.
  int? takeHeardTick() {
    int? heard;
    while (_ticks.isNotEmpty && untilNextTick! <= Duration.zero) {
      heard = _ticks.removeFirst().number;
    }
    return heard;
  }

  int get starvationEvents => _starvationEvents;
  int get droppedFrames => _droppedFrames;
  int get cappedPumps => _cappedPumps;
  int get recoverGiveUps => _recoverGiveUps;

  /// Snapshot for on-device diagnosis of feeder starvation (#151).
  Map<String, Object> debugStats() => {
    'pumpCount': _pumpCount,
    'pushedChunks': _pushedChunks,
    'starvationEvents': _starvationEvents,
    'droppedFrames': _droppedFrames,
    'droppedMs': _droppedFrames * 1000 ~/ _sampleRate,
    'queuedFrames': _lastQueuedFrames,
    'queuedMs': _lastQueuedFrames * 1000 ~/ _sampleRate,
    'cappedPumps': _cappedPumps,
    'recoverCount': _recoverCount,
    'recoverGiveUps': _recoverGiveUps,
  };

  void _resetStats() {
    _pumpCount = 0;
    _pushedChunks = 0;
    _starvationEvents = 0;
    _droppedFrames = 0;
    _cappedPumps = 0;
    _recoverCount = 0;
    _recoverGiveUps = 0;
    _lastQueuedFrames = 0;
    _recoverAttempts = 0;
  }

  /// Plays from tick [firstTick] at once. False when the output does not
  /// open, or when a stop or another start came first.
  Future<bool> start(RenderConfig config, {int firstTick = 0}) async {
    final session = ++_session;
    _grids
      ..clear()
      ..add((
        config: config,
        epoch: -firstTick * _renderer.framesPerTick(config),
        first: firstTick,
        end: null,
      ));
    _ticks.clear();
    _nextTick = firstTick;
    _frame = 0;
    _running = true;
    _recovering = false;
    _resetStats();
    await _sink.open(sampleRate: _sampleRate, channels: 1);
    if (session != _session) return false;
    if (!_sink.isOpen) {
      await stop();
      return false;
    }
    unawaited(_sub?.cancel());
    _sub = _sink.events.listen(_onSinkEvent);
    // Clock starts AFTER open(): SoLoud init can take 100ms+, and counting it
    // as elapsed playback would drop that much audio on the very first pump.
    _stopwatch
      ..reset()
      ..start();
    _startMicros = 0;
    _startMicros = _nowMicros();
    // The prime is just "hit the target at t≈0" — one code path, so the
    // catch-up arithmetic is exercised from the first pump.
    _pumpToTarget();
    if (!_testMode) {
      _pump?.cancel();
      _pump = Timer.periodic(chunk, (_) => _pumpToTarget());
    }
    return true;
  }

  /// Goes on with [config] from the next tick, which stays where it was. With
  /// [newBar] a bar starts at once instead.
  void update(RenderConfig config, {bool newBar = false}) {
    if (!_running || _grids.isEmpty) return;
    final queued = _framesQueued();
    // Nothing plays while the output is being opened again. Else a rewrite can
    // lose one block of the device to silence: the clock wins, or many tempo
    // changes in a row would make the sound later and later.
    final now = _elapsedFrames;
    final from = _recovering ? now : min(max(now, _frame - queued), _frame);
    while (_ticks.isNotEmpty && _ticks.last.frame >= from) {
      _nextTick = _ticks.removeLast().number;
    }
    final old = _grids.removeLast();
    if (_nextTick > old.first) {
      _grids.add((
        config: old.config,
        epoch: old.epoch,
        first: old.first,
        end: _nextTick,
      ));
    }
    final at = newBar
        ? from.toDouble()
        : old.epoch + _nextTick * _renderer.framesPerTick(old.config);
    _nextTick = newBar
        ? 0
        : renumberedTick(
            _nextTick,
            from: old.config.totalTicks,
            to: config.totalTicks,
          );
    _grids.add((
      config: config,
      epoch: at - _nextTick * _renderer.framesPerTick(config),
      first: _nextTick,
      end: null,
    ));
    if (_recovering || !_sink.isOpen) return;
    _sink.replaceQueued(_render(from, _frame - from));
  }

  int _framesQueued() {
    // A sink must never be able to break playback.
    try {
      return _sink.framesQueued;
    } on Object {
      return 0;
    }
  }

  Float32List _render(int start, int count) {
    final out = Float32List(count);
    // A replaced grid is done when its last click has rung out.
    _grids.removeWhere(
      (g) =>
          g.end != null &&
          _renderer.frameForTick(g.config, g.end! - 1, epoch: g.epoch) +
                  _renderer.voiceFrames <
              start,
    );
    for (final g in _grids) {
      _renderer.renderChunk(
        config: g.config,
        startFrame: start,
        frameCount: count,
        epoch: g.epoch,
        firstTick: g.first,
        endTick: g.end,
        into: out,
      );
    }
    final g = _grids.last;
    while (true) {
      final at = _renderer.frameForTick(g.config, _nextTick, epoch: g.epoch);
      if (at >= start + count) break;
      _ticks.add((frame: at, number: _nextTick++));
    }
    return out;
  }

  /// Render forward until the buffer holds [_lookaheadFrames] beyond *now*.
  ///
  /// The old feeder pushed exactly one chunk per timer callback, and Dart
  /// never replays a missed callback — so every stalled callback was 200ms of
  /// audio that was never produced, permanently (#151). Anchoring the write
  /// cursor to elapsed wall time instead makes production independent of
  /// callback count.
  void _pumpToTarget() {
    if (!_running || _recovering) return;
    _pumpCount++;

    final elapsedFrames = _elapsedFrames;
    _lastQueuedFrames = _framesQueued();

    // Resync: frames behind the play head are already in the past — the device
    // emitted silence for exactly that span while we were stalled. Rendering
    // them would keep the grid permanently late. Assign elapsedFrames verbatim:
    // tick positions come from the ABSOLUTE frame index, so phase is preserved
    // by construction. Snapping to a chunk/tick boundary would shift it.
    if (_frame < elapsedFrames) {
      _droppedFrames += elapsedFrames - _frame;
      _starvationEvents++;
      // Logged in release too: #151 was only measurable on a release build,
      // and post-fix a resync means the app was starved past the whole
      // lookahead — rare enough not to be chatty. Capped so a pathological
      // device can't fill the log (the counter keeps counting either way).
      if (_starvationEvents <= _maxStarvationLogs) {
        final ms = (elapsedFrames - _frame) * 1000 ~/ _sampleRate;
        debugPrint(
          '[MetronomeScheduler] resync: dropped ${ms}ms of audio '
          '(event $_starvationEvents)',
        );
      }
      _frame = elapsedFrames;
    }

    final target = elapsedFrames + _lookaheadFrames;
    var chunks = 0;
    while (_frame < target) {
      if (chunks >= _maxChunksPerPump) {
        _cappedPumps++;
        break;
      }
      _sink.pushFrames(_render(_frame, _chunkFrames));
      _frame += _chunkFrames;
      chunks++;
      _pushedChunks++;
    }
  }

  /// Test seam: deterministic pump (no real timer).
  void pumpForTest() => _pumpToTarget();

  Future<void> _tryRecover() async {
    // Re-entrancy guard: pushFrames emits `error` on every failed push (5/s at
    // the default chunk), so without this a broken sink stampedes recovery.
    if (_recovering || !_running) return;
    final session = _session;
    _recovering = true;
    try {
      do {
        if (_recoverAttempts >= _maxRecoverAttempts) {
          _recoverGiveUps++;
          onOutputLost?.call();
          return;
        }
        _recoverAttempts++;
        _recoverCount++;
        if (_recoverAttempts > 1) {
          await Future<void>.delayed(
            _recoverBackoffBase * (_recoverAttempts - 1),
          );
          if (session != _session) return;
        }
        await _sink.recover(atFrame: _frame);
        if (session != _session) return;
      } while (!_sink.isOpen);
    } finally {
      if (session == _session) _recovering = false;
    }
    // The new stream plays from now, not from where the old one was filled.
    _frame = _elapsedFrames;
    _pumpToTarget();
  }

  Future<void> _onSinkEvent(SinkEvent e) async {
    switch (e.type) {
      case SinkEventType.deviceChanged:
      case SinkEventType.error:
        // Both consume the budget. Deliberately NOT reset here: a sink that
        // echoes deviceChanged out of recover() would otherwise restart
        // recovery forever, and whether the echo lands before or after the
        // `_recovering` flag clears is pure event-loop ordering luck.
        await _tryRecover();
      case SinkEventType.recovered:
        // Proof the sink is healthy again — the only thing that restores the
        // budget mid-session, so repeated genuine route changes keep working.
        // recover() takes ~100-300ms; top the buffer up now rather than
        // waiting for the next timer tick.
        _recoverAttempts = 0;
        _pumpToTarget();
      case SinkEventType.underrun:
        _pumpToTarget();
      case SinkEventType.focusLost:
      case SinkEventType.focusGained:
        break;
    }
  }

  Future<void> stop() async {
    // Session summary, release included — the numbers behind #151 without
    // needing any debug UI (read with `flutter logs -d <device>`).
    if (_pumpCount > 0) {
      debugPrint('[MetronomeScheduler] session ${debugStats()}');
    }
    _session++;
    _running = false;
    _stopwatch.stop();
    _pump?.cancel();
    _ticks.clear();
    // Not awaited: a second stop or a start would come in between.
    unawaited(_sub?.cancel());
    _sub = null;
    await _sink.close();
  }
}
