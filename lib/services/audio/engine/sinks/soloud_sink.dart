import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';

import '../../soloud_host.dart';
import '../audio_sink.dart';

/// [AudioSink] implementation backed by `flutter_soloud`'s buffer-stream API.
///
/// [recover] moves SoLoud to the current default output device and rebuilds
/// this sink's stream.
///
/// The SoLoud engine is shared with the tuner tone, drums and MIDI, so this
/// sink never calls `deinit()`: it only stops and frees its own stream.
///
/// `pushFrames` converts the renderer's Float32 PCM to 16-bit signed PCM
/// (the format `setBufferStream` defaults to: `BufferType.s16le`) and feeds
/// it via `addAudioDataStream`. Calling `pushFrames` before [open] is a safe
/// no-op so callers don't need to track sink readiness themselves.
class NativeSoLoudSink implements AudioSink {
  final _events = StreamController<SinkEvent>.broadcast();

  AudioSource? _stream;
  SoundHandle? _handle;
  int _sampleRate = 48000;
  int _channels = 1;

  /// A close or a newer open leaves an older one that still waits behind.
  int _session = 0;
  bool _open = false;

  @override
  Stream<SinkEvent> get events => _events.stream;

  /// The sample rate the sink is currently (or was most recently) opened at.
  int get deviceSampleRate => _sampleRate;

  @override
  Future<void> open({required int sampleRate, required int channels}) async {
    _sampleRate = sampleRate;
    _channels = channels;
    final session = ++_session;
    try {
      await SoLoudHost.ensureInit();
      if (session != _session) return;
      _stream = SoLoud.instance.setBufferStream(
        maxBufferSizeDuration: const Duration(seconds: 30),
        // `released` frees already-played samples so the buffer stays bounded
        // for indefinite playback. `preserved` accumulates every played sample
        // and hits maxBufferSizeDuration after ~30s, stopping the metronome
        // (~60 beats at 120 BPM).
        bufferingType: BufferingType.released,
        bufferingTimeNeeds: 0.1,
        sampleRate: sampleRate,
        channels: channels > 1 ? Channels.stereo : Channels.mono,
      );
      _handle = SoLoud.instance.play(_stream!);
      _open = true;
    } catch (e) {
      _open = false;
      _events.add(SinkEvent(SinkEventType.error, e));
    }
  }

  @override
  bool get isOpen => _open;

  @override
  void pushFrames(Float32List pcm) {
    if (!_open || _stream == null) return;
    final pcm16 = Int16List(pcm.length);
    for (var i = 0; i < pcm.length; i++) {
      pcm16[i] = (pcm[i].clamp(-1.0, 1.0) * 32767).round();
    }
    try {
      SoLoud.instance.addAudioDataStream(_stream!, pcm16.buffer.asUint8List());
    } catch (e) {
      _events.add(SinkEvent(SinkEventType.error, e));
    }
  }

  @override
  void replaceQueued(Float32List pcm) {
    // Nothing between reading the depth and emptying the stream: what is
    // played in between would be heard twice.
    final played = max(0, pcm.length ~/ _channels - framesQueued);
    try {
      if (_open) SoLoud.instance.resetBufferStream(_stream!);
    } catch (e) {
      _events.add(SinkEvent(SinkEventType.error, e));
      return;
    }
    pushFrames(Float32List.sublistView(pcm, played * _channels));
  }

  @override
  int get framesQueued {
    if (!_open || _stream == null) return 0;
    try {
      // Bytes; SoLoud keeps every sample as a 32-bit float.
      return SoLoud.instance.getBufferSize(_stream!) ~/ 4 ~/ _channels;
    } on Object {
      return 0;
    }
  }

  @override
  Future<void> recover({required int atFrame}) async {
    _open = false;
    final session = _session;
    final handle = _handle;
    final stream = _stream;
    _handle = null;
    _stream = null;
    try {
      if (handle != null && SoLoud.instance.isInitialized) {
        await SoLoud.instance.stop(handle);
      }
      if (stream != null && SoLoud.instance.isInitialized) {
        await SoLoud.instance.disposeSource(stream);
      }
      // Follow the system's current default output, keeping every other
      // player's sources alive. The scheduler re-pumps from `atFrame`, so this
      // sink only needs a fresh stream; it does not replay any audio itself.
      if (SoLoud.instance.isInitialized) {
        await SoLoud.instance.changeDevice();
      }
      if (session != _session) return;
      await open(sampleRate: _sampleRate, channels: _channels);
      // `open()` swallows its own failures (sets `_open = false` and emits
      // `SinkEventType.error`) instead of throwing, so this await never
      // throws on failure. Only report success to the scheduler when the
      // reopen actually left the sink usable; otherwise the `error` event
      // already emitted by `open()` is the right (and only) signal.
      if (_open) {
        // `recovered`, NOT `deviceChanged`: the scheduler answers
        // `deviceChanged` by recovering, so emitting it on success made
        // recovery re-enter itself forever — each cycle a process-wide
        // deinit()+init() with the feeder disabled throughout (#151).
        _events.add(const SinkEvent(SinkEventType.recovered));
      }
    } catch (e) {
      _events.add(SinkEvent(SinkEventType.error, e));
    }
  }

  @override
  Future<void> close() async {
    _open = false;
    _session++;
    final handle = _handle;
    final stream = _stream;
    _handle = null;
    _stream = null;
    try {
      if (handle != null && SoLoud.instance.isInitialized) {
        await SoLoud.instance.stop(handle);
      }
      if (stream != null && SoLoud.instance.isInitialized) {
        await SoLoud.instance.disposeSource(stream);
      }
    } catch (_) {
      // Best-effort teardown; nothing left to recover into on close().
    }
    // `_events` stays open: the metronome client reuses this sink for the
    // next start, and a closed controller would throw on its first event.
  }
}
