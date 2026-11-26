import 'dart:math' as math;
import 'dart:typed_data';

/// One instruction for a [VoiceBackend]. Times are seconds on
/// [VoiceBackend.now].
sealed class VoiceEvent {
  const VoiceEvent();
}

/// Start [sample] at [at], sample-exact.
///
/// The caller picks [voice], so later events in the same batch can refer to a
/// voice without waiting for an answer from the backend.
final class PlayVoice extends VoiceEvent {
  const PlayVoice(
    this.voice,
    this.sample,
    this.at, {
    this.gain = 1,
    this.bus = 0,
    this.offset = 0,
    this.duration,
  });

  final int voice;
  final int sample;
  final double at;
  final double gain;
  final int bus;

  /// Seconds into the sample where playback starts.
  final double offset;

  /// Seconds to play; null plays to the end of the sample.
  final double? duration;
}

/// End [voice] at [at], fading out over [fade] seconds first.
final class StopVoice extends VoiceEvent {
  const StopVoice(this.voice, this.at, {this.fade = 0});

  final int voice;
  final double at;
  final double fade;
}

/// Drop [voice] now, whether it is still waiting for its start time or
/// already sounding.
final class CancelVoice extends VoiceEvent {
  const CancelVoice(this.voice);

  final int voice;
}

/// A mixer that plays loaded samples at exact times on its own clock.
///
/// Every musical decision is made in Dart by the sequencer; a backend only
/// does what a batch says. One call per pump keeps it cheap to implement over
/// a platform channel.
abstract class VoiceBackend {
  /// Opens the device. Safe to call again.
  Future<void> ensureReady();

  /// Seconds on the clock that times every voice. It only moves while the
  /// device is running, and it may advance in steps of one mix buffer.
  double get now;

  /// Seconds between a voice's scheduled time and the sound leaving the
  /// device; 0 when the platform cannot tell.
  double get outputLatency;

  /// The mixer's own rate. A sample loaded at this rate is played as it is:
  /// nothing is resampled and voices join on the frame.
  int get sampleRate;

  /// Loads interleaved float PCM and returns its sample id.
  Future<int> loadPcm(
    Float32List pcm, {
    required int sampleRate,
    int channels = 1,
  });

  /// Frees [sample] once the voices already scheduled with it have ended.
  void unload(int sample);

  /// While [on], the device keeps running through silence, and so the clock
  /// keeps moving. A mixer that stops an idle device freezes its clock, and a
  /// frozen clock never reaches the next hit.
  void keepRunning({required bool on});

  /// Applies [batch] in order.
  void schedule(List<VoiceEvent> batch);

  void setBusGain(int bus, double gain);
}

/// The whole frames a mixer is asked for: where [event] starts and is cut,
/// on the engine's clock, and where it starts in its sample.
///
/// A mixer rounds a time to a frame by itself. Rounding here, once, is what
/// lets voices follow each other without a seam, as the bars of a stem do:
/// - the end of one and the start of the next are the same instant, so they
///   get the same frame, never one apart;
/// - the place in the sample moves by what the start was rounded by, so the
///   next voice reads on from the frame where this one stopped;
/// - a mixer that hands a voice out [late] frames after its start cuts it
///   that much later, or the voice would lose its last frames and the next
///   one would begin with a hole.
// shortcut: seamless only for a sample at the engine's own rate; at another
// rate a join is resampled across. Stems are loaded at the engine's rate.
({int start, int? stop, int seek}) voiceFrames(
  PlayVoice event, {
  required int engineRate,
  required int sampleRate,
  int late = 0,
}) {
  final duration = event.duration;
  final start = (event.at * engineRate).round();
  final rounded = start / engineRate - event.at;
  return (
    start: start,
    stop: duration == null
        ? null
        : ((event.at + duration) * engineRate).round() + late,
    seek: math.max(0, ((event.offset + rounded) * sampleRate).round()),
  );
}
