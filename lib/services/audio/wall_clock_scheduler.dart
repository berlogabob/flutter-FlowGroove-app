import 'dart:async';

class WallClockScheduler {
  /// A test passes the [stopwatch] of its own clock.
  WallClockScheduler({Stopwatch? stopwatch})
    : _stopwatch = stopwatch ?? Stopwatch();

  Timer? _timer;
  final Stopwatch _stopwatch;
  Duration _interval = Duration.zero;
  void Function()? _callback;
  int _tickCount = 0;
  // Microsecond target accumulator: truncating to whole milliseconds ran the
  // tick grid up to ~0.2% fast at fractional-ms tempos (e.g. 121 BPM =
  // 495.868ms), which made the UI/haptic index drift whole beats ahead of the
  // microsecond-precise web audio pump over a long session.
  int _nextTargetUs = 0;
  int _pendingSkipped = 0;
  int _lastSkippedTicks = 0;
  int _skippedTickCount = 0;

  /// Changes when a new timer replaces the running one, so a tick whose
  /// callback did that does not schedule a second one.
  int _generation = 0;

  int get elapsedMilliseconds => _stopwatch.elapsedMilliseconds;
  int get tickCount => _tickCount;

  /// Ticks that were silently skipped (not fired) immediately before the
  /// current callback, because the event loop stalled past their targets.
  /// Consumers advance their beat position by `1 + lastSkippedTicks`.
  int get lastSkippedTicks => _lastSkippedTicks;

  /// Total skipped ticks since [start].
  int get skippedTickCount => _skippedTickCount;

  /// The first tick comes after [first], or after one [interval].
  void start(Duration interval, void Function() callback, {Duration? first}) {
    stop();
    _interval = interval;
    _callback = callback;
    _tickCount = 0;
    _nextTargetUs = 0;
    _pendingSkipped = 0;
    _lastSkippedTicks = 0;
    _skippedTickCount = 0;
    _stopwatch.reset();
    _stopwatch.start();
    retarget(first ?? interval);
  }

  /// Moves the next tick to [delay] from now; later ones follow from there.
  void retarget(Duration delay) {
    if (_callback == null) return;
    _generation++;
    _timer?.cancel();
    _pendingSkipped = 0;
    _nextTargetUs = _stopwatch.elapsedMicroseconds + delay.inMicroseconds;
    _timer = Timer(delay, _onTick);
  }

  /// Time until the next tick, between two ticks.
  Duration get untilNext =>
      Duration(microseconds: _nextTargetUs - _stopwatch.elapsedMicroseconds);

  /// Swap the tick interval without resetting the running phase. The already
  /// scheduled timer fires on time; subsequent ticks use the new interval.
  void updateInterval(Duration interval) => _interval = interval;

  void _scheduleNext() {
    if (_callback == null) return;
    _nextTargetUs += _interval.inMicroseconds;
    final now = _stopwatch.elapsedMicroseconds;
    var delayUs = _nextTargetUs - now;
    // After an event-loop stall, jump past fully missed targets instead of
    // replaying them as a zero-delay burst (the audible "machine gun" bug).
    // The consumer reads [lastSkippedTicks] to keep its beat position true
    // to wall time.
    final intervalUs = _interval.inMicroseconds;
    var skipped = 0;
    if (delayUs < 0 && intervalUs > 0) {
      skipped = (-delayUs) ~/ intervalUs;
      if (skipped > 0) {
        _nextTargetUs += skipped * intervalUs;
        delayUs = _nextTargetUs - now;
      }
    }
    _pendingSkipped = skipped;
    final delay = delayUs > 0 ? Duration(microseconds: delayUs) : Duration.zero;
    _timer = Timer(delay, _onTick);
  }

  void _onTick() {
    if (_callback == null) return;
    _tickCount++;
    _lastSkippedTicks = _pendingSkipped;
    _skippedTickCount += _pendingSkipped;
    _pendingSkipped = 0;
    final generation = _generation;
    _callback!();
    if (generation == _generation) _scheduleNext();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _stopwatch.stop();
    _callback = null;
  }

  void dispose() {
    stop();
  }
}
