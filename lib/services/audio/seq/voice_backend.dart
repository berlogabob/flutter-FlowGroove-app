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
