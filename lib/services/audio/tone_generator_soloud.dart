import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import 'soloud_host.dart';

/// Click-free reference tone generator backed by SoLoud's native oscillator.
class ToneGenerator {
  ToneGenerator({@visibleForTesting SoLoud? soloud}) : _injected = soloud;

  final SoLoud? _injected;
  SoLoud get _soloud => _injected ?? SoLoud.instance;

  AudioSource? _source;
  SoundHandle? _handle;
  double _currentVolume = 0.5;
  double _currentFrequency = 440;
  bool _disposed = false;
  int _operationId = 0;

  bool get isPlaying => _handle != null;

  Future<void> _ensureInitialized() => SoLoudHost.ensureInit();

  Future<AudioSource>? _loading;

  Future<AudioSource> _ensureSource() async {
    await _ensureInitialized();
    // Callers that arrive during a load share that one load.
    return _source ??
        await (_loading ??= _loadSource().whenComplete(() => _loading = null));
  }

  Future<AudioSource> _loadSource() async {
    final source = await _soloud.loadWaveform(WaveForm.sin, false, 1, 0);
    if (_disposed) {
      await _soloud.disposeSource(source);
    } else {
      _source = source;
    }
    return source;
  }

  Future<void> startTone(double frequency, double volume) async {
    if (_disposed) throw StateError('ToneGenerator has been disposed');
    final operationId = ++_operationId;
    _currentFrequency = frequency.clamp(20.0, 20000.0);
    _currentVolume = volume.clamp(0.0, 1.0);

    final source = await _ensureSource();
    if (operationId != _operationId) return;
    _soloud.setWaveformFreq(source, _currentFrequency);

    final existing = _handle;
    if (existing != null) {
      _soloud.fadeVolume(
        existing,
        _currentVolume,
        const Duration(milliseconds: 20),
      );
      return;
    }

    final handle = _soloud.play(source, volume: 0, looping: true);
    if (operationId != _operationId) {
      await _soloud.stop(handle);
      return;
    }
    _handle = handle;
    _soloud.fadeVolume(
      handle,
      _currentVolume,
      const Duration(milliseconds: 20),
    );
  }

  Future<void> stopTone() async {
    ++_operationId;
    final handle = _handle;
    _handle = null;
    if (handle == null || !_soloud.isInitialized) return;

    try {
      _soloud.fadeVolume(handle, 0, const Duration(milliseconds: 25));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (_soloud.isInitialized) {
        await _soloud.stop(handle);
      }
    } catch (error) {
      debugPrint('Error stopping tuner tone: $error');
    }
  }

  void setVolume(double volume) {
    _currentVolume = volume.clamp(0.0, 1.0);
    final handle = _handle;
    if (handle != null && _soloud.isInitialized) {
      _soloud.fadeVolume(
        handle,
        _currentVolume,
        const Duration(milliseconds: 20),
      );
    }
  }

  void setFrequency(double frequency) {
    _currentFrequency = frequency.clamp(20.0, 20000.0);
    final source = _source;
    if (source != null && _soloud.isInitialized) {
      _soloud.setWaveformFreq(source, _currentFrequency);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopTone();
    final source = _source;
    _source = null;
    if (source != null && _soloud.isInitialized) {
      try {
        await _soloud.disposeSource(source);
      } catch (error) {
        debugPrint('Error disposing tuner oscillator: $error');
      }
    }
  }
}
