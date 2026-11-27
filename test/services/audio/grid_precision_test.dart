import 'dart:math';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/audio_analysis.dart';
import 'package:flutter_test/flutter_test.dart';

const _rate = 22050;

/// Three minutes of a band on a steady grid: kick on 1 and 3, snare on 2 and
/// 4, hats on the eighths, each hit starting on its exact sample.
Int16List _song(double bpm, double downbeatMs) {
  final pcm = Int16List(_rate * 180);
  final noise = Random(7);
  final eighth = 30 / bpm;
  for (var n = 0; ; n++) {
    final start = ((downbeatMs / 1000 + n * eighth) * _rate).round();
    if (start >= pcm.length) break;
    final kick = n % 4 == 0;
    final snare = n % 4 == 2;
    final length = (_rate * (kick ? 0.1 : 0.03)).round();
    for (var i = 0; i < length && start + i < pcm.length; i++) {
      final t = i / _rate;
      final hit = kick
          ? 22000 * sin(2 * pi * 60 * t) * exp(-t / 0.04)
          : (snare ? 16000 : 2500) *
                (2 * noise.nextDouble() - 1) *
                exp(-t / 0.01);
      pcm[start + i] = (pcm[start + i] + hit).round().clamp(-32768, 32767);
    }
  }
  return pcm;
}

void main() {
  for (final (bpm, downbeatMs) in [
    (123.37, 437.0),
    (96.0, 212.0),
    (140.52, 95.0),
    (119.96, 1003.0),
  ]) {
    test('a click on the grid of a $bpm song stays on its beats', () {
      final grid = estimateGrid(_song(bpm, downbeatMs), _rate)!;
      final beat = 60000 / bpm;
      final found = 60000 / grid.bpm;
      // Which beat is the "one" is another test's matter (kick on 1 and 3
      // are the same here): this one compares on the beat.
      final beats = ((grid.firstDownbeatMs - downbeatMs) / beat).round();
      final first = grid.firstDownbeatMs - (downbeatMs + beats * beat);
      final lastBeat = (175000 / beat).floor();
      final last = first + (lastBeat - beats) * (found - beat);
      expect(first.abs(), lessThan(3), reason: 'first bar');
      expect(last.abs(), lessThan(3), reason: 'last bar');
    });
  }

  test('a tone with no hits is left on the grid the search found', () {
    final tone = Int16List(_rate * 30);
    for (var i = 0; i < tone.length; i++) {
      tone[i] = (4000 * sin(2 * pi * 220 * i / _rate)).round();
    }
    expect(fitBeats(tone, _rate, 0.3, 0.5), isNull);
  });
}
