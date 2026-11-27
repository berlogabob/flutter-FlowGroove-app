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

/// A band as a recording has it: on four beats in nine a louder hit beside
/// the beat as well, 12 to 38 ms before or after it (a pushed note, a fill,
/// another player's own feel), and a kick that booms on.
Int16List _busySong(double bpm, double downbeatMs) {
  final pcm = _song(bpm, downbeatMs);
  final noise = Random(3);
  final stray = Random(5);
  final beat = 60 / bpm;
  void add(double from, int samples, double Function(double t) wave) {
    final start = (from * _rate).round();
    for (var i = 0; i < samples && start + i < pcm.length; i++) {
      if (start + i < 0) continue;
      pcm[start + i] = (pcm[start + i] + wave(i / _rate)).round().clamp(
        -32768,
        32767,
      );
    }
  }

  for (var n = 0; ; n++) {
    final at = downbeatMs / 1000 + n * beat;
    if (at >= pcm.length / _rate) break;
    if (stray.nextInt(9) < 4) {
      final off =
          (0.012 + 0.026 * stray.nextDouble()) * (stray.nextBool() ? 1 : -1);
      add(
        at + off,
        _rate ~/ 40,
        (t) => 30000 * (2 * noise.nextDouble() - 1) * exp(-t / 0.008),
      );
    }
    if (n.isEven) {
      add(at, _rate ~/ 4, (t) => 9000 * sin(2 * pi * 55 * t) * exp(-t / 0.12));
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

  for (final (bpm, downbeatMs) in [
    (134.0, 12.0),
    (96.0, 853.0),
    (100.008, 16.0),
    (118.0, 219.0),
  ]) {
    test(
      'stray hits and a booming kick do not move the grid of a $bpm song',
      () {
        // The search alone leaves such a song a block and a half out (17 ms):
        // heard as a click that is off from the first bar on.
        final grid = estimateGrid(_busySong(bpm, downbeatMs), _rate)!;
        final beat = 60000 / bpm;
        final beats = ((grid.firstDownbeatMs - downbeatMs) / beat).round();
        final first = grid.firstDownbeatMs - (downbeatMs + beats * beat);
        final lastBeat = (175000 / beat).floor();
        final last = first + (lastBeat - beats) * (60000 / grid.bpm - beat);
        expect(first.abs(), lessThan(3), reason: 'first bar');
        expect(last.abs(), lessThan(3), reason: 'last bar');
      },
    );
  }

  test('a grid that fits one stretch of the song is not its grid', () {
    // Twenty seconds at 120 and the rest at 123: every hit of the first
    // stretch stands on a 120 grid, and none of the others.
    final pcm = _song(120, 300);
    pcm.setRange(_rate * 20, pcm.length, _song(123, 0));
    expect(fitBeats(pcm, _rate, 0.3, 0.5), isNull);
  });

  test('the debug read-out says how far the song is from its click', () {
    double median(String line) => double.parse(
      RegExp(r'median (-?[0-9.]+) ms').firstMatch(line)!.group(1)!,
    );
    // Bar 0 at the first sample, as the engine has it.
    final on = songOnClick(_song(120, 0), _rate, bpm: 120);
    expect(median(on), closeTo(0, 1.5));
    expect(on, contains('100% within 10 ms'));
    final late = songOnClick(_song(120, 20), _rate, bpm: 120);
    expect(median(late), closeTo(20, 1.5));
    expect(late, contains(' 0% within 10 ms'));
  });

  test('a tone with no hits is left on the grid the search found', () {
    final tone = Int16List(_rate * 30);
    for (var i = 0; i < tone.length; i++) {
      tone[i] = (4000 * sin(2 * pi * 220 * i / _rate)).round();
    }
    expect(fitBeats(tone, _rate, 0.3, 0.5), isNull);
  });
}
