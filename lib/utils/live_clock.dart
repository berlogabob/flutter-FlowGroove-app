import 'dart:async';
import 'dart:math';

import '../models/live_transport.dart';
import '../services/audio/click/contract.dart';

/// Derives the current bar/beat/phase of [transport] at server time `nowServerMs`.
///
/// When the transport is stopped the position is held at the anchor bar.
/// Otherwise the elapsed beats since the anchor map onto the host's bar grid.
({int bar, int beat, double phase}) livePosition(
  LiveTransport transport,
  int nowServerMs,
) {
  final t = transport.at(nowServerMs);
  if (!t.playing) {
    return (bar: t.anchorBar, beat: 0, phase: 0.0);
  }

  final double beatMs = 60000 / t.bpm;
  final double beatsF = (nowServerMs - t.anchorServerMs) / beatMs;
  final int whole = beatsF.floor();
  final int total = t.anchorBar * t.beatsPerBar + whole;
  final int bar = (total / t.beatsPerBar).floor();

  return (bar: bar, beat: total - bar * t.beatsPerBar, phase: beatsF - whole);
}

/// Returns the section id shown for [bar]: the queued section once its bar,
/// otherwise the currently playing one.
String? liveSectionAt(LiveTransport t, int bar) {
  if (t.queuedId != null && t.queuedAtBar != null && bar >= t.queuedAtBar!) {
    return t.queuedId;
  }
  return t.playingId;
}

/// Keeps the click of this device on the beat of a live session: the host's
/// own click and every follower's go through here, so all of them change on
/// the same bar line.
class LiveBeat {
  LiveBeat({required this._nowMs, required this._play});

  /// The session's time, as in [LiveTransport.anchorServerMs].
  final int Function() _nowMs;
  final void Function(SharedBeat beat) _play;

  ({LiveTransport transport, int startMs})? _playing;
  Timer? _change;

  /// Less is not heard; the engines leave it alone too.
  static const _sameMs = 5;

  /// Plays [t], or what comes before it and then [t].
  void follow(LiveTransport t) {
    _change?.cancel();
    final now = _nowMs();
    final before = t.before;
    if (before == null || now >= t.anchorServerMs - _aheadMs(before)) {
      return _set(t);
    }
    // A change on top of a change: what plays goes on until the first one.
    final untilBefore = before.anchorServerMs - _aheadMs(before) - now;
    final waits = _playing != null && untilBefore > 0;
    if (!waits) _set(before);
    _change = Timer(
      Duration(
        milliseconds: waits
            ? untilBefore
            : t.anchorServerMs - _aheadMs(before) - now,
      ),
      () => follow(t),
    );
  }

  /// Takes over a click that already plays [t] and has counted [bar] bars at
  /// its anchor. It keeps its own time until the first change.
  void adopt(LiveTransport t, {required int bar}) {
    _change?.cancel();
    _playing = (
      transport: t,
      startMs: (t.anchorServerMs - bar * t.barMs).round(),
    );
    _play((bpm: t.bpm, beatsPerBar: t.beatsPerBar, grid: null));
  }

  /// The bar, as the click counts them, that begins nearest to [serverMs].
  int barAt(int serverMs) => switch (_playing) {
    (:final transport, :final startMs) => max(
      0,
      ((serverMs - startMs) / transport.barMs).round(),
    ),
    null => 0,
  };

  void stop() {
    _change?.cancel();
    _playing = null;
  }

  /// Late enough for the last click of the old bar to be out, early enough for
  /// the first of the new one: under one of twelve parts of a beat.
  static int _aheadMs(LiveTransport t) =>
      min(40, t.barMs / t.beatsPerBar / 24).floor();

  void _set(LiveTransport t) {
    if (_playing case (transport: final old, :final startMs)
        when old.bpm == t.bpm && old.beatsPerBar == t.beatsPerBar) {
      final off = (t.anchorServerMs - startMs) % t.barMs;
      if (min(off, t.barMs - off) < _sameMs) return;
    }
    // The bars are counted on: pads wait for a bar by its number.
    final startMs = (t.anchorServerMs - barAt(t.anchorServerMs) * t.barMs)
        .round();
    _playing = (transport: t, startMs: startMs);
    _play((
      bpm: t.bpm,
      beatsPerBar: t.beatsPerBar,
      grid: (startMs: startMs, nowMs: _nowMs),
    ));
  }
}
