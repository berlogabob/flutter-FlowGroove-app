import 'package:flutter/services.dart';

import 'latency_calibration.dart';

class AudioRouteMonitor {
  AudioRouteMonitor({EventChannel? channel}) : _channel = channel ?? _native;

  static const _native = EventChannel('com.flowgroove/audio_route');

  final EventChannel _channel;
  AudioRoute _current = AudioRoute.speaker;

  AudioRoute get current => _current;

  static AudioRoute parse(Object? raw) =>
      AudioRoute.values.asNameMap()[raw] ?? AudioRoute.speaker;

  static AudioOutput parseOutput(Object? raw) => raw is Map
      ? (route: parse(raw['route']), name: raw['name'] as String? ?? '')
      : (route: parse(raw), name: '');

  /// The output that plays now and each one after it. Android only: no other
  /// platform has the channel yet.
  static Stream<AudioOutput> outputs([EventChannel channel = _native]) =>
      channel.receiveBroadcastStream().map(parseOutput);

  Stream<AudioRoute> get routeChanges =>
      outputs(_channel).map((output) => _current = output.route);
}
