import 'dart:async';
import 'dart:isolate';

import 'pitch_analysis.dart';

/// Analyses frames, one at a time, on one isolate that lives until [close].
/// The web build uses `pitch_worker_web.dart` instead.
class PitchWorker {
  PitchWorker() {
    _inbox.listen((message) {
      if (message is SendPort) {
        _port.complete(message);
      } else if (message == null) {
        close(); // The isolate ended by itself.
      } else {
        _answer(message as Map<String, Object?>);
      }
    });
    Isolate.spawn(_serve, _inbox.sendPort, onExit: _inbox.sendPort).then(
      (isolate) => _closed ? isolate.kill() : _isolate = isolate,
      onError: (Object _) => close(),
    );
  }

  final ReceivePort _inbox = ReceivePort();
  final Completer<SendPort> _port = Completer();
  Completer<Map<String, Object?>?>? _waiting;
  Isolate? _isolate;
  bool _closed = false;

  /// Null when the worker is closed or has failed: start a new one.
  Future<Map<String, Object?>?> analyse(Map<String, Object?> request) {
    if (_closed) return Future.value();
    final waiting = _waiting = Completer();
    _port.future.then((port) => port.send(request));
    return waiting.future;
  }

  void _answer(Map<String, Object?>? result) {
    _waiting?.complete(result);
    _waiting = null;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _isolate?.kill();
    _inbox.close();
    _answer(null);
  }

  static void _serve(SendPort replies) {
    final requests = ReceivePort();
    replies.send(requests.sendPort);
    requests.listen(
      (request) =>
          replies.send(analysePitchFrame(request as Map<String, Object?>)),
    );
  }
}
