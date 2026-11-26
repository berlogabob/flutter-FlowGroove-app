import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_soloud/flutter_soloud.dart';

import '../soloud_host.dart';
import 'voice_backend.dart';

/// [VoiceBackend] on the shared SoLoud engine: a sample is a SoLoud source
/// held in memory, a voice is scheduled on the engine clock.
///
/// Bus 0 is the engine itself and has no gain; buses from 1 up are mixing
/// buses, created when first used.
class SoLoudBackend implements VoiceBackend {
  final _sources = <int, ({AudioSource source, double seconds, int rate})>{};
  final _voices = <int, ({SoundHandle handle, double end, int sample})>{};
  final _buses = <int, Bus>{};
  final _busGains = <int, double>{};
  final _latencyAge = Stopwatch();
  var _nextSample = 1;
  var _hardwareLatency = 0.0;

  /// Voices the engine refused to start (its voice limit, a freed sample).
  int failedPlays = 0;

  SoLoud get _soloud => SoLoud.instance;

  @override
  Future<void> ensureReady() => SoLoudHost.ensureInit();

  @override
  double get now => _seconds(_soloud.getEngineTime());

  @override
  double get outputLatency {
    // Read rarely: the call takes the mixer's lock, and the value only moves
    // when the output route does.
    // shortcut: 0 where the platform cannot tell (Android 10 and older, web);
    // add the per-route LatencyCalibration when this backend goes live there.
    // A device that has not started yet reports 0: ask again soon.
    final maxAge = _hardwareLatency > 0 ? 2000 : 250;
    if (!_latencyAge.isRunning || _latencyAge.elapsedMilliseconds > maxAge) {
      _latencyAge
        ..reset()
        ..start();
      if (_soloud.isInitialized) {
        _hardwareLatency = _seconds(_soloud.getHardwareOutputLatency());
      }
    }
    // The engine clock is the start of the buffer being mixed, which the
    // device plays one buffer later.
    return SoLoudHost.bufferSize / SoLoudHost.sampleRate + _hardwareLatency;
  }

  @override
  Future<int> loadPcm(
    Float32List pcm, {
    required int sampleRate,
    int channels = 1,
  }) async {
    final id = _nextSample++;
    final source = await _soloud.loadMem(
      'seq-${identityHashCode(this)}-$id.wav',
      floatWav(pcm, sampleRate: sampleRate, channels: channels),
    );
    _sources[id] = (
      source: source,
      seconds: pcm.length / channels / sampleRate,
      rate: sampleRate,
    );
    return id;
  }

  @override
  void unload(int sample) {
    final loaded = _sources.remove(sample);
    if (loaded == null || !_soloud.isInitialized) return;
    void dispose() {
      if (!_soloud.isInitialized) return;
      unawaited(_soloud.disposeSource(loaded.source).catchError((_) {}));
    }

    // Disposing a source stops every voice of it, waiting ones included, so
    // it waits for the last voice already scheduled with this sample.
    final now = this.now;
    var last = now;
    for (final voice in _voices.values) {
      if (voice.sample == sample && voice.end > last) last = voice.end;
    }
    if (last <= now) return dispose();
    Timer(Duration(milliseconds: ((last - now) * 1e3).ceil() + 50), dispose);
  }

  @override
  void keepRunning({required bool on}) {
    if (!on) {
      // A mixing bus counts as a voice that never ends, so while one exists
      // the device is never idle and never stops. They come back, with
      // their gains, with the next voice that plays in them.
      for (final bus in _buses.values) {
        bus.dispose();
      }
      _buses.clear();
    }
    _soloud.setAudioDeviceIdleTimeout(
      on ? null : const Duration(milliseconds: 500),
    );
  }

  @override
  void schedule(List<VoiceEvent> batch) {
    final now = this.now;
    _voices.removeWhere((_, voice) => voice.end < now);
    for (final event in batch) {
      switch (event) {
        case PlayVoice():
          _play(event);
        case StopVoice():
          final voice = _voices[event.voice];
          if (voice == null) break;
          if (event.fade > 0) {
            _soloud.fadeScheduled(
              voice.handle,
              _time(event.at),
              0,
              _time(event.fade),
              thenStop: true,
            );
          } else {
            _soloud.stopScheduled(voice.handle, _time(event.at));
          }
          _voices[event.voice] = (
            handle: voice.handle,
            end: event.at + event.fade,
            sample: voice.sample,
          );
        case CancelVoice():
          final voice = _voices.remove(event.voice);
          // Not awaited: stop() waits for the voice-ended event.
          if (voice != null) {
            unawaited(_soloud.stop(voice.handle).catchError((_) {}));
          }
      }
    }
  }

  void _play(PlayVoice event) {
    final sample = _sources[event.sample];
    if (sample == null) {
      failedPlays++;
      return;
    }
    final duration = event.duration;
    final frames = voiceFrames(
      event,
      engineRate: SoLoudHost.sampleRate,
      sampleRate: sample.rate,
    );
    final start = _atFrame(frames.start, SoLoudHost.sampleRate);
    final stop = frames.stop;
    try {
      final handle = _soloud.playScheduled(
        sample.source,
        start,
        duration: stop == null
            ? null
            : _atFrame(stop, SoLoudHost.sampleRate) - start,
        busId: _busId(event.bus),
        volume: event.gain,
      );
      // At its voice limit the engine does not throw: it hands back no
      // handle (or steals an older voice of the same sample).
      if (handle.id <= 0) {
        failedPlays++;
        return;
      }
      // While the voice still waits for its start time, a seek is exact.
      if (frames.seek > 0) {
        _soloud.seek(handle, _atFrame(frames.seek, sample.rate));
      }
      _voices[event.voice] = (
        handle: handle,
        end: event.at + (duration ?? sample.seconds - event.offset),
        sample: event.sample,
      );
    } on Exception catch (error) {
      // One missing click must not stop the pump.
      failedPlays++;
      debugPrint('[SoLoudBackend] voice not started: $error');
    }
  }

  int _busId(int bus) => bus == 0
      ? 0
      : (_buses[bus] ??= _soloud.createMixingBus()
              ..playOnEngine(volume: _busGains[bus] ?? 1))
            .busId;

  // Kept, not applied, until a voice plays in the bus: making the bus here
  // would start the device as soon as a song is attached.
  @override
  void setBusGain(int bus, double gain) {
    if (bus == 0) throw ArgumentError.value(bus, 'bus', 'bus 0 has no gain');
    _busGains[bus] = gain;
    final handle = _buses[bus]?.soundHandle;
    if (handle != null) _soloud.setVolume(handle, gain);
  }

  static double _seconds(Duration duration) => duration.inMicroseconds / 1e6;

  static Duration _time(double seconds) =>
      Duration(microseconds: (seconds * 1e6).round());

  // The middle of a frame is 11 microseconds from its edges at 44.1 kHz, so
  // the mixer's own rounding of this time gives the same frame back.
  static Duration _atFrame(int frame, int rate) =>
      Duration(microseconds: (frame * 1e6 / rate).round());
}

/// The frames the mixer is asked for: where [event] starts and is cut, on
/// the engine's clock, and where it starts in its sample.
///
/// The mixer rounds a time to a whole frame by itself. Rounding here, once,
/// is what lets voices follow each other without a seam, as the bars of a
/// stem do:
/// - the end of one and the start of the next are the same instant, so they
///   get the same frame, never one apart;
/// - a voice leaves the mixer's resampler one frame late, so it is cut one
///   frame later than its length, or its last frame would be lost and the
///   next voice would begin with a hole;
/// - the place in the sample moves by what the start was rounded by, so the
///   next voice reads on from the frame where this one stopped.
// shortcut: seamless only for a sample at the engine's own rate; at another
// rate a join keeps one frame at half level. Stems are loaded at that rate.
// shortcut: SoLoud takes the seek as a 32-bit float, which is coarser than a
// frame past 256 s: there about one join in four skips or repeats a frame
// (no hole). Load long stems in chunks if that is ever heard.
@visibleForTesting
({int start, int? stop, int seek}) voiceFrames(
  PlayVoice event, {
  required int engineRate,
  required int sampleRate,
}) {
  final duration = event.duration;
  final start = (event.at * engineRate).round();
  final rounded = start / engineRate - event.at;
  return (
    start: start,
    stop: duration == null
        ? null
        : ((event.at + duration) * engineRate).round() + 1,
    seek: math.max(0, ((event.offset + rounded) * sampleRate).round()),
  );
}

/// [pcm] as a 32-bit float WAV file, the form SoLoud loads from memory
/// without changing a sample.
@visibleForTesting
Uint8List floatWav(
  Float32List pcm, {
  required int sampleRate,
  required int channels,
}) {
  final data = pcm.buffer.asUint8List(pcm.offsetInBytes, pcm.lengthInBytes);
  int tag(String text) => text.codeUnits.reversed.fold(0, (v, c) => v << 8 | c);
  final header = ByteData(44)
    ..setUint32(0, tag('RIFF'), Endian.little)
    ..setUint32(4, 36 + data.length, Endian.little)
    ..setUint32(8, tag('WAVE'), Endian.little)
    ..setUint32(12, tag('fmt '), Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 3, Endian.little) // IEEE float
    ..setUint16(22, channels, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    ..setUint32(28, sampleRate * channels * 4, Endian.little)
    ..setUint16(32, channels * 4, Endian.little)
    ..setUint16(34, 32, Endian.little)
    ..setUint32(36, tag('data'), Endian.little)
    ..setUint32(40, data.length, Endian.little);
  return (BytesBuilder(copy: false)
        ..add(header.buffer.asUint8List())
        ..add(data))
      .takeBytes();
}
