import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/widgets.dart';

import '../utils/clock_offset.dart';

/// The server's time, shared by everyone in a live session.
///
/// While it has listeners it measures again every [resyncEvery] and when the
/// app comes back (a sleeping phone may stop its clock), and tells them after
/// every measurement, failed ones too.
class ServerClock with ChangeNotifier {
  ServerClock({Future<int> Function()? fetchServerMs, int Function()? now})
    : _fetchServerMs = fetchServerMs ?? _defaultFetchServerMs,
      _now = now ?? _steadyNow;

  static const resyncEvery = Duration(seconds: 60);

  /// After a failure, so that a short gap in the network is soon over.
  static const retryAfter = Duration(seconds: 5);

  static const _samples = 8;

  final Future<int> Function() _fetchServerMs;
  final int Function() _now;
  Future<int>? _syncing;
  Timer? _timer;
  AppLifecycleListener? _lifecycle;
  ClockSample? _best;
  bool _failed = false;

  static final _steadyNow = steadyClock();

  static Future<int> _defaultFetchServerMs() async {
    final result = await FirebaseFunctions.instance
        .httpsCallable(
          'serverTime',
          options: HttpsCallableOptions(timeout: const Duration(seconds: 10)),
        )
        .call<Map<String, dynamic>>();
    return result.data['ms'] as int;
  }

  /// What to add to this device's clock to get the server's; null as long as
  /// no measurement succeeded.
  int? get offset => _best?.offsetMs;

  /// How far [offset] can be off: half the round trip it was measured with.
  int? get errorMs => _best == null ? null : (_best!.rttMs / 2).ceil();

  /// Whether the last measurement failed. [offset] is then the one before.
  bool get failed => _failed;

  /// [offset], measured first when there is none. Throws when that fails.
  Future<int> offsetMs() async => offset ?? await _sync();

  int serverNow(int offset) => _now() + offset;

  @override
  void addListener(VoidCallback listener) {
    final first = !hasListeners;
    super.addListener(listener);
    if (!first) return;
    // Without listeners nobody kept it right.
    _best = null;
    _failed = false;
    _lifecycle = AppLifecycleListener(onResume: _resync);
    _resync();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  void _stop() {
    _timer?.cancel();
    _lifecycle?.dispose();
    _lifecycle = null;
  }

  void _resync() => _sync().ignore();

  Future<int> _sync() =>
      _syncing ??= _measure().whenComplete(() => _syncing = null);

  Future<int> _measure() async {
    try {
      final best = _best = pickSample(await _takeSamples());
      _failed = false;
      return best.offsetMs;
    } catch (e) {
      debugPrint('Could not read the server time: $e');
      _failed = true;
      rethrow;
    } finally {
      if (hasListeners) {
        _timer?.cancel();
        _timer = Timer(_failed ? retryAfter : resyncEvery, _resync);
        notifyListeners();
      }
    }
  }

  Future<List<ClockSample>> _takeSamples() async {
    final samples = <ClockSample>[];
    for (var i = 0; i < _samples; i++) {
      final sentMs = _now();
      try {
        final serverMs = await _fetchServerMs();
        // The first trip also opens the connection and wakes the server.
        if (i == 0) continue;
        samples.add(
          ClockSample(sentMs: sentMs, serverMs: serverMs, receivedMs: _now()),
        );
      } catch (_) {
        // No answer to the very first, or none so far: the network is gone.
        if (samples.isEmpty) rethrow;
        break;
      }
    }
    return samples;
  }
}
