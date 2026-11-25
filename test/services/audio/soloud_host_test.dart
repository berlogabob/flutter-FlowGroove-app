import 'dart:async';

import 'package:flowgroove/services/audio/soloud_host.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final realReady = SoLoudHost.isReady;
  final realStart = SoLoudHost.start;
  tearDown(() {
    SoLoudHost.isReady = realReady;
    SoLoudHost.start = realStart;
  });

  test('callers that arrive during a start share that one start', () async {
    var ready = false;
    var starts = 0;
    final gate = Completer<void>();
    SoLoudHost.isReady = () => ready;
    SoLoudHost.start = () async {
      starts++;
      await gate.future;
      ready = true;
    };

    final first = SoLoudHost.ensureInit();
    final second = SoLoudHost.ensureInit();
    gate.complete();
    await Future.wait([first, second]);

    expect(starts, 1);
    await SoLoudHost.ensureInit();
    expect(starts, 1, reason: 'a live engine is never started again');
  });

  test('a failed start can be retried', () async {
    var ready = false;
    var starts = 0;
    SoLoudHost.isReady = () => ready;
    SoLoudHost.start = () async {
      if (++starts == 1) throw StateError('no device');
      ready = true;
    };

    await expectLater(SoLoudHost.ensureInit(), throwsStateError);
    await SoLoudHost.ensureInit();
    expect(starts, 2);
  });
}
