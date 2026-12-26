import 'dart:typed_data';

import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/services/audio/midi/drum_loop_renderer.dart';
import 'package:flutter_test/flutter_test.dart';

/// Frames where a sound starts after at least 50 ms of silence.
List<int> _onsets(Int16List pcm, int rate) {
  final onsets = <int>[];
  var quiet = rate;
  for (var i = 0; i < pcm.length; i++) {
    if (pcm[i] == 0) {
      quiet++;
      continue;
    }
    if (quiet >= rate ~/ 20) onsets.add(i);
    quiet = 0;
  }
  return onsets;
}

void main() {
  // Two bars: a kick on the one of the first, a snare half way through the
  // second.
  final pattern = MidiPattern(
    name: 'Two bars',
    bars: 2,
    beatsPerBar: 4,
    stepsPerBeat: 4,
    hits: const [
      MidiHit(step: 0, note: 36, vel: 100),
      MidiHit(step: 24, note: 38, vel: 100),
    ],
  );

  test('the pattern goes round on the bars of the song, each hit in its '
      'place in a bar as long as the band played it', () async {
    const rate = 8000;
    // Bars of 1.0 and 0.9 s; past the last one found they stay 0.9 s.
    final pcm = await renderDrumsOnBars(
      pattern,
      const [0, 1, 1.9],
      sampleRate: rate,
      frames: 4 * rate,
    );
    expect(pcm, hasLength(4 * rate));
    final expected = [
      0.0, // bar 0: the kick on its one
      1 + 0.45, // bar 1: the snare half way through 0.9 s
      1.9, // bar 2 is the pattern's first bar again
      2.8 + 0.45,
      3.7,
    ];
    final onsets = _onsets(pcm, rate);
    expect(onsets, hasLength(expected.length));
    for (final (index, seconds) in expected.indexed) {
      // A sound may begin on a zero sample.
      expect(onsets[index], closeTo(seconds * rate, 2), reason: '$seconds s');
    }
  });

  test('bars that are no bars are refused', () {
    for (final bars in [
      [0.0],
      [1.0, 1.0],
      [0.0, 2.0, 1.0],
    ]) {
      expect(
        () => renderDrumsOnBars(pattern, bars, sampleRate: 8000, frames: 40000),
        throwsArgumentError,
        reason: '$bars',
      );
    }
  });
}
