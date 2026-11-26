import 'dart:typed_data';

import 'package:flowgroove/services/audio/seq/voice_backend.dart';

/// A [VoiceBackend] with a clock the test moves by hand. It keeps every
/// batch, and the voices that are still scheduled or sounding.
class FakeVoiceBackend implements VoiceBackend {
  @override
  double now = 0;

  @override
  double outputLatency = 0;

  @override
  int sampleRate = 44100;

  /// Every event ever scheduled, in order.
  final events = <VoiceEvent>[];

  /// Voices that were played and not cancelled, by voice id.
  final live = <int, PlayVoice>{};

  final loaded = <int, ({int frames, int sampleRate, int channels})>{};
  final busGains = <int, double>{};
  var _nextSample = 1;
  int readyCalls = 0;

  /// Samples ever loaded, unloaded ones included.
  int get loadCount => _nextSample - 1;

  /// The load with this number (counted from 1) fails instead.
  int? failLoad;

  @override
  Future<void> ensureReady() async => readyCalls++;

  @override
  Future<int> loadPcm(
    Float32List pcm, {
    required int sampleRate,
    int channels = 1,
  }) async {
    if (_nextSample == failLoad) throw StateError('load failed');
    final id = _nextSample++;
    loaded[id] = (
      frames: pcm.length ~/ channels,
      sampleRate: sampleRate,
      channels: channels,
    );
    return id;
  }

  @override
  void unload(int sample) => loaded.remove(sample);

  /// Every [keepRunning] call, in order.
  final holds = <bool>[];

  @override
  void keepRunning({required bool on}) => holds.add(on);

  @override
  void schedule(List<VoiceEvent> batch) {
    for (final event in batch) {
      events.add(event);
      switch (event) {
        case PlayVoice():
          live[event.voice] = event;
        case CancelVoice():
          live.remove(event.voice);
        case StopVoice():
          break;
      }
    }
  }

  @override
  void setBusGain(int bus, double gain) => busGains[bus] = gain;

  /// Start times of the voices that will sound, earliest first.
  List<double> get startTimes =>
      (live.values.map((voice) => voice.at).toList()..sort());
}
