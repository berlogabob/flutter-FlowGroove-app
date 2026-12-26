// Runs in a browser only:
//   flutter test --platform chrome test/services/audio/audio_engine_web_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flowgroove/services/audio/audio_engine_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
  // Chrome has no navigator.audioSession, so a plain object stands in, and
  // the microphone is a stream that a page can make by itself.
  test(
    'the click plays media, but never while the microphone is open',
    () async {
      final navigator = web.window.navigator as JSObject;
      final session = JSObject()..['type'] = 'auto'.toJS;
      navigator['audioSession'] = session;
      String type() => (session['type']! as JSString).toDart;

      final microphone = web.AudioContext()
          .createMediaStreamDestination()
          .stream;
      String? typeWhenOpened;
      final devices = web.window.navigator.mediaDevices;
      (devices as JSObject)['getUserMedia'] = ((JSAny? _) {
        typeWhenOpened = type();
        return Future.value(microphone).toJS;
      }).toJS;

      final engine = AudioEngine()..playOverSilentSwitch(on: true);
      expect(type(), 'playback');
      engine.playOverSilentSwitch(on: false);
      expect(type(), 'auto');

      engine.playOverSilentSwitch(on: true);
      await devices
          .getUserMedia(web.MediaStreamConstraints(audio: true.toJS))
          .toDart;
      expect(typeWhenOpened, 'auto');

      // A click that starts during a recording leaves the recording alone.
      engine.playOverSilentSwitch(on: true);
      expect(type(), 'auto');
      for (final track in microphone.getTracks().toDart) {
        track.stop();
      }
      engine.playOverSilentSwitch(on: true);
      expect(type(), 'playback');
    },
  );

  test('scheduled clicks can be taken back without an error', () async {
    final engine = AudioEngine();
    await engine.initialize();
    expect(engine.currentContextTime, isNotNull);
    expect(engine.outputLatency, greaterThanOrEqualTo(0));
    engine
      ..scheduleClick(atTime: 5, waveType: 'sine', volume: 0.5, frequency: 800)
      ..cancelScheduled()
      ..dispose();
  });
}
