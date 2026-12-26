import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../../../utils/snackbar.dart';
import '../backing_engine.dart';
import 'contract.dart';
import 'fallback_client.dart';

class PlatformMetronomePlaybackClient implements MetronomePlaybackClient {
  PlatformMetronomePlaybackClient({
    required this._fallback,
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('com.flowgroove/metronome') {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  final FlutterMetronomePlaybackClient _fallback;

  MetronomePlaybackConfig? _config;
  MetronomePlaybackTickCallback? _onTick;
  ClickStoppedCallback? _onStopped;
  bool _usingFallback = false;
  bool _isRunning = false;
  int _lastTickIndex = -1;

  // Bumped by start and stop: an answer that comes after one of them is old.
  int _session = 0;

  bool get _canUseNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    ClickStoppedCallback? onStopped,
    int initialTick = -1,
  }) async {
    final session = ++_session;
    _config = config;
    _onTick = onTick;
    _onStopped = onStopped;
    _lastTickIndex = initialTick;
    _isRunning = true;

    if (!_canUseNative) {
      _usingFallback = true;
      await _startFallback(initialTick);
      return;
    }

    // Every start tries the phone's own engine again.
    if (_usingFallback) {
      _usingFallback = false;
      unawaited(_fallback.stop());
    }
    try {
      final protected = await _channel.invokeMethod<bool>(
        'start',
        config.toPlatformMap(initialTick: initialTick),
      );
      if (protected == false && session == _session && _isRunning) {
        showGlobalSnackBar('The click may stop when the screen is off.');
      }
    } catch (error) {
      debugPrint('[MetronomePlayback] Native start failed: $error');
      await _fallBack(session, initialTick);
    }
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) async {
    _config = config;
    if (!_isRunning) return;
    if (_usingFallback) return _fallback.update(config);

    final session = _session;
    try {
      await _channel.invokeMethod<void>(
        'update',
        config.toPlatformMap(initialTick: _lastTickIndex),
      );
    } catch (error) {
      debugPrint('[MetronomePlayback] Native update failed: $error');
      await _fallBack(session, _lastTickIndex);
    }
  }

  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async {
    _config = config;
    _lastTickIndex = -1;
    if (!_isRunning) return;
    if (_usingFallback) return _fallback.resetPhase(config);

    final session = _session;
    try {
      await _channel.invokeMethod<void>(
        'update',
        // Without the flag the engine keeps the bar phase, as on a tempo change.
        {...config.toPlatformMap(initialTick: -1), 'resetPhase': true},
      );
    } catch (error) {
      debugPrint('[MetronomePlayback] Native phase reset failed: $error');
      // After the last tick of a bar: a new one, without counting in again.
      await _fallBack(session, config.totalTicks - 1);
    }
  }

  @override
  Future<void> stop() async {
    _session++;
    final wasRunning = _isRunning;
    _isRunning = false;
    _onTick = null;
    _onStopped = null;
    await _fallback.stop();
    if (_canUseNative && wasRunning) await _stopNative();
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    unawaited(stop());
    _fallback.dispose();
  }

  Future<void> _stopNative() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (error) {
      debugPrint('[MetronomePlayback] Native stop failed: $error');
    }
  }

  /// The phone's engine did not answer: ends it, or two clicks could run, and
  /// goes on with the click timed in Dart, until the next start.
  Future<void> _fallBack(int session, int initialTick) async {
    if (session != _session || !_isRunning || _usingFallback) return;
    _usingFallback = true;
    await _stopNative();
    if (session != _session) return;
    await _startFallback(initialTick);
    if (session == _session && _isRunning) {
      showGlobalSnackBar(
        'The click runs in a simpler mode. Keep the screen on.',
      );
    }
  }

  Future<void> _startFallback(int initialTick) => _fallback.start(
    _config!,
    onTick: _onTick!,
    onStopped: _stopped,
    initialTick: initialTick,
  );

  void _stopped([ClickStopReason? reason]) {
    if (!_isRunning) return;
    _isRunning = false;
    _onStopped?.call(reason);
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    final arguments = call.arguments;
    switch (call.method) {
      case 'tick':
        if (arguments is Map) {
          final index = (arguments['index'] as num?)?.toInt();
          final config = _config;
          final onTick = _onTick;
          if (index != null && config != null && onTick != null) {
            _lastTickIndex = index;
            onTick(config.tickForIndex(index));
          }
        }
        return null;
      case 'stopped':
        if (!_usingFallback) {
          _stopped(
            ClickStopReason.values.asNameMap()[arguments is Map
                ? arguments['reason']
                : null],
          );
        }
        return null;
      case 'backingState':
      case 'bar':
        await backingNativeSink?.call(call);
        return null;
    }
    return null;
  }
}
