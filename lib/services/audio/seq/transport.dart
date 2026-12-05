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

  // Bars with a length of their own (see [followBars]), and when the bar
  // lines after the anchor sound then: _lines[i] is the start of the bar
  // i + 1 after the anchor's.
  double? Function(int bar)? _barSeconds;
  final _lines = <double>[];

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
    _lines.clear();
  }

  double beatAt(double time) {
    if (_barSeconds == null) {
      return _anchorBeat + (time - _anchorTime) * _bpm / 60;
    }
    final first = barOfBeat(_anchorBeat) + 1;
    // In the anchor's own bar, or before it: at that bar's speed.
    if (time < _line(0)) {
      return _anchorBeat +
          (time - _anchorTime) * _beatsIn(first - 1) / barSeconds(first - 1);
    }
    // The last bar line at or before [time]; most questions are about now.
    var i = _lines.length - 1;
    while (_line(i + 1) <= time) {
      i++;
    }
    while (i > 0 && _lines[i] > time) {
      i--;
    }
    final bar = first + i;
    return beatOfBar(bar) +
        (time - _lines[i]) * _beatsIn(bar) / barSeconds(bar);
  }

  double timeOfBeat(double beat) {
    if (_barSeconds == null) {
      return _anchorTime + (beat - _anchorBeat) * 60 / _bpm;
    }
    final first = barOfBeat(_anchorBeat) + 1;
    final bar = barOfBeat(beat);
    if (bar < first) {
      return _anchorTime +
          (beat - _anchorBeat) / _beatsIn(first - 1) * barSeconds(first - 1);
    }
    return _line(bar - first) +
        (beat - beatOfBar(bar)) / _beatsIn(bar) * barSeconds(bar);
  }

  double _beatsIn(int bar) => beatOfBar(bar + 1) - beatOfBar(bar);

  // When the bar [i] + 1 after the anchor's starts.
  double _line(int i) {
    final first = barOfBeat(_anchorBeat) + 1;
    if (_lines.isEmpty) {
      // What is left of the anchor's bar.
      _lines.add(
        _anchorTime +
            (beatOfBar(first) - _anchorBeat) /
                _beatsIn(first - 1) *
                barSeconds(first - 1),
      );
    }
    while (_lines.length <= i) {
      _lines.add(_lines.last + barSeconds(first + _lines.length - 1));
    }
    return _lines[i];
  }

  /// Seconds bar [bar] lasts: its own length where [followBars] gives one,
  /// else its beats at the transport's tempo.
  double barSeconds(int bar) {
    final own = _barSeconds?.call(bar);
    return own != null && own.isFinite && own > 0
        ? own
        : _beatsIn(bar) * 60 / _bpm;
  }

  /// From [at] on a bar lasts as long as [source] says, in seconds, and its
  /// beats are spread evenly inside it; where [source] answers null the bar
  /// runs at the transport's tempo. A recorded song's bars are as long as
  /// the band played them, and the song is the master: the click follows.
  /// Null gives every bar the transport's tempo again.
  void followBars(double? Function(int bar)? source, {required double at}) {
    _retime(_bpm, at);
    _barSeconds = source;
  }

  /// What the source of [followBars] answers is about to change (another
  /// part of the song goes on the coming bars). Called before the change:
  /// the new answers hold from [at] on, and the beat sounding then keeps the
  /// place the old ones gave it.
  void remap({required double at}) {
    if (_barSeconds != null) _retime(_bpm, at);
  }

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
    _lines.clear();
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
    if (_barSeconds != null) {
      // Bar lines found on the old bar grid end here.
      final time = timeOfBeat(fromBeat);
      _anchorBeat = fromBeat;
      _anchorTime = time;
      _lines.clear();
    }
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
