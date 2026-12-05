import '../models/live_transport.dart';

/// Derives the current bar/beat/phase for [t] at server time [nowServerMs].
///
/// When the transport is stopped the position is held at the anchor bar.
/// Otherwise the elapsed beats since the anchor map onto the host's bar grid.
(int bar, int beat, double phase) livePosition(LiveTransport t, int nowServerMs) {
  if (!t.playing) {
    return (bar: t.anchorBar, beat: 0, phase: 0.0);
  }

  final double beatMs = 60000 / t.bpm;
  final double beatsF = (nowServerMs - t.anchorServerMs) / beatMs;
  final int whole = beatsF.floor();
  final int total = t.anchorBar * t.beatsPerBar + whole;
  final int bar = (total / t.beatsPerBar).floor();

  return (
    bar: bar,
    beat: total - bar * t.beatsPerBar,
    phase: beatsF - whole,
  );
}

/// Returns the section id shown for [bar]: the queued section once its bar,
/// otherwise the currently playing one.
String? liveSectionAt(LiveTransport t, int bar) {
  if (t.queuedId != null && t.queuedAtBar != null && bar >= t.queuedAtBar!) {
    return t.queuedId;
  }
  return t.playingId;
}
