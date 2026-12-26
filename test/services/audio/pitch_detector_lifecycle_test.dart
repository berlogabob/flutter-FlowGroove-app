import 'dart:async';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/pitch_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('denied permission prevents capture start', () async {
    final input = _FakeAudioInput(TunerPermissionState.denied);
    final detector = PitchDetector(audioInput: input);

    await expectLater(detector.startListening(), throwsStateError);
    expect(input.startCount, 0);
    await detector.dispose();
  });

  test('stop and dispose release microphone exactly once', () async {
    final input = _FakeAudioInput(TunerPermissionState.granted);
    final detector = PitchDetector(audioInput: input);

    await detector.startListening();
    expect(detector.isListening, isTrue);
    expect(input.startCount, 1);

    await detector.stopListening();
    await detector.stopListening();
    expect(input.stopCount, 1);
    expect(detector.isListening, isFalse);

    await detector.dispose();
    await detector.dispose();
    expect(input.disposeCount, 1);
  });

  test('a stop while the microphone opens releases it', () async {
    final input = _FakeAudioInput(TunerPermissionState.granted);
    final opening = input.opening = Completer<void>();
    final detector = PitchDetector(audioInput: input);

    final start = detector.startListening();
    await pumpEventQueue();
    expect(input.startCount, 1);
    await detector.stopListening();
    opening.complete();
    await start;

    expect(input.isRecording, isFalse);
    expect(detector.isListening, isFalse);
  });

  test('a stop during the permission check never opens it', () async {
    final input = _FakeAudioInput(TunerPermissionState.granted);
    final detector = PitchDetector(audioInput: input);

    final start = detector.startListening();
    await detector.stopListening();
    await start;

    expect(input.startCount, 0);
    expect(detector.isListening, isFalse);
  });

  test('a new start waits until the cancelled one is closed', () async {
    final input = _FakeAudioInput(TunerPermissionState.granted);
    final opening = input.opening = Completer<void>();
    final detector = PitchDetector(audioInput: input);

    final first = detector.startListening();
    await pumpEventQueue();
    await detector.stopListening();
    final second = detector.startListening();
    await pumpEventQueue();
    expect(input.startCount, 1);
    opening.complete();
    await Future.wait([first, second]);

    expect(input.startCount, 2);
    expect(input.stopCount, 1);
    expect(input.isRecording, isTrue);
    expect(detector.isListening, isTrue);
    await detector.stopListening();
    expect(input.isRecording, isFalse);
  });

  test('dispose while the microphone opens releases it', () async {
    final input = _FakeAudioInput(TunerPermissionState.granted);
    final opening = input.opening = Completer<void>();
    final detector = PitchDetector(audioInput: input);

    final start = detector.startListening();
    await pumpEventQueue();
    final dispose = detector.dispose();
    opening.complete();
    await Future.wait([start, dispose]);

    expect(input.isRecording, isFalse);
    expect(input.disposeCount, 1);
  });
}

class _FakeAudioInput implements AudioInput {
  _FakeAudioInput(this.permission);
  final TunerPermissionState permission;
  final StreamController<Uint8List> controller =
      StreamController<Uint8List>.broadcast();
  Completer<void>? opening;
  int startCount = 0;
  int stopCount = 0;
  int disposeCount = 0;

  @override
  bool isRecording = false;

  @override
  int get sampleRate => 44100;

  @override
  Future<TunerPermissionState> permissionStatus() async => permission;

  @override
  Future<TunerPermissionState> requestPermission() async => permission;

  @override
  Future<Stream<Uint8List>> start() async {
    startCount++;
    await opening?.future;
    isRecording = true;
    return controller.stream;
  }

  @override
  Future<void> stop() async {
    if (!isRecording) return;
    stopCount++;
    isRecording = false;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
    await stop();
    unawaited(controller.close());
  }
}
