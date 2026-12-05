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
    this.barStarts,
  });

  /// One loaded sample per stem; stem `i` plays on bus `i + 1`.
  final List<int> samples;

  /// Length of a song bar inside the stems.
  final double barSeconds;

  /// The tempo the stems were rendered at. At any other transport tempo the
  /// backing is silent: out of time is worse than absent.
  final double renderBpm;

  /// Where song bar 0, 1, 2 ... starts in the stems, in seconds, for a song
  /// whose bars are not all [barSeconds] long (a band without a click); null
  /// when they are. Bars past either end are as long as the nearest one.
  final List<double>? barStarts;

  /// Seconds into the stems where song bar [bar] starts.
  double startOf(int bar) {
    final starts = barStarts;
    if (starts == null) return bar * barSeconds;
    final i = bar.clamp(0, starts.length - 2);
    return starts[i] + (bar - i) * (starts[i + 1] - starts[i]);
  }

  /// Seconds song bar [bar] lasts.
  double lengthOf(int bar) =>
      barStarts == null ? barSeconds : startOf(bar + 1) - startOf(bar);

  /// How long transport [bar] has to be for the song bar on it, for
  /// [Transport.followBars]. A bar the song is silent on, before a launch
  /// that is waiting, is as long as the bar that launch begins with, so a
  /// count-in is at the tempo the song comes in at. Null: no say, as when
  /// the click has been given another tempo and the song is silent.
  double? secondsOfBar(Transport transport, int bar) {
    if (barStarts == null || transport.runs != run) return null;
    if ((transport.bpm - renderBpm).abs() >= 0.001) return null;
    final songBar = songBarAt(bar);
    if (songBar != null) return lengthOf(songBar);
    for (final command in commands) {
      if (command.atBar > bar && command.kind == BackingKind.launch) {
        return lengthOf(command.fromBar);
      }
    }
    return null;
  }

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
      // Cut where the next bar starts, so the two join on one frame. Only a
      // song bar that is really shorter than the click's ends before that.
      final clickBar = transport.barSeconds(bar);
      final length = lengthOf(songBar);
      final seconds = length < clickBar - 1e-3 ? length : clickBar;
      for (var stem = 0; stem < samples.length; stem++) {
        yield SeqHit(
          beat,
          length: seconds,
          sample: samples[stem],
          bus: stem + 1,
          offset: startOf(songBar),
          duration: seconds,
        );
      }
    }
  }
}
