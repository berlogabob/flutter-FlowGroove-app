import 'dart:math' as math;

import '../backing_engine.dart';
import 'sequencer.dart';
import 'transport.dart';

/// Reported when a transport bar has been heard, with what the backing did
/// on it.
class BackingBar {
  const BackingBar(this.track, this.bar);

  final StemTrack track;
  final int bar;
}

/// Pre-rendered stems played bar by bar on the transport, steered by launch
/// and stop commands that take effect on a bar line.
///
/// Each bar is its own voice per stem, one bar long, so a command never has
/// to stop a sounding voice: the bar that is playing ends by itself and the
/// next one reads the command.
class StemTrack implements Track {
  StemTrack({
    required this.samples,
    required this.barSeconds,
    required this.renderBpm,
  });

  /// One loaded sample per stem; stem `i` plays on bus `i + 1`.
  final List<int> samples;

  /// Length of a song bar inside the stems.
  final double barSeconds;

  /// The tempo the stems were rendered at. At any other transport tempo the
  /// backing is silent: out of time is worse than absent.
  final double renderBpm;

  /// Launches and stops of one transport run, by bar.
  final commands = <BackingCommand>[];

  /// The transport run [commands] belong to. Bars start again at 0 on every
  /// start, so in any other run the track is silent.
  int run = 0;

  /// Adds [command] after the others that take effect on the same bar.
  void add(BackingCommand command) {
    final index = commands.indexWhere((other) => other.atBar > command.atBar);
    commands.insert(index < 0 ? commands.length : index, command);
  }

  /// The command in force on [bar]: the last one at or before it.
  BackingCommand? commandAt(int bar) {
    BackingCommand? found;
    for (final command in commands) {
      if (command.atBar > bar) break;
      found = command;
    }
    return found;
  }

  /// The song bar that sounds on transport [bar], or null for silence.
  int? songBarAt(int bar) {
    final command = commandAt(bar);
    if (command == null || command.kind != BackingKind.launch) return null;
    final elapsed = bar - command.atBar;
    if (!command.loop && elapsed >= command.bars) return null;
    return command.fromBar + (command.loop ? elapsed % command.bars : elapsed);
  }

  @override
  Iterable<SeqHit> hits(
    Transport transport,
    double fromBeat,
    double toBeat,
  ) sync* {
    final inTempo = (transport.bpm - renderBpm).abs() < 0.001;
    for (var bar = transport.barOfBeat(fromBeat); ; bar++) {
      final beat = transport.beatOfBar(bar);
      if (beat >= toBeat) return;
      if (beat < fromBeat) continue;
      yield SeqHit(beat, length: 0, payload: BackingBar(this, bar));
      final songBar = transport.runs == run ? songBarAt(bar) : null;
      if (songBar == null || !inTempo) continue;
      // Never longer than the transport's own bar, or a bar would leak into
      // the next one when the click's bar is shorter than the song's.
      final seconds = math.min(
        barSeconds,
        (transport.beatOfBar(bar + 1) - beat) * 60 / transport.bpm,
      );
      for (var stem = 0; stem < samples.length; stem++) {
        yield SeqHit(
          beat,
          length: seconds,
          sample: samples[stem],
          bus: stem + 1,
          offset: songBar * barSeconds,
          duration: seconds,
        );
      }
    }
  }
}
