import 'package:cloud_functions/cloud_functions.dart';

import '../utils/clock_offset.dart';

class ServerClock {
  ServerClock({Future<int> Function()? fetchServerMs, int Function()? now})
    : _fetchServerMs = fetchServerMs ?? _defaultFetchServerMs,
      _now = now ?? _defaultNow;

  final Future<int> Function() _fetchServerMs;
  final int Function() _now;
  Future<int>? _offset;

  static Future<int> _defaultFetchServerMs() async {
    final result = await FirebaseFunctions.instance
        .httpsCallable('serverTime')
        .call();
    return result.data['ms'] as int;
  }

  static int _defaultNow() => DateTime.now().millisecondsSinceEpoch;

  /// The server clock offset, sampled once and kept. A failed sample is not
  /// kept: the next call tries again instead of failing for the whole run.
  Future<int> offsetMs() => _offset ??= _sampleOffset().then(
    (offset) => offset,
    onError: (Object error, StackTrace stack) {
      _offset = null;
      Error.throwWithStackTrace(error, stack);
    },
  );

  Future<int> _sampleOffset() async {
    final samples = <ClockSample>[];
    for (var i = 0; i < 3; i++) {
      final sentMs = _now();
      final serverMs = await _fetchServerMs();
      final receivedMs = _now();
      samples.add(
        ClockSample(sentMs: sentMs, serverMs: serverMs, receivedMs: receivedMs),
      );
    }
    return pickOffset(samples);
  }

  int serverNow(int offset) => _now() + offset;
}
