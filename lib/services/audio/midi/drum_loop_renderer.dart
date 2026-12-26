import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../../../models/midi_pattern.dart';
import 'drum_map.dart';
import 'drum_samples.dart';
import 'render_pause.dart';

Float32List renderLane(
  MidiPattern p,
  DrumLane lane,
  double bpm,
  Float32List sample, {
  int sampleRate = 44100,
  int? frames,
}) {
  final length =
      frames ?? (p.totalSteps / p.stepsPerBeat * 60 / bpm * sampleRate).round();
  final output = Float32List(length);
  if (output.isEmpty) return output;

  for (final hit in p.hits) {
    if (laneForNote(hit.note) != lane) continue;
    final start = (hit.step / p.stepsPerBeat * 60 / bpm * sampleRate).round();
    final gain = hit.vel / 127;
    for (var i = 0; i < sample.length; i++) {
      output[(start + i) % length] += sample[i] * gain;
    }
  }
  return output;
}

/// Mixes the pattern into one mono stem on the backing engine's bar grid.
/// A long stem gives way to the screen through [yieldHook] ([pacedPause]).
Future<Int16List> renderDrumLoop(
  MidiPattern pattern,
  double bpm, {
  required int sampleRate,
  required int frames,
  FutureOr<void> Function()? yieldHook,
}) async {
  final pause = pacedPause(yieldHook);
  final mix = Float32List(frames);
  for (final lane in DrumLane.values) {
    if (!pattern.hits.any((hit) => laneForNote(hit.note) == lane)) continue;
    final samples = renderLane(
      pattern,
      lane,
      bpm,
      drumSample(lane, sampleRate: sampleRate),
      sampleRate: sampleRate,
    );
    await pause();
    if (samples.isEmpty) continue;
    // A second at a time, so that a long song cannot hold the screen.
    for (var from = 0; from < frames; from += sampleRate) {
      final end = min(from + sampleRate, frames);
      for (var i = from; i < end; i++) {
        mix[i] += samples[i % samples.length];
      }
      await pause();
    }
  }
  return _pcm16(mix, sampleRate, pause);
}

Future<Int16List> _pcm16(
  Float32List mix,
  int sampleRate,
  Future<void> Function() pause,
) async {
  final pcm = Int16List(mix.length);
  for (var from = 0; from < mix.length; from += sampleRate) {
    final end = min(from + sampleRate, mix.length);
    for (var i = from; i < end; i++) {
      final value = mix[i].clamp(-1.0, 1.0);
      pcm[i] = (value * (value < 0 ? 32768 : 32767)).round();
    }
    await pause();
  }
  return pcm;
}

/// The pattern under a song whose bars are not all one length (a band
/// recorded without a click): the pattern's bars, round and round, on the
/// song's own bars, each hit as far into its bar as it is in the pattern's.
/// [barStarts] is where the song's bars start, in seconds; bars past the
/// last are as long as the last one. Gives way as [renderDrumLoop] does.
Future<Int16List> renderDrumsOnBars(
  MidiPattern pattern,
  List<double> barStarts, {
  required int sampleRate,
  required int frames,
  FutureOr<void> Function()? yieldHook,
}) async {
  final steps = pattern.beatsPerBar * pattern.stepsPerBeat;
  if (barStarts.length < 2 || pattern.bars < 1 || steps < 1) {
    throw ArgumentError('Invalid bars');
  }
  double startOf(int bar) {
    final i = bar.clamp(0, barStarts.length - 2);
    return barStarts[i] + (bar - i) * (barStarts[i + 1] - barStarts[i]);
  }

  final pause = pacedPause(yieldHook);
  final mix = Float32List(frames);
  final samples = <DrumLane, Float32List>{};
  for (var bar = 0; startOf(bar) * sampleRate < frames; bar++) {
    final start = startOf(bar);
    final length = startOf(bar + 1) - start;
    // Bars must go forward, or this would never reach the end of the song.
    if (!(length > 0)) throw ArgumentError('Invalid bars');
    for (final hit in pattern.hits) {
      final lane = laneForNote(hit.note);
      if (lane == null || hit.step ~/ steps != bar % pattern.bars) continue;
      final at = ((start + hit.step % steps / steps * length) * sampleRate)
          .round();
      final sample = samples[lane] ??= drumSample(lane, sampleRate: sampleRate);
      final gain = hit.vel / 127;
      for (var i = max(0, -at); i < sample.length && at + i < frames; i++) {
        mix[at + i] += sample[i] * gain;
      }
    }
    await pause();
  }
  return _pcm16(mix, sampleRate, pause);
}
