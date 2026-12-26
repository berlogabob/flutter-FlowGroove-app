import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/audio/engine/audio_route_monitor.dart';
import '../services/audio/engine/latency_calibration.dart';

/// The output that plays, and how late it sounds.
typedef OutputDelay = ({AudioOutput output, int delayMs});

/// The sound delay of the current output. Android says which output that is,
/// in a browser the person picks it. The iPad and Mac engine knows one offset
/// for all, and takes a new one with the next Play.
class OutputDelayNotifier extends Notifier<OutputDelay> {
  OutputDelayNotifier({this.isWeb = kIsWeb});

  final bool isWeb;
  LatencyCalibration? _loaded;
  StreamSubscription<AudioOutput>? _outputs;

  /// Whether a delay belongs to one output, and can be tested by tapping.
  bool get perOutput =>
      isWeb || defaultTargetPlatform == TargetPlatform.android;

  @override
  OutputDelay build() {
    ref.onDispose(() => unawaited(_outputs?.cancel()));
    return (output: phoneSpeaker, delayMs: 0);
  }

  Future<LatencyCalibration> _store() async => _loaded ??= LatencyCalibration(
    prefs: await SharedPreferences.getInstance(),
  );

  /// Loads the delay and follows the output. Once, when the app starts.
  Future<void> start() async {
    try {
      final store = await _store();
      if (!ref.mounted) return;
      if (!perOutput) {
        state = (output: state.output, delayMs: store.userOffsetMs);
        return;
      }
      // It never did anything here, and does not say which output it is for.
      await store.dropUserOffset();
      if (!ref.mounted) return;
      if (isWeb) return _use(store, (route: store.pickedRoute, name: ''));
      _use(store, state.output);
      _outputs ??= AudioRouteMonitor.outputs().listen(
        (output) => _use(store, output),
        onError: (Object error) =>
            debugPrint('[OutputDelay] output unknown: $error'),
      );
    } catch (error) {
      debugPrint('[OutputDelay] not loaded: $error');
    }
  }

  void _use(LatencyCalibration store, AudioOutput output) =>
      state = (output: output, delayMs: store.delayMs(output));

  /// Sets the delay of the current output.
  Future<void> set(int ms) async {
    final output = state.output;
    final delayMs = ms.clamp(
      perOutput ? 0 : -200,
      LatencyCalibration.maxDelayMs,
    );
    state = (output: output, delayMs: delayMs);
    final store = await _store();
    if (perOutput) {
      await store.setDelayMs(output, delayMs);
    } else {
      store.setUserOffsetMs(delayMs);
    }
  }

  /// In a browser: what the sound goes to now.
  Future<void> pick(AudioRoute route) async {
    final store = await _store();
    if (!ref.mounted) return;
    _use(store, (route: route, name: ''));
    await store.pickRoute(route);
  }
}

final outputDelayProvider = NotifierProvider<OutputDelayNotifier, OutputDelay>(
  OutputDelayNotifier.new,
);
