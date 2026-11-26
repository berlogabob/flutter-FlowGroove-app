/// Where the music is on the backend's clock. Pure maths: no timers, no audio.
///
/// Time is seconds on `VoiceBackend.now`; position is beats since [start].
/// A beat is 60 / bpm seconds. Bar [firstBar] starts at beat 0.
class Transport {
  double _anchorTime = 0;
  double _anchorBeat = 0;
  double _bpm = 120;

  // The tempo last asked for, and the one a recorded song holds instead.
  double _asked = 120;
  double? _lock;

  // The bar grid: bar [_originBar] starts at beat [_originBeat]. Beats before
  // that are still on the grid a bar-length change replaced.
  double _originBeat = 0;
  int _originBar = 0;
  int _beatsPerBar = 4;
  double _oldOriginBeat = 0;
  int _oldOriginBar = 0;
  int _oldBeatsPerBar = 4;

  // Positions come out of float time conversions; a bar line must not fall
  // into the previous bar by a rounding hair.
  static const _epsilon = 1e-9;

  /// The tempo the music runs at.
  double get bpm => _bpm;
  int get beatsPerBar => _beatsPerBar;

  /// The tempo the transport is held at by [lockTempo], or null.
  double? get lockedBpm => _lock;

  /// How many times [start] has run. A bar number only means something
  /// within the run it came from: what was queued for a bar of one run must
  /// not act in another.
  int get runs => _runs;
  int _runs = 0;

  /// The bar this run began with. Above 0 when a restart went on counting,
  /// so that a bar count kept outside the transport stays in step with it.
  int get firstBar => _firstBar;
  int _firstBar = 0;

  /// Beat 0, the first downbeat, sounds at [at] and begins bar [firstBar].
  void start(
    double at, {
    required double bpm,
    required int beatsPerBar,
    int firstBar = 0,
  }) {
    _check(bpm, beatsPerBar);
    if (firstBar < 0) throw ArgumentError.value(firstBar, 'firstBar');
    _runs++;
    _firstBar = firstBar;
    _anchorTime = at;
    _anchorBeat = 0;
    _asked = bpm;
    _bpm = _lock ?? bpm;
    _originBeat = _oldOriginBeat = 0;
    _originBar = _oldOriginBar = firstBar;
    _beatsPerBar = _oldBeatsPerBar = beatsPerBar;
  }

  double beatAt(double time) => _anchorBeat + (time - _anchorTime) * _bpm / 60;

  double timeOfBeat(double beat) =>
      _anchorTime + (beat - _anchorBeat) * 60 / _bpm;

  /// The tempo is [bpm] from [at] on. The beat sounding at [at] keeps its
  /// place, so nothing jumps or restarts.
  void setTempo(double bpm, {required double at}) {
    _check(bpm, _beatsPerBar);
    _asked = bpm;
    _retime(_lock ?? bpm, at);
  }

  /// From [at] on the transport runs at [bpm] whatever tempo it is given: a
  /// recorded song is the master, and it cannot change its speed. Null gives
  /// the tempo back, to the one last asked for.
  void lockTempo(double? bpm, {required double at}) {
    if (bpm != null) _check(bpm, _beatsPerBar);
    _lock = bpm;
    _retime(bpm ?? _asked, at);
  }

  void _retime(double bpm, double at) {
    _anchorBeat = beatAt(at);
    _anchorTime = at;
    _bpm = bpm;
  }

  double beatOfBar(int bar) => bar >= _originBar
      ? _originBeat + (bar - _originBar) * _beatsPerBar
      : _oldOriginBeat + (bar - _oldOriginBar) * _oldBeatsPerBar;

  double timeOfBar(int bar) => timeOfBeat(beatOfBar(bar));

  /// The bar that contains [beat].
  int barOfBeat(double beat) {
    final bars = (beat - _originBeat) / _beatsPerBar + _epsilon;
    return bars >= 0
        ? _originBar + bars.floor()
        : _oldOriginBar +
              ((beat - _oldOriginBeat) / _oldBeatsPerBar + _epsilon).floor();
  }

  /// Bars are [beatsPerBar] long from the first bar line at or after
  /// [fromBeat]: the bar that is sounding plays out at its old length.
  void setBeatsPerBar(int beatsPerBar, {required double fromBeat}) {
    _check(_bpm, beatsPerBar);
    final bars = (fromBeat - _originBeat) / _beatsPerBar;
    // Otherwise an earlier change is still waiting for its bar line, and this
    // one simply replaces it.
    if (bars + _epsilon >= 0) {
      final bar = _originBar + (bars - _epsilon).ceil();
      final beat = beatOfBar(bar);
      _oldOriginBeat = _originBeat;
      _oldOriginBar = _originBar;
      _oldBeatsPerBar = _beatsPerBar;
      _originBeat = beat;
      _originBar = bar;
    }
    _beatsPerBar = beatsPerBar;
  }

  static void _check(double bpm, int beatsPerBar) {
    if (!bpm.isFinite || bpm <= 0) throw ArgumentError.value(bpm, 'bpm');
    if (beatsPerBar < 1) throw ArgumentError.value(beatsPerBar, 'beatsPerBar');
  }
}
