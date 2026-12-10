import 'dart:math';
import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/services/audio/audio_analysis.dart';
import 'package:flutter_test/flutter_test.dart';

const _rate = 22050;

/// Three minutes of a band whose tempo is [bpmAt] at each moment: kick on 1
/// and 3, snare on 2 and 4, hats on the eighths. Returns the audio and where
/// its beats are, in seconds. Nothing sounds while [silent] says so.
///
/// [loose] is how far, in seconds, a hit typically lands from its place (a
/// hand on a stick, not a machine); the beats returned are the places meant.
(Int16List, List<double>) _song(
  double Function(double t) bpmAt, {
  bool Function(double t)? silent,
  double loose = 0,
}) {
  final pcm = Int16List(_rate * 180);
  final noise = Random(7);
  final hand = Random(11);
  final beats = <double>[];
  var t = 0.437;
  for (var n = 0; ; n++) {
    // The sum of twelve uniform numbers, less 6, is close to a bell curve.
    var slip = -6.0;
    for (var i = 0; i < 12; i++) {
      slip += hand.nextDouble();
    }
    final start = ((t + slip * loose) * _rate).round();
    if (start >= pcm.length) break;
    if (n.isEven) beats.add(t);
    final kick = n % 4 == 0;
    final snare = n % 4 == 2;
    final length = (_rate * (kick ? 0.1 : 0.03)).round();
    for (var i = 0; i < length && start + i < pcm.length; i++) {
      final s = i / _rate;
      final hit = kick
          ? 22000 * sin(2 * pi * 60 * s) * exp(-s / 0.04)
          : (snare ? 16000 : 2500) *
                (2 * noise.nextDouble() - 1) *
                exp(-s / 0.01);
      if (silent?.call(t) ?? false) continue;
      pcm[start + i] = (pcm[start + i] + hit).round().clamp(-32768, 32767);
    }
    t += 30 / bpmAt(t);
  }
  return (pcm, beats);
}

AudioGrid _analyse(Int16List pcm) {
  final found = estimateGrid(pcm, _rate)!;
  return gridWithBars(
    pcm,
    _rate,
    AudioGrid(bpm: found.bpm, offsetMs: found.firstDownbeatMs),
  );
}

void main() {
  final wandering = <String, double Function(double)>{
    'wanders 1% either way': (t) => 120 * (1 + 0.01 * sin(2 * pi * t / 60)),
    'speeds up 2% over the song': (t) => 120 * (1 + 0.02 * t / 180),
    'plays the chorus 1.5% faster': (t) => t > 60 && t < 100 ? 121.8 : 120,
    'slows down 4% and comes back': (t) => 96 * (1 - 0.04 * sin(pi * t / 180)),
  };
  for (final MapEntry(key: name, value: bpmAt) in wandering.entries) {
    test('a song that $name gets its own bars', () {
      final (pcm, beats) = _song(bpmAt);
      final grid = _analyse(pcm);
      final bars = grid.bars!;
      // Every bar of the song, less the last few (the hits run out).
      expect(bars.length, greaterThan(beats.length ~/ 4 - 4));
      // 8 ms: a tempo that steps in one beat is rounded over two bars; a
      // click that close to a hit is still heard as one with it.
      for (final (bar, ms) in bars.indexed) {
        expect(ms, closeTo(beats[bar * 4] * 1000, 8), reason: 'bar $bar');
      }
      expect(grid.offsetMs, bars.first);
      final average = 240000 * (bars.length - 1) / (bars.last - bars.first);
      expect(grid.bpm, closeTo(average, 0.001));
    });
  }

  test('bars follow the tempo, not every loose hit of a human drummer', () {
    final (pcm, beats) = _song(
      (t) => 120 * (1 + 0.01 * sin(2 * pi * t / 60)),
      loose: 0.008,
    );
    final bars = _analyse(pcm).bars!;
    expect(bars.length, greaterThan(beats.length ~/ 4 - 4));
    for (final (bar, ms) in bars.indexed) {
      expect(ms, closeTo(beats[bar * 4] * 1000, 12), reason: 'bar $bar');
    }
  });

  test('a song at one tempo keeps the grid it had', () {
    final (pcm, _) = _song((t) => 123.37);
    final found = estimateGrid(pcm, _rate)!;
    final grid = AudioGrid(bpm: found.bpm, offsetMs: found.firstDownbeatMs);
    expect(gridWithBars(pcm, _rate, grid), same(grid));
  });

  test('a song on a click keeps its grid where one player is behind it', () {
    // Half a minute before the drums come in, played 20 ms late. Followed
    // bar by bar those bars are 20 ms off the grid, and the grid is still
    // the song's: the click belongs on the drums that follow.
    final (pcm, beats) = _song((t) => 123.37, silent: (t) => t < 30);
    final noise = Random(5);
    for (final beat in beats.where((t) => t < 30)) {
      final start = ((beat + 0.02) * _rate).round();
      for (var i = 0; i < _rate ~/ 30; i++) {
        pcm[start +
            i] = (9000 * (2 * noise.nextDouble() - 1) * exp(-i / _rate / 0.01))
            .round();
      }
    }
    final found = estimateGrid(pcm, _rate)!;
    final grid = AudioGrid(bpm: found.bpm, offsetMs: found.firstDownbeatMs);
    expect(gridWithBars(pcm, _rate, grid), same(grid));
    const beatMs = 60000 / 123.37;
    final off = (found.firstDownbeatMs - 437) % beatMs;
    expect(min(off, beatMs - off), lessThan(3));
  });

  test('the bars go on through a break in the right count', () {
    final (pcm, beats) = _song(
      (t) => 120 * (1 + 0.01 * sin(2 * pi * t / 60)),
      silent: (t) => t > 80 && t < 88,
    );
    final bars = _analyse(pcm).bars!;
    for (final (bar, ms) in bars.indexed) {
      final at = beats[bar * 4];
      // Inside the break nothing says where the bars are; around it they
      // must still be the song's.
      if (at > 78 && at < 90) continue;
      expect(ms, closeTo(at * 1000, 8), reason: 'bar $bar');
    }
  });

  test('a tone with no hits gets no bars', () {
    final tone = Int16List(_rate * 30);
    for (var i = 0; i < tone.length; i++) {
      tone[i] = (4000 * sin(2 * pi * 220 * i / _rate)).round();
    }
    const grid = AudioGrid(bpm: 120);
    expect(gridWithBars(tone, _rate, grid), same(grid));
    // Steady noise has no hits either, however loud.
    final noise = Random(3);
    final hiss = Int16List.fromList([
      for (var i = 0; i < _rate * 30; i++)
        (6000 * (2 * noise.nextDouble() - 1)).round(),
    ]);
    expect(estimateBars(hiss, _rate, bpm: 120), isNull);
    expect(estimateBars(Int16List(_rate), _rate, bpm: 120), isNull);
  });
}
