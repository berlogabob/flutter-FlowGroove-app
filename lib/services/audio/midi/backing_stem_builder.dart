import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../../../models/midi_song.dart';
import '../../../utils/bar_math.dart';
import './note_edit.dart';
import 'midi_song_meta_builder.dart';
import 'midi_track_renderer.dart';

/// The stem name of each track, in order: a repeated name gets ' 2', ' 3'.
/// A null name is a silent track: it has no stem.
List<String?> stemNames(Iterable<String?> trackNames) {
  final taken = <String>{};
  return [
    for (final trackName in trackNames)
      if (trackName == null)
        null
      else
        () {
          var name = trackName;
          for (var suffix = 2; !taken.add(name); suffix++) {
            name = '$trackName $suffix';
          }
          return name;
        }(),
  ];
}

/// The stem name of each of [tracks] of [song], as a per-track build names it.
List<String?> trackStemNames(MidiSongData song, List<MidiTrackMeta> tracks) =>
    stemNames([
      for (var i = 0; i < tracks.length; i++)
        (tracks[i].editedNotes?.isNotEmpty ?? song.tracks[i].notes.isNotEmpty)
            ? tracks[i].name
            : null,
    ]);

/// Builds mono stems on a constant target-tempo grid (bars are zero-based).
/// Source tempo changes are flattened so every song bar stays on that grid.
/// Release tails are truncated at the final bar line.
Future<Map<String, Int16List>> buildBackingStems({
  required MidiSongData song,
  required double renderBpm,
  MidiSongMeta? meta,
  bool perTrack = false,
  int sampleRate = 44100,
  int ticksPerBar = 4,
  double? intervalMicros,
  FutureOr<void> Function()? yieldHook,
}) async {
  final interval = intervalMicros ?? 60000000 / renderBpm;
  final bpmScale = renderBpm / song.initialBpm;
  if (sampleRate <= 0 ||
      song.ppq <= 0 ||
      ticksPerBar <= 0 ||
      !renderBpm.isFinite ||
      renderBpm <= 0 ||
      !bpmScale.isFinite ||
      bpmScale <= 0 ||
      !interval.isFinite ||
      interval <= 0 ||
      ticksPerBar * tickIntervalFrames(interval, sampleRate) < 1) {
    throw ArgumentError('Invalid backing tempo or grid');
  }
  final settings = buildMidiSongMeta(song, previous: meta);
  var endTick = 0;
  for (final track in song.tracks) {
    for (final note in track.notes) {
      if (note.tick >= 0 && note.dur > 0) {
        endTick = math.max(endTick, note.tick + note.dur);
      }
    }
  }
  final secondsPerTick = 60 / renderBpm / song.ppq;
  final songBars =
      endTick * secondsPerTick * 1000000 / (ticksPerBar * interval);
  // Floating-point tempo conversion must not add a bar to an exact boundary.
  final nearestBar = songBars.round();
  final bars = (songBars - nearestBar).abs() < 1e-9
      ? nearestBar
      : songBars.ceil();
  final length = barStartFrame(
    bar: bars,
    ticksPerBar: ticksPerBar,
    intervalMicros: interval,
    sampleRate: sampleRate,
    epochFrame: 0,
  );
  final gridSong = MidiSongData(
    ppq: song.ppq,
    tempos: [
      TempoChange(
        tick: 0,
        microsPerQuarter: (60000000 / song.initialBpm).round(),
      ),
    ],
    timeSigs: song.timeSigs,
    tracks: song.tracks,
  );
  final mixes = <String, Float64List>{};
  final stems = <String, Int16List>{};
  final pause = yieldHook ?? () => Future<void>.delayed(Duration.zero);
  final trackNames = trackStemNames(song, settings.tracks);

  // Turns one finished mix into its Int16 stem and lets go of the Float64
  // buffer, which is four times the size of the stem.
  Future<void> finish(String name) async {
    final mix = mixes.remove(name)!;
    var peak = 0.0;
    for (var offset = 0; offset < length; offset += sampleRate) {
      final end = math.min(offset + sampleRate, length);
      for (var i = offset; i < end; i++) {
        peak = math.max(peak, mix[i].abs());
      }
      await pause();
    }
    final gain = peak > 32767 ? 32767 / peak : 1.0;
    final pcm = Int16List(length);
    for (var offset = 0; offset < length; offset += sampleRate) {
      final end = math.min(offset + sampleRate, length);
      for (var i = offset; i < end; i++) {
        pcm[i] = (mix[i] * gain).round().clamp(-32768, 32767);
      }
      await pause();
    }
    stems[name] = pcm;
  }

  for (var t = 0; t < song.tracks.length; t++) {
    final track = song.tracks[t];
    final setting = settings.tracks[t];
    final notes = setting.editedNotes != null
        ? notesFromFlat(setting.editedNotes!)
        : track.notes;
    if ((perTrack || !setting.mute) && notes.isNotEmpty && length > 0) {
      final role = setting.effectiveRole;
      final name = perTrack
          ? trackNames[t]!
          : switch (role) {
              MidiRole.drums => 'Drums',
              MidiRole.bass => 'Bass',
              MidiRole.vocal || MidiRole.lead => 'Lead',
              _ => 'Harmony',
            };
      final mix = mixes.putIfAbsent(name, () => Float64List(length));
      final gain = perTrack ? 1.0 : setting.volume;
      for (final note in notes) {
        if (note.tick < 0 || note.dur <= 0) continue;
        final start = (note.tick * secondsPerTick * sampleRate).round();
        if (start >= length) continue;
        // Rendered once, cut where the stem ends (release tail included).
        final pcm = renderMidiTrack(
          song: gridSong,
          track: MidiTrackData(
            index: track.index,
            name: track.name,
            channel: track.channel,
            program: track.program,
            notes: [
              MidiNote(
                tick: 0,
                dur: note.dur,
                pitch: note.pitch,
                vel: note.vel,
              ),
            ],
          ),
          role: role,
          program: setting.effectiveProgram,
          sampleRate: sampleRate,
          bpmScale: bpmScale,
          maxSeconds: (length - start) / sampleRate,
        );
        // Mixed a second at a time so one long note cannot hold the isolate.
        var offset = 0;
        do {
          final end = math.min(offset + sampleRate, pcm.length);
          for (var i = offset; i < end; i++) {
            mix[start + i] += pcm[i] * gain;
          }
          offset = end;
          await pause();
        } while (offset < pcm.length);
      }
      // A per-track stem is complete here; grouped stems wait for all tracks.
      if (perTrack) await finish(name);
    }
    await pause();
  }

  for (final name in mixes.keys.toList()) {
    await finish(name);
  }
  return stems;
}
