// ignore_for_file: web_unsafe_total

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'voice_backend.dart';

/// [VoiceBackend] on Web Audio: a sample is an AudioBuffer, a voice is a
/// buffer source started at a time on the context's clock.
///
/// Bus 0 is the context's output and has no gain; buses from 1 up are gain
/// nodes, created when first used.
class WebAudioBackend implements VoiceBackend {
  /// [open] returns the context every sound of the app shares. It is called
  /// when the backend is first needed, never before.
  WebAudioBackend(this._open);

  final web.BaseAudioContext Function() _open;
  web.BaseAudioContext? _opened;
  final _samples = <int, ({web.AudioBuffer buffer, int rate})>{};
  final _voices =
      <
        int,
        ({web.AudioBufferSourceNode source, web.GainNode gain, double level})
      >{};
  final _buses = <int, web.GainNode>{};
  var _nextSample = 1;

  /// Voices that could not be started (their sample was gone).
  int failedPlays = 0;

  web.BaseAudioContext get _audio => _opened ??= _open();

  /// Nothing is awaited here: a browser lets audio start only inside the tap
  /// that asked for it, and this runs in that tap.
  @override
  Future<void> ensureReady() async => _resume();

  // Not awaited: outside a tap the promise can stay pending for ever.
  void _resume() {
    final audio = _audio;
    if (!audio.isA<web.AudioContext>()) return;
    unawaited(
      (audio as web.AudioContext).resume().toDart.then((_) {}, onError: (_) {}),
    );
  }

  @override
  double get now => _opened?.currentTime ?? 0;

  @override
  double get outputLatency {
    final audio = _opened;
    if (audio == null) return 0;
    // Read by name: Safari has no outputLatency, and a context that renders
    // off line has neither.
    double read(String name) {
      final value = (audio as JSObject).getProperty<JSAny?>(name.toJS);
      if (!value.isA<JSNumber>()) return 0;
      final seconds = (value! as JSNumber).toDartDouble;
      return seconds.isFinite && seconds > 0 ? seconds : 0;
    }

    return read('baseLatency') + read('outputLatency');
  }

  /// The device's rate, which a page cannot choose: 44.1 or 48 kHz.
  @override
  int get sampleRate => _audio.sampleRate.round();

  @override
  Future<int> loadPcm(
    Float32List pcm, {
    required int sampleRate,
    int channels = 1,
  }) async {
    final frames = pcm.length ~/ channels;
    final buffer = _audio.createBuffer(channels, frames, sampleRate);
    if (channels == 1) {
      buffer.copyToChannel(pcm.toJS, 0);
    } else {
      for (var channel = 0; channel < channels; channel++) {
        final one = Float32List(frames);
        for (var frame = 0; frame < frames; frame++) {
          one[frame] = pcm[frame * channels + channel];
        }
        buffer.copyToChannel(one.toJS, channel);
      }
    }
    final id = _nextSample++;
    _samples[id] = (buffer: buffer, rate: sampleRate);
    return id;
  }

  // A voice already scheduled holds its buffer, so it plays to its end.
  @override
  void unload(int sample) => _samples.remove(sample);

  // The context's clock runs through silence by itself once it has started.
  @override
  void keepRunning({required bool on}) {
    if (on) _resume();
  }

  @override
  void schedule(List<VoiceEvent> batch) {
    for (final event in batch) {
      switch (event) {
        case PlayVoice():
          _play(event);
        case StopVoice():
          final voice = _voices[event.voice];
          if (voice == null) break;
          if (event.fade > 0) {
            voice.gain.gain
              ..setValueAtTime(voice.level, event.at)
              ..linearRampToValueAtTime(0, event.at + event.fade);
          }
          voice.source.stop(event.at + event.fade);
        case CancelVoice():
          final voice = _voices.remove(event.voice);
          if (voice == null) break;
          // A source that has not begun yet never sounds after this.
          voice.source.stop();
          voice.gain.disconnect();
      }
    }
  }

  void _play(PlayVoice event) {
    final sample = _samples[event.sample];
    if (sample == null) {
      failedPlays++;
      return;
    }
    final audio = _audio;
    final rate = sampleRate;
    // On whole frames, so that the browser has nothing to interpolate and
    // two voices that follow each other join on one frame.
    final frames = voiceFrames(
      event,
      engineRate: rate,
      sampleRate: sample.rate,
    );
    final gain = audio.createGain()..gain.value = event.gain;
    gain.connect(_bus(event.bus));
    final source = audio.createBufferSource()..buffer = sample.buffer;
    source.connect(gain);
    final stop = frames.stop;
    if (stop == null) {
      source.start(frames.start / rate, frames.seek / sample.rate);
    } else {
      source.start(
        frames.start / rate,
        frames.seek / sample.rate,
        (stop - frames.start) / rate,
      );
    }
    _voices[event.voice] = (source: source, gain: gain, level: event.gain);
    source.onended = (web.Event _) {
      if (identical(_voices[event.voice]?.source, source)) {
        _voices.remove(event.voice);
      }
      gain.disconnect();
    }.toJS;
  }

  web.AudioNode _bus(int bus) => bus == 0
      ? _audio.destination
      : _buses[bus] ??= (_audio.createGain()..connect(_audio.destination));

  @override
  void setBusGain(int bus, double gain) {
    if (bus == 0) throw ArgumentError.value(bus, 'bus', 'bus 0 has no gain');
    _bus(bus);
    final param = _buses[bus]!.gain;
    final now = _audio.currentTime;
    // Not cancelAndHoldAtTime: Firefox has no such method.
    param
      ..cancelScheduledValues(now)
      ..setValueAtTime(param.value, now)
      ..linearRampToValueAtTime(gain, now + 0.005);
  }
}
