/// Counts the practice on one loop selection: how long it played and how many
/// passes it made. It runs with whatever plays, the player or click & drums.
class SessionClock {
  SessionClock([this._now = DateTime.now]);

  final DateTime Function() _now;
  DateTime? _startedAt;
  DateTime? _playingSince;
  int _playedMs = 0;
  int _reps = 0;

  /// The last position inside the loop; a seek sets it, so that a jump the
  /// user made is not a pass.
  int lastPosMs = 0;

  void run({required bool playing}) {
    if (playing) {
      _playingSince ??= _now();
      _startedAt ??= _playingSince;
    } else {
      final since = _playingSince;
      if (since == null) return;
      _playedMs += _now().difference(since).inMilliseconds;
      _playingSince = null;
    }
  }

  /// The player is at [ms]. A looping clip jumps back to its start: count the
  /// pass.
  void moveTo(int ms, {required bool looping}) {
    if (looping && ms + 1000 < lastPosMs) _reps++;
    lastPosMs = ms;
  }

  /// Ends the session and returns it. A new one starts at once when something
  /// still plays.
  ({DateTime? startedAt, int playedMs, int reps}) restart() {
    final running = _playingSince != null;
    run(playing: false);
    final done = (startedAt: _startedAt, playedMs: _playedMs, reps: _reps);
    _playedMs = 0;
    _reps = 0;
    lastPosMs = 0;
    _startedAt = null;
    if (running) run(playing: true);
    return done;
  }
}
