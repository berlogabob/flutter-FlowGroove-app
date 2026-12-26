// Web-only audio engine using Web Audio API
// ignore_for_file: web_unsafe_total

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

/// Audio engine for metronome sound synthesis
/// Uses Web Audio API for Flutter Web
/// For mobile, this class is not used (audioplayers would be needed)
class AudioEngine {
  web.AudioContext? _audioContext;
  bool _initialized = false;
  // With the time each one begins.
  final List<(web.OscillatorNode, double)> _scheduled = [];

  /// Initialize audio context (must be called after user interaction)
  Future<void> initialize() async {
    if (!_initialized) {
      try {
        _audioContext = web.AudioContext();
        _initialized = true;
        debugPrint('AudioContext initialized');
      } catch (e) {
        debugPrint('Failed to initialize AudioContext: $e');
      }
    }
    _resume();
  }

  /// Every start is a user gesture, the only moment a browser lets a
  /// suspended context run: one created before any tap, or one iOS Safari
  /// suspended on lock (it says "interrupted" then). Not awaited: outside a
  /// gesture it may never complete.
  void _resume() {
    final context = _audioContext;
    if (context == null ||
        const {'running', 'closed'}.contains(context.state)) {
      return;
    }
    unawaited(context.resume().toDart.then((_) {}, onError: (_) {}));
  }

  /// The shared AudioContext (null before [initialize]); the backing engine
  /// schedules stems on this same clock as the click.
  Object? get audioContext => _audioContext;

  /// Web uses lazy AudioContext initialization, so pre-warm is a no-op.
  Future<void> preWarmPlayers() async {}

  /// Current AudioContext time in seconds, or null before initialization.
  /// This is the audio hardware clock — the reference for [scheduleClick].
  double? get currentContextTime => _audioContext?.currentTime;

  /// Seconds between a click's time and the moment it is heard, as far as the
  /// browser knows.
  double get outputLatency {
    final context = _audioContext;
    if (context == null) return 0;
    // Read by name: older Safari has no outputLatency.
    double read(String name) {
      final value = (context as JSObject).getProperty<JSAny?>(name.toJS);
      if (!value.isA<JSNumber>()) return 0;
      final seconds = (value! as JSNumber).toDartDouble;
      return seconds.isFinite && seconds > 0 ? seconds : 0;
    }

    return read('baseLatency') + read('outputLatency');
  }

  static bool _watchesMicrophone = false;
  static final List<web.MediaStream> _microphones = [];

  /// Web Audio follows the iPhone's silent switch unless the page says it
  /// plays media. Only Safari has the setting. A page that plays media gets
  /// no microphone there, so the setting gives way to one.
  void playOverSilentSwitch({required bool on}) {
    try {
      final session = (web.window.navigator as JSObject).getProperty<JSObject?>(
        'audioSession'.toJS,
      );
      if (session == null) return;
      _watchMicrophone(session);
      final recording = _microphones.any((stream) => stream.active);
      session['type'] = (on && !recording ? 'playback' : 'auto').toJS;
    } catch (e) {
      debugPrint('Failed to set the audio session: $e');
    }
  }

  // The recorder, the tuner and the permission question all ask for the
  // microphone with getUserMedia, from packages, so it is caught there.
  static void _watchMicrophone(JSObject session) {
    if (_watchesMicrophone) return;
    final devices = (web.window.navigator as JSObject).getProperty<JSObject?>(
      'mediaDevices'.toJS,
    );
    final open = devices?.getProperty<JSFunction?>('getUserMedia'.toJS);
    if (devices == null || open == null) return;
    _watchesMicrophone = true;
    devices['getUserMedia'] = ((JSAny? constraints) {
      session['type'] = 'auto'.toJS;
      final opening =
          open.callAsFunction(devices, constraints)!
              as JSPromise<web.MediaStream>;
      unawaited(
        opening.toDart.then((stream) {
          _microphones
            ..removeWhere((stream) => !stream.active)
            ..add(stream);
        }, onError: (_) {}),
      );
      return opening;
    }).toJS;
  }

  /// Schedule a click at an exact AudioContext time (lookahead scheduling).
  /// Unlike [playClick], the oscillator starts on the audio clock, so timing
  /// is immune to Dart timer jitter and tab throttling.
  void scheduleClick({
    required double atTime,
    required String waveType,
    required double volume,
    required double frequency,
  }) {
    final context = _audioContext;
    if (!_initialized || context == null) return;

    try {
      final oscillator = context.createOscillator();
      final gainNode = context.createGain();
      oscillator.type = waveType;
      oscillator.frequency.value = frequency;

      gainNode.gain.setValueAtTime(0, atTime);
      gainNode.gain.linearRampToValueAtTime(volume, atTime + 0.001);
      gainNode.gain.exponentialRampToValueAtTime(0.001, atTime + 0.04);

      oscillator.connect(gainNode);
      gainNode.connect(context.destination);
      oscillator
        ..start(atTime)
        ..stop(atTime + 0.04);

      // Prune started nodes by time — cheaper than onended JS callbacks.
      final now = context.currentTime;
      _scheduled
        ..removeWhere((entry) => entry.$2 <= now)
        ..add((oscillator, atTime));
    } catch (e) {
      debugPrint('Error scheduling click: $e');
    }
  }

  /// Cancel clicks scheduled via [scheduleClick] that have not begun yet.
  void cancelScheduled() {
    final now = _audioContext?.currentTime ?? 0;
    for (final (oscillator, atTime) in _scheduled) {
      // One that is sounding would end with a crack.
      if (atTime <= now) continue;
      try {
        oscillator.stop(0);
      } catch (_) {
        // Already stopped/ended.
      }
    }
    _scheduled.clear();
  }

  /// Play a click sound
  /// [isAccent] - true for accented beat (higher pitch)
  /// [waveType] - 'sine', 'square', 'triangle', or 'sawtooth'
  /// [volume] - 0.0 to 1.0
  /// [accentFrequency] - frequency for accented beat in Hz (default: 1600)
  /// [beatFrequency] - frequency for regular beat in Hz (default: 800)
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) async {
    if (!_initialized || _audioContext == null) {
      await initialize();
      if (!_initialized) return;
    }

    try {
      final oscillator = _audioContext!.createOscillator();
      final gainNode = _audioContext!.createGain();

      // Set wave type (use Dart String directly, not .toJS)
      oscillator.type = waveType;

      // Frequency: accented beat = higher pitch (Reaper style)
      // Default values if not provided
      final frequency = isAccent
          ? (accentFrequency ?? 1600)
          : (beatFrequency ?? 800);
      oscillator.frequency.value = frequency;

      // Volume envelope to avoid clicking
      final now = _audioContext!.currentTime;
      gainNode.gain.setValueAtTime(0, now);
      gainNode.gain.linearRampToValueAtTime(volume, now + 0.001);
      gainNode.gain.exponentialRampToValueAtTime(0.001, now + 0.04);

      // Connect nodes
      oscillator.connect(gainNode);
      gainNode.connect(_audioContext!.destination);

      // Play short click (40ms like Reaper)
      oscillator
        ..start(now)
        ..stop(now + 0.04);
    } catch (e) {
      debugPrint('Error playing click: $e');
    }
  }

  /// Play test sound to verify audio works
  Future<void> playTest() async {
    await playClick(
      isAccent: true,
      waveType: 'sine',
      volume: 0.5,
      accentFrequency: 1600,
      beatFrequency: 800,
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await playClick(
      isAccent: false,
      waveType: 'sine',
      volume: 0.5,
      accentFrequency: 1600,
      beatFrequency: 800,
    );
  }

  /// Dispose audio resources
  void dispose() {
    cancelScheduled();
    _audioContext?.close();
    _initialized = false;
  }
}
