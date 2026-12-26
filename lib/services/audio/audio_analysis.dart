/// On-device song analysis for the practice-regions auto slicer: transient
/// onsets (MPC-style chop) and a tempo grid suggestion (BPM + first downbeat).
/// Pure Dart over mono PCM; run on the decoded song the screen already holds.
///
/// A function named `...Steps` does the same work in steps of a few ms: the
/// last value is the result, those before it are pauses (see `AudioScan`).
library;

import 'dart:math';
import 'dart:typed_data';

import '../../models/audio_region.dart';

/// Analysis block in samples (~11.6 ms at 22.05 kHz, ~5.8 ms at 44.1 kHz).
const _hop = 256;

/// Samples a scan reads between two pauses (about 6 s of sound).
const _pace = 512 * _hop;

/// Onset strength per [_hop] block: positive change in log energy.
List<double> onsetEnvelope(Int16List pcm) => onsetEnvelopeSteps(pcm).last!;

Iterable<List<double>?> onsetEnvelopeSteps(Int16List pcm) sync* {
  final n = pcm.length ~/ _hop;
  final env = List<double>.filled(n, 0);
  var prev = 0.0;
  for (var i = 0; i < n; i += _pace ~/ _hop) {
    prev = _readEnvelope(pcm, env, i, min(n, i + _pace ~/ _hop), prev);
    yield null;
  }
  yield env;
}

/// Fills blocks [from] to [to]; [before] and the result are the level before
/// the first and of the last one.
double _readEnvelope(
  Int16List pcm,
  List<double> env,
  int from,
  int to,
  double before,
) {
  var prev = before;
  for (var i = from; i < to; i++) {
    var energy = 0.0;
    for (var j = i * _hop; j < (i + 1) * _hop; j++) {
      energy += pcm[j] * pcm[j];
    }
    final level = log(1 + energy / _hop);
    if (i > 0) env[i] = max(0, level - prev);
    prev = level;
  }
  return prev;
}

double _blockMs(num block, int sampleRate) =>
    (block * _hop + _hop / 2) * 1000 / sampleRate;

/// Onset times in ms: local envelope peaks above mean + [sensitivity] × σ,
/// at least [minGapMs] apart. Higher sensitivity = fewer, stronger hits.
List<int> detectOnsets(
  Int16List pcm,
  int sampleRate, {
  double sensitivity = 1.5,
  int minGapMs = 80,
}) => onsetsIn(
  onsetEnvelope(pcm),
  sampleRate,
  sensitivity: sensitivity,
  minGapMs: minGapMs,
);

/// [detectOnsets] for sound that was scanned before: [env] is its
/// [onsetEnvelope].
List<int> onsetsIn(
  List<double> env,
  int sampleRate, {
  double sensitivity = 1.5,
  int minGapMs = 80,
}) {
  if (env.length < 3) return const [];
  final mean = env.reduce((a, b) => a + b) / env.length;
  final sd = sqrt(
    env.map((e) => (e - mean) * (e - mean)).reduce((a, b) => a + b) /
        env.length,
  );
  final threshold = mean + sensitivity * sd;
  final onsets = <int>[];
  for (var i = 1; i < env.length - 1; i++) {
    if (env[i] <= threshold || env[i] < env[i - 1] || env[i] < env[i + 1]) {
      continue;
    }
    final ms = _blockMs(i, sampleRate).round();
    if (onsets.isEmpty || ms - onsets.last >= minGapMs) onsets.add(ms);
  }
  return onsets;
}

double snapBpm(double bpm) => (bpm - bpm.round()).abs() <= 0.05
    ? bpm.roundToDouble()
    : (bpm * 10).round() / 10;

/// Tempo grid suggestion, 4/4 assumed. BPM from the envelope's
/// autocorrelation in 70–180 BPM (beat + half-bar + bar lags), refined
/// ±1 BPM on a beat comb; beat phase from that envelope, downbeat from a
/// trusted first kick (low-band comb fallback). Null for
/// clips under 4 s. [hintBpm] (the song's BPM) picks the octave: the
/// detector can't tell 85 from 170, the song page usually can.
/// ponytail: one global tempo; songs that drift need the manual grid.
({double bpm, int firstDownbeatMs})? estimateGrid(
  Int16List pcm,
  int sampleRate, {
  double? hintBpm,
}) => estimateGridSteps(pcm, sampleRate, hintBpm: hintBpm).last;

/// [envelope] is the sound's [onsetEnvelope], when it is there already.
Iterable<({double bpm, int firstDownbeatMs})?> estimateGridSteps(
  Int16List pcm,
  int sampleRate, {
  double? hintBpm,
  List<double>? envelope,
}) sync* {
  if (pcm.length < sampleRate * 4) {
    yield null;
    return;
  }
  final env = envelope ?? onsetEnvelope(pcm);
  final mean = env.reduce((a, b) => a + b) / env.length;
  final x = [for (final e in env) e - mean];

  double ac(int lag) {
    if (lag >= x.length) return 0;
    var s = 0.0;
    for (var j = lag; j < x.length; j++) {
      s += x[j] * x[j - lag];
    }
    return s;
  }

  double lagOf(double bpm) => 60 * sampleRate / (bpm * _hop);
  // A beat echoes at 2 and 4 beats (half bar, bar in 4/4); a 3:2 or 2:3
  // ghost tempo doesn't, so the sum picks the real beat, not a polyrhythm.
  var coarse = 70.0;
  var bestScore = double.negativeInfinity;
  for (var bpm = 70.0; bpm <= 180; bpm += 0.5) {
    final lag = lagOf(bpm);
    final score =
        ac(lag.round()) + ac((2 * lag).round()) + ac((4 * lag).round());
    if (score > bestScore) (bestScore, coarse) = (score, bpm);
    yield null;
  }
  // Mean envelope on a beat comb; averaging over the whole song makes a
  // fine BPM search far more precise than the autocorrelation lag alone.
  double comb(double start, double step, {List<double>? envelope}) {
    final values = envelope ?? env;
    var s = 0.0;
    var n = 0;
    for (var t = start; t.round() < values.length; t += step, n++) {
      // ±1 block: a hit can round into the neighbouring block.
      final i = t.round();
      s += max(
        values[i],
        max(
          i > 0 ? values[i - 1] : 0,
          i + 1 < values.length ? values[i + 1] : 0,
        ),
      );
    }
    return n == 0 ? 0 : s / n;
  }

  Iterable<({double period, double phase})?> refine(double center) sync* {
    var period = lagOf(center);
    var phase = 0.0;
    var score = -1.0;
    for (var step = 0; step <= 40; step++) {
      final p = lagOf(center - 1 + step * 0.05);
      for (var o = 0; o < p; o++) {
        final v = comb(o.toDouble(), p);
        if (v > score) (score, period, phase) = (v, p, o.toDouble());
      }
      yield null;
    }
    yield (period: period, phase: phase);
  }

  ({double period, double phase})? found;
  for (found in refine(coarse)) {
    yield null;
  }
  var refined = found!;
  final measured = 60 * sampleRate / (refined.period * _hop);
  final metered = meterBpm(env, sampleRate / _hop, measured);
  if (metered != measured) {
    for (found in refine(metered)) {
      yield null;
    }
    refined = found!;
  }
  var period = refined.period;
  var phase = refined.phase;
  var bpm = 60 * sampleRate / (period * _hop);
  // Keep octave hints on the final meter before choosing the downbeat.
  if (hintBpm != null && hintBpm > 0) {
    for (final octave in [bpm * 2, bpm / 2]) {
      if ((octave - hintBpm).abs() < (bpm - hintBpm).abs() &&
          (octave - hintBpm).abs() <= hintBpm * 0.08) {
        bpm = octave;
      }
    }
    period = lagOf(bpm);
    phase %= period;
  }
  var down = phase;
  for (var k = 1; k < 4; k++) {
    final o = phase + k * period;
    if (comb(o, 4 * period) > comb(down, 4 * period)) down = o;
  }
  List<double>? low;
  for (low in _lowEnvelopeSteps(pcm, sampleRate)) {
    yield null;
  }
  final lowEnv = low!;
  final lowScores = [
    for (var k = 0; k < 4; k++)
      comb(phase + k * period, 4 * period, envelope: lowEnv),
  ];
  final lowMax = lowScores.reduce(max);
  final lowMean = lowScores.reduce((a, b) => a + b) / 4;
  // ponytail: assumes kick on 1; syncopated bass/kicks can still need a manual grid.
  if (lowMean > 0 && lowMax / lowMean >= 1.1) {
    down = phase + lowScores.indexOf(lowMax) * period;
  }
  double? kick;
  for (kick in firstKickSteps(pcm, sampleRate)) {
    yield null;
  }
  final phaseSeconds = phase * _hop / sampleRate;
  final beatSeconds = period * _hop / sampleRate;
  final k = kickDownbeatIndex(
    kick,
    phaseSeconds,
    beatSeconds,
    ((down - phase) / period).round(),
  );
  down = phase + k * period;
  ({double downbeat, double beat})? fit;
  for (fit in _fitBeatsSteps(
    pcm,
    sampleRate,
    _blockMs(down, sampleRate) / 1000,
    period * _hop / sampleRate,
  )) {
    yield null;
  }
  if (fit == null) {
    yield (
      bpm: snapBpm(bpm),
      firstDownbeatMs: _blockMs(down, sampleRate).round(),
    );
    return;
  }
  final fitted = 60 / fit.beat;
  yield (
    // Whole when the fit says whole (the engines that only run a whole BPM
    // need it exact), else to a thousandth: a click follows this tempo, and
    // a hundredth of a BPM is 20 ms by the end of four minutes.
    bpm: (fitted - fitted.round()).abs() <= 0.005
        ? fitted.roundToDouble()
        : (fitted * 1000).round() / 1000,
    firstDownbeatMs: (fit.downbeat * 1000).round(),
  );
}

/// A grid found to a block and 0.05 BPM, tightened on the song's own hits:
/// the hit nearest each beat, placed to [_fitStep] samples, and the straight
/// line most of them stand on ([_agreedLine]). In seconds. Null when the
/// hits don't stand on a grid near this one (no drums, free time).
({double downbeat, double beat})? fitBeats(
  Int16List pcm,
  int sampleRate,
  double downbeat,
  double beat,
) => _fitBeatsSteps(pcm, sampleRate, downbeat, beat).last;

Iterable<({double downbeat, double beat})?> _fitBeatsSteps(
  Int16List pcm,
  int sampleRate,
  double downbeat,
  double beat,
) sync* {
  const span = _hop ~/ _fitStep;
  if (pcm.length ~/ _fitStep <= 2 * span || beat <= 0) {
    yield null;
    return;
  }
  Float64List? levels;
  for (levels in _stepLevelsSteps(pcm)) {
    yield null;
  }
  final level = levels!;
  final step = _fitStep / sampleRate;
  var (a, b) = (downbeat, beat);
  // Wide first: the search leaves the first beat up to a block and a half
  // out, and the ends of a long song up to 30 ms more. Tight last: a line
  // that most hits stand within 6 ms of can still lean towards the few that
  // do not (a player behind the others for a part of the song).
  for (final (reach, shift, turn, within) in const [
    (0.04, 0.04, 0.045, _onLine),
    (0.02, 0.02, 0.015, _onLine),
    (0.01, 0.01, 0.006, _onLine),
    (0.01, 0.004, 0.004, _onLine / 2),
  ]) {
    final line = _agreedLine(
      _hitsOnBeats(level, step, a, b, reach),
      a: a,
      b: b,
      shift: shift,
      turn: turn,
      step: step,
      within: within,
    );
    yield null;
    if (line == null) return;
    (a, b) = (line.a, line.b);
  }
  final stand = _standing(level, step, a, b);
  final agrees =
      _holds(stand, pcm.length / sampleRate / b) &&
      (b - beat).abs() <= beat * 0.002 &&
      (a - downbeat).abs() <= 0.05;
  yield agrees ? (downbeat: a, beat: b) : null;
}

/// How far from a line a hit still stands on it, in seconds. A band on a
/// click keeps its hits within a few ms; a hit pushed or laid back on
/// purpose is 15 ms and more away.
const _onLine = 0.006;

/// The share of the hits' weight that has to stand on a line for it to be
/// the song's. Measured on studio recordings: 0.6 to 0.9 on the song's grid,
/// under 0.3 on a grid it does not have.
const _agreed = 0.4;

/// A hit lifts the level by half again at least: measured, steady noise and
/// held notes stay under 0.45, a kick as loud as the mix around it is 0.65.
const _hitRise = 0.5;

/// The share of a song's beats that have a hit standing on them when the
/// grid is the song's. Measured on studio recordings: 0.3 to 0.8 on the
/// song's grid, no more than 0.2 on a grid it does not have.
const _covered = 0.25;

/// How the hits stand on the beats of the grid that starts at [a] with beats
/// of [b] seconds (all of them, or beats 0 to [to]): the weight of the hits
/// no more than [_onLine] from a beat, the weight of all hits near a beat,
/// and how many stand on one.
({double on, double all, int count}) _standing(
  Float64List level,
  double step,
  double a,
  double b, {
  int? to,
}) {
  var (on, all, count) = (0.0, 0.0, 0);
  for (final hit in _hitsOnBeats(
    level,
    step,
    a,
    b,
    0.04,
    from: to == null ? null : 0,
    to: to,
  )) {
    all += hit.w;
    if ((hit.t - a - hit.k * b).abs() > _onLine) continue;
    on += hit.w;
    count++;
  }
  return (on: on, all: all, count: count);
}

/// Whether a grid of [beats] beats that the hits [stand] on like this is the
/// song's. Both are asked: hits that only happen to fall near the beats lie
/// anywhere in the reach, a sixth of them this close to any line; and a grid
/// that fits one stretch of a song that wanders has every hit of that
/// stretch on it and none of the others near it.
bool _holds(({double on, double all, int count}) stand, double beats) =>
    stand.on >= stand.all * _agreed && stand.count >= max(8, beats * _covered);

/// The strongest hit within [reach] seconds of each beat of the grid that
/// starts at [a] with beats of [b] seconds: beat number, time in seconds and
/// strength (the rise in level over a block). Every beat the audio has, or
/// the beats [from] to [to].
List<({double k, double t, double w})> _hitsOnBeats(
  Float64List level,
  double step,
  double a,
  double b,
  double reach, {
  int? from,
  int? to,
}) {
  const span = _hop ~/ _fitStep;
  final steps = (min(reach, b / 5) / step).round();
  final hits = <({double k, double t, double w})>[];
  for (var k = from ?? (-a / b).ceil(); to == null || k <= to; k++) {
    final centre = ((a + k * b) / step).round();
    if (centre + steps >= level.length) break;
    if (centre + steps < span) continue;
    var (best, rise) = (-1, _hitRise);
    for (var i = max(span, centre - steps); i <= centre + steps; i++) {
      final value = level[i] - level[i - span];
      if (value >= rise) (best, rise) = (i, value);
    }
    if (best >= 0) hits.add((k: k.toDouble(), t: best * step, w: rise));
  }
  return hits;
}

/// The straight line t = a + b * k that most of [hits] stand on, looked for
/// within [shift] seconds of the line given and [turn] seconds of turn at
/// either end; `weight` is the hits' weight on it (no more than [within]
/// seconds from it) and `support` its share of all of it.
///
/// Least squares is pulled by every hit off the beat (a pushed note, a fill,
/// a ghost), and in a band's recording that is a third of them. This counts
/// the hits within 4 ms of each line it tries, takes the line with the most,
/// and fits only those.
({double a, double b, double support, double weight, int count})? _agreedLine(
  List<({double k, double t, double w})> hits, {
  required double a,
  required double b,
  required double shift,
  required double turn,
  required double step,
  double within = _onLine,
}) {
  if (hits.length < 2) return null;
  var (low, high, total) = (hits.first.k, hits.first.k, 0.0);
  for (final hit in hits) {
    low = min(low, hit.k);
    high = max(high, hit.k);
    total += hit.w;
  }
  if (total <= 0 || high <= low) return null;
  final mid = (low + high) / 2;
  final half = (high - low) / 2;
  const near = 3;
  final reach = (shift / step).round();
  final turns = (turn / step).round();
  final sums = Float64List(2 * reach + 1);
  var (best, bestShift, bestTurn) = (-1.0, 0, 0);
  for (var t = -turns; t <= turns; t++) {
    sums.fillRange(0, sums.length, 0);
    for (final hit in hits) {
      final off = hit.t - a - hit.k * b - t * step * (hit.k - mid) / half;
      final bin = (off / step).round() + reach;
      if (bin >= 0 && bin < sums.length) sums[bin] += hit.w;
    }
    // The weight within [near] steps of each shift, as a running sum.
    var window = 0.0;
    for (var bin = 0; bin < sums.length + near; bin++) {
      if (bin < sums.length) window += sums[bin];
      if (bin > 2 * near) window -= sums[bin - 2 * near - 1];
      final centre = bin - near;
      if (centre >= 0 && centre < sums.length && window > best) {
        (best, bestShift, bestTurn) = (window, centre - reach, t);
      }
    }
  }
  // As a line through the middle beat, which keeps the sums small.
  var slope = b + bestTurn * step / half;
  var middle = a + mid * b + bestShift * step;
  // A few times over: the hits near the line found move it, and the line
  // moved has other hits near it, until it sits in the middle of them.
  for (var pass = 0; pass < 4; pass++) {
    var (sw, sk, st, skk, skt) = (0.0, 0.0, 0.0, 0.0, 0.0);
    for (final hit in hits) {
      final k = hit.k - mid;
      if ((hit.t - middle - k * slope).abs() > within) continue;
      sw += hit.w;
      sk += hit.w * k;
      st += hit.w * hit.t;
      skk += hit.w * k * k;
      skt += hit.w * k * hit.t;
    }
    final spread = sw * skk - sk * sk;
    if (spread <= 0) break;
    slope = (sw * skt - sk * st) / spread;
    middle = (st - slope * sk) / sw;
  }
  var (on, count) = (0.0, 0);
  for (final hit in hits) {
    if ((hit.t - middle - (hit.k - mid) * slope).abs() > within) continue;
    on += hit.w;
    count++;
  }
  return (
    a: middle - mid * slope,
    b: slope,
    support: on / total,
    weight: on,
    count: count,
  );
}

/// Samples between two places a hit can be put (1.5 ms at 22.05 kHz).
const _fitStep = 32;

/// The level of one block at every [_fitStep] samples and not every block:
/// `level[at] - level[at - _hop ~/ _fitStep]` peaks at the step where a hit
/// starts.
///
/// The level is that of the change from one sample to the next, which is
/// the attack of a hit and little of its body: the boom of a kick swells
/// and falls 60 times a second, and measured whole, each swell is a hit of
/// its own up to a tenth of a second after the real one.
Float64List _stepLevels(Int16List pcm) => _stepLevelsSteps(pcm).last!;

Iterable<Float64List?> _stepLevelsSteps(Int16List pcm) sync* {
  const span = _hop ~/ _fitStep;
  final n = pcm.length ~/ _fitStep;
  final level = Float64List(max(0, n - span + 1));
  var energy = 0.0;
  for (var i = 0; i < n; i += _pace ~/ _fitStep) {
    final to = min(n, i + _pace ~/ _fitStep);
    energy = _readStepLevels(pcm, level, i, to, energy);
    yield null;
  }
  yield level;
}

/// Fills steps [from] to [to] and gives the energy it ended with.
double _readStepLevels(
  Int16List pcm,
  Float64List level,
  int from,
  int to,
  double before,
) {
  const span = _hop ~/ _fitStep;
  double change(int j) {
    final d = (pcm[j] - (j > 0 ? pcm[j - 1] : 0)).toDouble();
    return d * d;
  }

  var energy = before;
  for (var i = from; i < to; i++) {
    for (var j = i * _fitStep; j < (i + 1) * _fitStep; j++) {
      energy += change(j);
    }
    if (i >= span) {
      for (var j = (i - span) * _fitStep; j < (i - span + 1) * _fitStep; j++) {
        energy -= change(j);
      }
    }
    if (i >= span - 1) level[i - span + 1] = log(1 + max(0, energy) / _hop);
  }
  return energy;
}

/// The onset envelope of what is below about 150 Hz: the kick.
List<double> _lowEnvelope(Int16List pcm, int sampleRate) =>
    _lowEnvelopeSteps(pcm, sampleRate).last!;

Iterable<List<double>?> _lowEnvelopeSteps(Int16List pcm, int sampleRate) sync* {
  final lowPcm = Int16List(pcm.length);
  final alpha = 1 - exp(-2 * pi * 150 / sampleRate);
  var low = 0.0;
  for (var i = 0; i < pcm.length; i += _pace) {
    low = _lowPass(pcm, lowPcm, i, min(pcm.length, i + _pace), alpha, low);
    yield null;
  }
  yield* onsetEnvelopeSteps(lowPcm);
}

double _lowPass(
  Int16List pcm,
  Int16List lowPcm,
  int from,
  int to,
  double alpha,
  double before,
) {
  var low = before;
  for (var i = from; i < to; i++) {
    low += alpha * (pcm[i] - low);
    lowPcm[i] = low.round();
  }
  return low;
}

/// Where the bars of a song start, in ms, for its bar 0, 1, 2 ..., followed
/// through a tempo that moves: what a band recorded without a click needs,
/// where one tempo is off within a few bars. [bpm] is the tempo it stays
/// near.
///
/// It starts where the most hits stand on one line at that tempo, and goes
/// bar by bar from there to both ends: each bar line is where the line that
/// most hits of the two bars either side stand on ([_agreedLine]) puts it,
/// looked for near where the bar before says it should be. A hit off the
/// beat is not on that line, and the off-beats are half a beat from where
/// it looks. A bar line the hits around it do not support (a break, an
/// intro without drums) lies straight between its neighbours.
///
/// Null when the hits stand on no beat near this tempo (no hits, free time,
/// a clip under eight beats).
// shortcut: the "one" is the beat with the strongest low end, or the one the
// first kick falls on, as in [estimateGrid]; a song whose kick is not on 1
// needs setting by hand, and so does a count lost across a break the tempo
// changed in.
List<int>? estimateBars(
  Int16List pcm,
  int sampleRate, {
  required double bpm,
  int beatsPerBar = 4,
}) {
  const span = _hop ~/ _fitStep;
  final guide = 60 / bpm;
  final seconds = pcm.length / sampleRate;
  if (!guide.isFinite ||
      guide <= 0 ||
      beatsPerBar < 1 ||
      seconds < 8 * guide ||
      pcm.length ~/ _fitStep <= 2 * span) {
    return null;
  }
  final level = _stepLevels(pcm);
  final step = _fitStep / sampleRate;
  final around = 2 * beatsPerBar;

  // The bar line near [start], with beats of about [beat] seconds: where the
  // line most hits of the two bars either side stand on begins that bar.
  // Null when too few hits stand on any line within [shift] seconds: a hit
  // on every third beat, and [share] of the weight of them all.
  ({double a, double b, double weight, double support})? lineAt(
    double start,
    double beat,
    double shift,
    double share,
  ) {
    var (a, b, weight, support) = (start, beat, 0.0, 0.0);
    // Wide, then again around what that found: a tempo that has just
    // changed puts the far hits out of the first look's reach.
    for (final (look, turn) in [(shift, 0.06), (0.02, 0.03), (0.01, 0.01)]) {
      // Every hit of the four bars alike: a hand's hits lie 10 ms either
      // side of the tempo, a few in a row on the same side, and the bar line
      // is the tempo's.
      final hits = _hitsOnBeats(
        level,
        step,
        a,
        b,
        max(0.04, look),
        from: -around,
        to: around,
      );
      final line = _agreedLine(
        hits,
        a: a,
        b: b,
        shift: min(look, b / 5),
        turn: turn,
        step: step,
        // A hand on a stick lands 10 ms either side of where it means to;
        // the tempo is in where most of them are, not in the tightest few.
        within: 0.015,
      );
      var beats = 0;
      for (var k = -around; k <= around; k++) {
        if (a + k * b >= 0 && a + k * b < seconds) beats++;
      }
      if (line == null ||
          line.support < share ||
          line.count * 3 < beats ||
          beats <= beatsPerBar ||
          (line.b / guide - 1).abs() > 0.12) {
        return null;
      }
      (a, b, weight, support) = (line.a, line.b, line.weight, line.support);
    }
    return (a: a, b: b, weight: weight, support: support);
  }

  // Where the most hits stand on one line at this tempo, whatever its place
  // between the beats (every two fifths of a beat is tried, a fifth either
  // side). Which of its lines is the beat is settled further down.
  ({double a, double b, double weight, double support})? seed;
  for (var at = 0.0; at < seconds; at += guide * 2 / 5) {
    final line = lineAt(at, guide, guide / 5, 0.5);
    if (line != null && line.weight > (seed?.weight ?? 0)) seed = line;
  }
  if (seed == null) return null;

  // From there to both ends. A bar the hits do not place goes where the
  // tempo of the bars before it says, and the look for the next one widens:
  // the tempo may have moved meanwhile.
  final starts = <double>[seed.a];
  final placed = <bool>[true];
  for (final way in const [1, -1]) {
    var (a, b, gap) = (seed.a, seed.b, 0);
    // The bars placed on this way, nearest last: (bars from the seed, start).
    final trail = <(int, double)>[(0, seed.a)];
    var sure = true;
    for (var bar = 1; ; bar++) {
      if (!sure && trail.length >= 3) {
        // One line's tempo is a guess over four bars, and a poor one where
        // few hits stand on it; from such a bar the last four sure bars'
        // tempo is used, or the place drifts away.
        final recent = trail.sublist(max(0, trail.length - 4));
        var (sn, st, snn, snt) = (0.0, 0.0, 0.0, 0.0);
        for (final (n, t) in recent) {
          sn += n;
          st += t;
          snn += n * n;
          snt += n * t;
        }
        final count = recent.length;
        b =
            ((count * snt - sn * st) / (count * snn - sn * sn)).abs() /
            beatsPerBar;
      }
      final at = a + way * b * beatsPerBar;
      if (at < 0 || at >= seconds) break;
      // A third of the weight will do to go on from, where half was asked
      // to start from: the look is narrow, and going on without a line is
      // how the place gets lost. Such a line is only followed, though: the
      // bar line itself is put between its neighbours.
      final line = lineAt(at, b, min(0.04 + 0.015 * gap, b / 5), 0.35);
      sure = line != null && line.support >= 0.5;
      (a, b, gap) = line == null ? (at, b, gap + 1) : (line.a, line.b, 0);
      if (sure) trail.add((bar, a));
      if (way > 0) {
        starts.add(a);
        placed.add(sure);
      } else {
        starts.insert(0, a);
        placed.insert(0, sure);
      }
    }
  }
  // Straight between the bars that were placed; before the first and after
  // the last one the tempo next to them goes on.
  for (var i = 0; i < starts.length; i++) {
    if (placed[i]) continue;
    final before = placed.lastIndexOf(true, i);
    final after = placed.indexOf(true, i);
    if (before < 0 || after < 0) continue;
    starts[i] =
        starts[before] +
        (starts[after] - starts[before]) * (i - before) / (after - before);
  }
  // A song followed on less than two bars in three was not followed: what
  // lies between is a guess, and a click on a guess is worse than no bars.
  final sureBars = placed.where((sure) => sure).length;
  if (starts.length < 2 || sureBars * 3 < starts.length * 2) return null;

  // What was followed is a line of hits a beat apart, from wherever the
  // most stood: a hi-hat's off-beats stand on one as well as the beats do,
  // and so do its sixteenths. Which of the four is the beat, and which beat
  // the "one", is settled as [estimateGrid] settles it for a song at one
  // tempo, so that the same song gets the same count either way: the beat
  // is where the envelope is strongest over the whole song, the "one" where
  // the low end is.
  final parts = 4 * beatsPerBar;
  double place(int bar, int part) {
    final length = bar + 1 < starts.length
        ? starts[bar + 1] - starts[bar]
        : starts[bar] - starts[bar - 1];
    return starts[bar] + part * length / parts;
  }

  final env = onsetEnvelope(pcm);
  final lowEnv = _lowEnvelope(pcm, sampleRate);
  final weights = List<double>.filled(parts, 0);
  final lows = List<double>.filled(parts, 0);
  for (var bar = 0; bar < starts.length; bar++) {
    for (var part = 0; part < parts; part++) {
      // ±1 block: a hit can round into the neighbouring block.
      final block = (place(bar, part) * sampleRate / _hop).round();
      var (all, low) = (0.0, 0.0);
      for (var i = max(0, block - 1); i <= block + 1 && i < env.length; i++) {
        all = max(all, env[i]);
        low = max(low, lowEnv[i]);
      }
      weights[part] += all;
      lows[part] += low;
    }
  }
  double over(List<double> of, int off) {
    var sum = 0.0;
    for (var beat = 0; beat < beatsPerBar; beat++) {
      sum += of[4 * beat + off];
    }
    return sum;
  }

  var off = 0;
  for (var quarter = 1; quarter < 4; quarter++) {
    if (over(weights, quarter) > over(weights, off)) off = quarter;
  }
  int strongest(List<double> of) {
    var best = 0;
    for (var beat = 1; beat < beatsPerBar; beat++) {
      if (of[4 * beat + off] > of[4 * best + off]) best = beat;
    }
    return best;
  }

  var one = strongest(weights);
  final lowSum = over(lows, off);
  final lowOne = strongest(lows);
  if (lowSum > 0 && lows[4 * lowOne + off] * beatsPerBar / lowSum >= 1.1) {
    one = lowOne;
  }
  // Only an on-beat first kick may overrule the whole song.
  final kick = firstKickSeconds(pcm, sampleRate);
  if (kick != null) {
    var bar = 0;
    while (bar + 1 < starts.length && place(bar + 1, off) <= kick) {
      bar++;
    }
    final beat = (place(bar, parts) - place(bar, 0)) / beatsPerBar;
    final nearest = ((kick - place(bar, off)) / beat).round();
    if ((kick - place(bar, off) - nearest * beat).abs() <= beat / 4) {
      one = nearest % beatsPerBar;
    }
  }
  // Each bar line of this count, looked for once more where it now is: the
  // ones followed began on another beat, and a tempo that changes inside
  // such a bar is not halfway between its two ends.
  final bars = <int>[];
  void add(double at, double beat) {
    if (at < 0 || at >= seconds) return;
    final line = lineAt(at, beat, 0.02, 0.5);
    bars.add(((line?.a ?? at) * 1000).round());
  }

  final first = (starts[1] - starts[0]) / beatsPerBar;
  add(place(0, 4 * one + off) - first * beatsPerBar, first);
  for (var bar = 0; bar < starts.length; bar++) {
    add(
      place(bar, 4 * one + off),
      (place(bar, parts) - starts[bar]) / beatsPerBar,
    );
  }
  return AudioGrid.validBars(bars) ? bars : null;
}

/// What [estimateGrid] [found] as the song's grid, with the song's own bars
/// where it holds no one tempo ([gridWithBars]). [pcm] is at 22.05 kHz, as
/// the Song Map analyses it; [hintBpm] is the song page's tempo, if it has
/// one.
AudioGrid gridOfSong(
  Int16List pcm,
  ({double bpm, int firstDownbeatMs}) found,
  int durationMs, [
  double? hintBpm,
]) => gridWithBars(
  pcm,
  22050,
  AudioGrid(
    bpm: found.bpm,
    offsetMs: found.firstDownbeatMs.clamp(0, durationMs),
  ),
  hintBpm: hintBpm,
);

/// [found], the one-tempo grid of [estimateGrid], or the same song with the
/// bars it has of its own when it does not hold that tempo: when clearly
/// more of its hits stand on bar lines followed through the audio
/// ([estimateBars]) than on the grid's beats.
///
/// Not "when a bar line is off the grid": followed bar by bar, a recording
/// made to a click still shows bars 20 ms off it, where one instrument plays
/// behind the others (an intro before the drums come in). The grid is the
/// better click there.
// shortcut: a song that holds its tempo and leaves it for a part (a slow
// ending) keeps the grid; it needs its bars set by hand there.
AudioGrid gridWithBars(
  Int16List pcm,
  int sampleRate,
  AudioGrid found, {
  double? hintBpm,
}) {
  final beats = found.beatsPerBar;
  final level = _stepLevels(pcm);
  final step = _fitStep / sampleRate;
  final beat = found.barMs / beats / 1000;
  final grid = _standing(level, step, found.offsetMs / 1000, beat);
  // A song that holds the grid's tempo is followed at it. One that does not
  // has smeared the search for it, which then lands on twice its tempo or
  // four thirds of it: the tempo of its stretches is the one to follow.
  final bars = estimateBars(
    pcm,
    sampleRate,
    bpm: _holds(grid, pcm.length / sampleRate / beat)
        ? found.bpm
        : _nearHint(
            _tempoOfParts(pcm, sampleRate, hintBpm) ?? found.bpm,
            hintBpm,
          ),
    beatsPerBar: beats,
  );
  if (bars == null) return found;
  var (on, all, count) = (0.0, 0.0, 0);
  for (var i = 0; i + 1 < bars.length; i++) {
    final bar = _standing(
      level,
      step,
      bars[i] / 1000,
      (bars[i + 1] - bars[i]) / 1000 / beats,
      to: beats - 1,
    );
    (on, all, count) = (on + bar.on, all + bar.all, count + bar.count);
  }
  // The bars have to be the song's as a grid has to be, and have twice as
  // many hits standing on them as the grid has. Measured: followed bar by
  // bar, a recording made to a click has about as many on either, and up to
  // half as many again where it is played loosely, which is still the
  // grid's song; one that wanders has three times as many on its bars, even
  // where a grid fits a stretch of it.
  if (!_holds((on: on, all: all, count: count), (bars.length - 1.0) * beats) ||
      count < grid.count * 2) {
    return found;
  }
  return AudioGrid(
    bpm:
        (60000000 * beats * (bars.length - 1) / (bars.last - bars.first))
            .round() /
        1000,
    offsetMs: bars.first,
    beatsPerBar: beats,
    bars: bars,
  );
}

/// How a song's hits sit on the click it is given, as a line for the log of
/// a debug build. [pcm] is the song as the engine plays it, mono at about
/// 22 kHz, with bar 0 at its first sample; the click is [bpm], or the bars
/// at [barStarts] (seconds). The number to read is the median: how far the
/// hits are after (+) or before (-) the click, in ms.
String songOnClick(
  Int16List pcm,
  int sampleRate, {
  required double bpm,
  List<double>? barStarts,
  int beatsPerBar = 4,
}) {
  const span = _hop ~/ _fitStep;
  if (pcm.length ~/ _fitStep <= 2 * span || bpm <= 0) return 'too short';
  final level = _stepLevels(pcm);
  final step = _fitStep / sampleRate;
  final offs = <double>[];
  void take(double a, double b, {int? to}) {
    for (final hit in _hitsOnBeats(
      level,
      step,
      a,
      b,
      0.04,
      from: to == null ? null : 0,
      to: to,
    )) {
      offs.add((hit.t - a - hit.k * b) * 1000);
    }
  }

  if (barStarts == null) {
    take(0, 60 / bpm);
  } else {
    for (var i = 0; i + 1 < barStarts.length; i++) {
      take(
        barStarts[i],
        (barStarts[i + 1] - barStarts[i]) / beatsPerBar,
        to: beatsPerBar - 1,
      );
    }
  }
  if (offs.isEmpty) return 'no hits near the click';
  offs.sort();
  final near = offs.where((off) => off.abs() <= 10).length;
  return '${offs.length} hits, median '
      '${offs[offs.length ~/ 2].toStringAsFixed(1)} ms, '
      '${(100 * near / offs.length).round()}% within 10 ms';
}

/// [bpm], or the tempo nearest [hint] (the song page's) that two, three or
/// four of its beats make of each other, when that is within 8% of it: a
/// search that landed on twice the song's tempo, or on four thirds of it, is
/// put right by the tempo the band wrote down.
double _nearHint(double bpm, double? hint) {
  if (hint == null || hint <= 0) return bpm;
  var best = bpm;
  for (final ratio in const [2.0, 0.5, 4 / 3, 0.75, 1.5, 2 / 3]) {
    if ((bpm * ratio - hint).abs() < (best - hint).abs()) best = bpm * ratio;
  }
  return (best - hint).abs() <= hint * 0.08 ? best : bpm;
}

/// The tempo most half-minute stretches of a song have, each searched as
/// [estimateGrid] searches a song. Null for a clip under half a minute.
double? _tempoOfParts(Int16List pcm, int sampleRate, double? hintBpm) {
  final part = 30 * sampleRate;
  final found = <double>[];
  for (var start = 0; start + part <= pcm.length; start += part ~/ 2) {
    final grid = estimateGrid(
      Int16List.sublistView(pcm, start, start + part),
      sampleRate,
      hintBpm: hintBpm,
    );
    if (grid != null) found.add(grid.bpm);
  }
  if (found.isEmpty) return null;
  found.sort();
  return found[found.length ~/ 2];
}

/// Lua's beat + bar meter comparison, interpolating fractional AC lags.
double meterBpm(List<double> strength, double rate, double bpm) {
  final n = strength.length;
  if (rate <= 0 || bpm <= 0 || n <= (4 * rate * 60 / (bpm * 3 / 4)).ceil()) {
    return bpm;
  }
  final mean = strength.reduce((a, b) => a + b) / n;
  double at(int k) {
    var sum = 0.0;
    for (var i = 0; i < n - k; i++) {
      sum += (strength[i] - mean) * (strength[i + k] - mean);
    }
    return sum / (n - k);
  }

  double ac(double lag) {
    final k = lag.floor();
    final fraction = lag - lag.floor();
    return at(k) * (1 - fraction) + at(k + 1) * fraction;
  }

  double score(double candidate) {
    final beat = rate * 60 / candidate;
    return ac(beat) + ac(4 * beat);
  }

  return score(bpm * 3 / 4) > score(bpm) ? bpm * 3 / 4 : bpm;
}

/// Only an on-beat first kick may override the full-song downbeat comb.
int kickDownbeatIndex(double? kick, double phase, double period, int comb) {
  if (kick == null) return comb;
  final beats = (kick - phase) / period;
  final beat = (beats + 0.5).floor();
  return (beats - beat).abs() <= 0.25 ? beat % 4 : comb;
}

/// First low-band drum entry, using kick.lua's cascaded 110 Hz biquads and
/// 10 ms energy buckets. Null for silence; callers gate against the beat phase.
double? firstKickSeconds(Int16List pcm, int sampleRate) =>
    firstKickSteps(pcm, sampleRate).last;

Iterable<double?> firstKickSteps(Int16List pcm, int sampleRate) sync* {
  if (sampleRate <= 220 || pcm.isEmpty) {
    yield null;
    return;
  }
  final filter = _KickFilter(sampleRate);
  for (var i = 0; i < pcm.length; i += _pace) {
    filter.read(pcm, i, min(pcm.length, i + _pace));
    yield null;
  }
  yield kickEntrySeconds(filter.finish(), 100);
}

class _KickFilter {
  _KickFilter(this.sampleRate) {
    final w = 2 * pi * 110 / sampleRate;
    final c = cos(w);
    final alpha = sin(w) / (2 * 0.70710678);
    final a0 = 1 + alpha;
    b0 = (1 - c) / (2 * a0);
    b1 = (1 - c) / a0;
    a1 = -2 * c / a0;
    a2 = (1 - alpha) / a0;
  }

  final int sampleRate;
  late final double b0;
  late final double b1;
  late final double a1;
  late final double a2;
  double z1 = 0;
  double z2 = 0;
  double z3 = 0;
  double z4 = 0;
  double sum = 0;
  int bucket = 0;
  int count = 0;
  final low = <double>[];

  void read(Int16List pcm, int from, int to) {
    for (var i = from; i < to; i++) {
      final next = i * 100 ~/ sampleRate;
      if (next != bucket) {
        low.add(sum / count);
        bucket = next;
        sum = 0;
        count = 0;
      }
      final x = pcm[i] / 32768;
      final y = b0 * x + z1;
      z1 = b1 * x - a1 * y + z2;
      z2 = b0 * x - a2 * y;
      final value = b0 * y + z3;
      z3 = b1 * y - a1 * value + z4;
      z4 = b0 * y - a2 * value;
      sum += value * value;
      count++;
    }
  }

  List<double> finish() {
    if (count > 0) low.add(sum / count);
    return low;
  }
}

/// Pure envelope decoder, also used by the Lua reference's synthetic checks.
double? kickEntrySeconds(List<double> low, double rate) {
  if (low.isEmpty) return null;
  final energy = [for (final x in low) log(1 + 1e4 * x)];
  final onsets = [
    for (var i = 0; i < energy.length; i++)
      max(0, energy[i] - (i == 0 ? 0 : energy[i - 1])),
  ];
  final sorted = [...energy]..sort();
  if (sorted.last == 0) return null;
  final median =
      (sorted[(sorted.length - 1) ~/ 2] + sorted[sorted.length ~/ 2]) / 2;
  final window = max(1, rate.round());
  var sum = 0.0;
  var entry = -1;
  for (var i = 0; i < energy.length; i++) {
    sum += energy[i] - (i >= window ? energy[i - window] : 0);
    if (sum / min(i + 1, window) >= 0.5 * median) {
      entry = i;
      break;
    }
  }
  if (entry < 0) return null;
  final peaks = [...onsets]..sort();
  final threshold = peaks[(0.97 * peaks.length).ceil() - 1];
  int? strongest;
  for (
    var i = max(0, (entry - rate).ceil());
    i <= min(onsets.length - 1, (entry + 0.5 * rate).floor());
    i++
  ) {
    if (onsets[i] > (i == 0 ? 0 : onsets[i - 1]) &&
        onsets[i] >= (i + 1 == onsets.length ? 0 : onsets[i + 1])) {
      if (onsets[i] > threshold) {
        strongest = i;
        break;
      }
      if (strongest == null || onsets[i] > onsets[strongest]) strongest = i;
    }
  }
  return (strongest ?? entry) / rate;
}

/// Candidate section cuts where the song's texture changes, strongest
/// first, at least a window apart. Per bar (or 2 s without a grid):
/// loudness, low/mid/high band energy, brightness and hit density,
/// z-scored; a cut scores the distance between the window (~6 s, or
/// [windowUnits]) before and after it. Musicians phrase in 4 bars, so the strongest 4-bar phase
/// is favoured. `strength` is in standard deviations above the mean cut.
/// ponytail: texture only, no harmony (chroma); a verse→chorus change with
/// the same band density and chords can be missed, mark that one by ear.
List<({int ms, double strength})> sectionCuts(
  Int16List pcm,
  int sampleRate, {
  AudioGrid? grid,
  int? windowUnits,
}) => sectionCutSteps(
  pcm,
  sampleRate,
  grid: grid,
  windowUnits: windowUnits,
).last!;

Iterable<List<({int ms, double strength})>?> sectionCutSteps(
  Int16List pcm,
  int sampleRate, {
  AudioGrid? grid,
  int? windowUnits,
}) sync* {
  final durationMs = pcm.length * 1000 ~/ sampleRate;
  final unitMs = grid?.barMs ?? 2000.0;
  // ~6 s each side, in whole 4-bar phrases: 4 bars of a fast song is too
  // short to tell a section from a fill.
  final window =
      windowUnits ??
      (grid == null ? 4 : max(1, (6000 / unitMs / 4).ceil()) * 4);
  final startMs = grid == null
      ? 0.0
      : grid.offsetMs - (grid.offsetMs / unitMs).floor() * unitMs;
  final starts = [
    for (var t = startMs; t + unitMs <= durationMs; t += unitMs) t,
  ];
  if (starts.length < 2 * window + 1) {
    yield const [];
    return;
  }

  List<double>? onsets;
  for (onsets in onsetEnvelopeSteps(pcm)) {
    yield null;
  }
  final bands = _Bands(pcm, sampleRate, onsets!);
  final features = <List<double>>[];
  for (final t in starts) {
    final from = (t * sampleRate / 1000).round();
    final to = min(pcm.length, ((t + unitMs) * sampleRate / 1000).round());
    features.add(bands.read(from, to));
    yield null;
  }
  for (var f = 0; f < features.first.length; f++) {
    final column = [for (final row in features) row[f]];
    final mean = column.reduce((a, b) => a + b) / column.length;
    final sd = sqrt(
      column.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
          column.length,
    );
    for (final row in features) {
      row[f] = sd == 0 ? 0 : (row[f] - mean) / sd;
    }
  }

  // novelty[k]: change at the start of unit k.
  final novelty = List<double>.filled(starts.length, 0);
  for (var k = window; k <= starts.length - window; k++) {
    var d = 0.0;
    for (var f = 0; f < features.first.length; f++) {
      var before = 0.0;
      var after = 0.0;
      for (var j = 0; j < window; j++) {
        before += features[k - 1 - j][f];
        after += features[k + j][f];
      }
      d += pow((after - before) / window, 2);
    }
    novelty[k] = sqrt(d);
  }
  if (grid != null) {
    // Peaks only: a change's slopes are wide and would outvote its phase.
    final phaseScore = List<double>.filled(4, 0);
    for (var k = 1; k < novelty.length - 1; k++) {
      if (novelty[k] >= novelty[k - 1] && novelty[k] >= novelty[k + 1]) {
        phaseScore[k % 4] += novelty[k];
      }
    }
    final phase = phaseScore.indexOf(phaseScore.reduce(max));
    for (var k = 0; k < novelty.length; k++) {
      if (k % 4 != phase) novelty[k] *= 0.6;
    }
  }
  final scored = [
    for (var k = window; k <= starts.length - window; k++) novelty[k],
  ];
  final mean = scored.reduce((a, b) => a + b) / scored.length;
  final sd = sqrt(
    scored.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
        scored.length,
  );
  final peaks = [
    for (var k = window; k <= starts.length - window; k++)
      if (novelty[k] >= novelty[k - 1] &&
          (k + 1 >= novelty.length || novelty[k] >= novelty[k + 1]))
        k,
  ]..sort((a, b) => novelty[b].compareTo(novelty[a]));
  final picked = <int>[];
  for (final k in peaks) {
    if (picked.every((p) => (p - k).abs() >= window)) picked.add(k);
  }
  yield [
    for (final k in picked)
      (
        ms: starts[k].round(),
        strength: sd == 0 ? 0.0 : (novelty[k] - mean) / sd,
      ),
  ];
}

/// The texture of a song from one place to the next: two one-pole low-passes
/// split it into <200 Hz, mid, >2.5 kHz.
class _Bands {
  _Bands(this.pcm, int sampleRate, this.env)
    : a1 = 1 - exp(-2 * pi * 200 / sampleRate),
      a2 = 1 - exp(-2 * pi * 2500 / sampleRate);

  final Int16List pcm;
  final List<double> env;
  final double a1;
  final double a2;
  double lp1 = 0;
  double lp2 = 0;
  int sample = 0;

  List<double> read(int from, int to) {
    var all = 0.0;
    var low = 0.0;
    var mid = 0.0;
    var high = 0.0;
    var crossings = 0;
    for (; sample < from; sample++) {
      lp1 += a1 * (pcm[sample] - lp1);
      lp2 += a2 * (pcm[sample] - lp2);
    }
    for (var i = from; i < to; i++, sample++) {
      final s = pcm[i].toDouble();
      lp1 += a1 * (s - lp1);
      lp2 += a2 * (s - lp2);
      all += s * s;
      low += lp1 * lp1;
      mid += (lp2 - lp1) * (lp2 - lp1);
      high += (s - lp2) * (s - lp2);
      if (i > from && (s >= 0) != (pcm[i - 1] >= 0)) crossings++;
    }
    final n = max(1, to - from);
    final b0 = from ~/ 256;
    final b1 = min(env.length, to ~/ 256);
    var hits = 0.0;
    for (var b = b0; b < b1; b++) {
      hits += env[b];
    }
    return [
      log(1 + all / n),
      log(1 + low / n),
      log(1 + mid / n),
      log(1 + high / n),
      crossings / n,
      hits / max(1, b1 - b0),
    ];
  }
}

/// The [count] strongest of [cuts], in time order.
List<int> topSectionCuts(List<({int ms, double strength})> cuts, int count) =>
    [for (final cut in cuts.take(count)) cut.ms]..sort();

/// How many [cuts] to start with: one fewer than the song map's sections
/// when it has any, otherwise the clearly strong ones (half a σ up).
int suggestedSectionCuts(
  List<({int ms, double strength})> cuts, {
  int songSections = 0,
}) => songSections > 1
    ? min(songSections - 1, cuts.length)
    : cuts.where((cut) => cut.strength >= 0.5).length;

/// Where the band comes in, in ms, when the song opens in free time: a sung
/// or spoken opening whose hits do not stand on the beats of [grid] before
/// the band. Null when the song plays on the grid from its start (a guitar
/// riff the drums join later is on the grid), when the band is in within
/// two bars, or when no entry is found. [pcm] is at [sampleRate].
int? freeTimeEntryMs(Int16List pcm, int sampleRate, AudioGrid grid) =>
    freeTimeEntrySteps(pcm, sampleRate, grid).last;

Iterable<int?> freeTimeEntrySteps(
  Int16List pcm,
  int sampleRate,
  AudioGrid grid,
) sync* {
  double? kick;
  for (kick in firstKickSteps(pcm, sampleRate)) {
    yield null;
  }
  yield null;
  if (kick == null || !grid.bpm.isFinite || grid.bpm <= 0) return;
  Float64List? levels;
  for (levels in _stepLevelsSteps(pcm)) {
    yield null;
  }
  final level = levels!;
  final step = _fitStep / sampleRate;
  final beats = grid.beatsPerBar;
  var (on, all, count, bars) = (0.0, 0.0, 0, 0);
  // The grid's own bars (its bar map where it has one), each wholly before
  // the entry, as [gridWithBars] weighs them.
  for (var k = grid.barAt(0).ceil(); ; k++) {
    final start = grid.msOfBar(k) / 1000;
    final end = grid.msOfBar(k + 1) / 1000;
    if (end > kick) break;
    final bar = _standing(
      level,
      step,
      start,
      (end - start) / beats,
      to: beats - 1,
    );
    (on, all, count, bars) = (
      on + bar.on,
      all + bar.all,
      count + bar.count,
      bars + 1,
    );
  }
  if (bars < 2) return;
  yield _holds((on: on, all: all, count: count), bars * beats * 1.0)
      ? null
      : (kick * 1000).round();
}
