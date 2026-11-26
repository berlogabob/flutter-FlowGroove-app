import 'dart:async';
import 'dart:math' as math;

import 'sequencer.dart';

/// Runs a [Sequencer]: pumps it on a timer and reports each hit's payload at
/// the moment it is heard.
class SequencerDriver {
  SequencerDriver(this.sequencer, {int Function()? micros})
    : _micros = micros ?? _stopwatchMicros();

  final Sequencer sequencer;
  final int Function() _micros;
  final _heard = StreamController<Object>.broadcast(sync: true);
  Timer? _pump;
  Timer? _due;
  double _engineAt = 0;
  int _microsAt = 0;

  static const _pumpEvery = Duration(milliseconds: 30);

  // The backend clock is trusted this far past its last step. A device that
  // stopped (interruption, route change) must not let the display run on.
  static const _maxCoast = 0.05;

  /// Payloads of hits, each at the moment its sound leaves the device.
  Stream<Object> get heard => _heard.stream;

  /// The backend clock without its steps: a mixer advances it one buffer at
  /// a time, which is too coarse to time a beat display.
  // shortcut: anchored to the value read at a pump, so it can lag by up to one
  // mix buffer (12 ms). Track the smallest offset if displays need better.
  double get now =>
      _engineAt + math.min((_micros() - _microsAt) / 1e6, _maxCoast);

  void start() {
    _pump ??= Timer.periodic(_pumpEvery, (_) => poke());
    poke();
  }

  /// Pumps now instead of at the next timer tick, for example after an edit.
  void poke() {
    final engine = sequencer.backend.now;
    if (engine != _engineAt) {
      _engineAt = engine;
      _microsAt = _micros();
    }
    sequencer.pump();
    _deliver();
  }

  void stop() {
    _pump?.cancel();
    _pump = null;
    _due?.cancel();
    _due = null;
  }

  Future<void> dispose() {
    stop();
    return _heard.close();
  }

  void _deliver() {
    sequencer.takeDue(now).forEach(_heard.add);
    _due?.cancel();
    _due = null;
    final next = sequencer.nextDueTime;
    // While the clock stands still, waiting brings nothing nearer; the next
    // pump arms the timer again once the clock moves.
    if (next == null || _micros() - _microsAt >= _maxCoast * 1e6) return;
    // Aimed at the hit itself, so the display is not quantised to the pump.
    // Whole milliseconds, rounded up: that is a timer's resolution, and one
    // that fires early would only arm itself again.
    final wait = math.max(0, ((next - now) * 1e3).ceil());
    _due = Timer(Duration(milliseconds: wait), _deliver);
  }

  static int Function() _stopwatchMicros() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsedMicroseconds;
  }
}
