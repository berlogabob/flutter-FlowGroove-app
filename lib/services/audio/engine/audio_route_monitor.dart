import 'package:flutter/services.dart';

import 'latency_calibration.dart';

abstract final class AudioRouteMonitor {
  static const _channel = EventChannel('com.flowgroove/audio_route');

  static AudioRoute parse(Object? raw) =>
      AudioRoute.values.asNameMap()[raw] ?? AudioRoute.speaker;

  static AudioOutput parseOutput(Object? raw) => raw is Map
      ? (route: parse(raw['route']), name: raw['name'] as String? ?? '')
      : (route: parse(raw), name: '');

  /// The output that plays now and each one after it, on Android
  /// (MainActivity.kt), iOS and macOS (AudioRoute.swift). One listener only: a
  /// second one takes the channel from the first.
  static Stream<AudioOutput> outputs() =>
      _channel.receiveBroadcastStream().map(parseOutput);
}
