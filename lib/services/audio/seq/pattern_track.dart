import 'dart:math' as math;

import '../../../models/midi_pattern.dart';
import '../midi/drum_map.dart';
import 'sequencer.dart';
import 'transport.dart';

/// Reported when a step of a [PatternTrack] has been heard.
class DrumStep {
  const DrumStep(this.track, this.index);

  final PatternTrack track;
  final int index;
}

/// A drum pattern that loops on the transport.
///
/// Each hit is a one-shot sample at its step, so a mute, a cell edit or a
/// tempo change needs no rendering: the next fill simply reads the new state.
/// The loop is as long as the pattern itself and is never padded to the
/// click's bar.
class PatternTrack implements Track {
  PatternTrack({
    required this.pattern,
    required this.sampleFor,
    required this.firstBar,
    Map<DrumLane, double>? gains,
    this.speed = 1,
  }) : gains = gains ?? {};

  MidiPattern pattern;

  /// The pattern's tempo over the transport's: 0.75 plays it at three
  /// quarters of the click.
  double speed;

  /// Gain per lane; a lane at 0 is muted. Lanes not listed play at 1.
  final Map<DrumLane, double> gains;

  /// The loaded sample and its length in seconds for a lane, or null.
  ({int id, double seconds})? Function(DrumLane lane) sampleFor;

  /// The bar the pattern starts on when the music starts (after a count-in).
  int Function() firstBar;

  /// Set when the pattern was added while the transport was already playing:
  /// it starts at [bar] of transport run [run]. In any other run that bar
  /// number means nothing, and the pattern starts at [firstBar].
  ({int run, int bar})? launch;

  @override
  Iterable<SeqHit> hits(
    Transport transport,
    double fromBeat,
    double toBeat,
  ) sync* {
    final steps = pattern.totalSteps;
    if (steps <= 0 || pattern.stepsPerBeat <= 0 || speed <= 0) return;
    final launch = this.launch;
    final origin = transport.beatOfBar(
      launch != null && launch.run == transport.runs
          ? launch.bar
          // A run that went on counting bars begins after the count-in, and
          // the pattern begins with it, from its first step.
          : math.max(firstBar(), transport.firstBar),
    );
    final stepBeats = 1 / (pattern.stepsPerBeat * speed);
    final loopBeats = steps * stepBeats;
    for (
      var pass = math.max(0, ((fromBeat - origin) / loopBeats).floor());
      ;
      pass++
    ) {
      final passBeat = origin + pass * loopBeats;
      if (passBeat >= toBeat) return;
      for (var step = 0; step < steps; step++) {
        final beat = passBeat + step * stepBeats;
        if (beat >= toBeat) return;
        if (beat < fromBeat) continue;
        yield SeqHit(beat, length: 0, payload: DrumStep(this, step));
        for (final hit in pattern.hits) {
          if (hit.step != step) continue;
          final lane = laneForNote(hit.note);
          if (lane == null) continue;
          final gain = (gains[lane] ?? 1) * hit.vel / 127;
          final sample = sampleFor(lane);
          if (sample == null || gain <= 0) continue;
          yield SeqHit(
            beat,
            length: sample.seconds,
            sample: sample.id,
            gain: gain,
          );
        }
      }
    }
  }
}
