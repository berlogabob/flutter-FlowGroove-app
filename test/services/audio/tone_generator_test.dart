import 'dart:async';

import 'package:flowgroove/services/audio/soloud_host.dart';
import 'package:flowgroove/services/audio/tone_generator_soloud.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSoLoud implements SoLoud {
  final loads = Completer<void>();
  int loaded = 0;
  int disposed = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #isInitialized:
        return true;
      case #loadWaveform:
        // ignore: invalid_use_of_internal_member
        final hash = SoundHash(++loaded);
        // ignore: invalid_use_of_internal_member
        return loads.future.then((_) => AudioSource(hash));
      case #play:
        return const SoundHandle(1);
      case #disposeSource:
        disposed++;
        return Future<void>.value();
      case #stop:
        return Future<void>.value();
    }
    return null;
  }
}

void main() {
  final realReady = SoLoudHost.isReady;
  setUp(() => SoLoudHost.isReady = () => true);
  tearDown(() => SoLoudHost.isReady = realReady);

  test('two quick starts load one waveform', () async {
    final soloud = _FakeSoLoud();
    final tone = ToneGenerator(soloud: soloud);
    final first = tone.startTone(440, 0.5);
    final second = tone.startTone(330, 0.5);
    soloud.loads.complete();
    await Future.wait([first, second]);

    expect(soloud.loaded, 1);
    await tone.dispose();
    expect(soloud.disposed, 1);
  });

  test('a waveform that arrives after dispose is freed', () async {
    final soloud = _FakeSoLoud();
    final tone = ToneGenerator(soloud: soloud);
    final start = tone.startTone(440, 0.5);
    await pumpEventQueue();
    await tone.dispose();
    soloud.loads.complete();
    await start;

    expect(soloud.disposed, soloud.loaded);
    expect(tone.isPlaying, isFalse);
  });
}
