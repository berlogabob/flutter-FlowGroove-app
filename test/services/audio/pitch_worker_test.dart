import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/services/audio/pitch_analysis.dart';
import 'package:flowgroove/services/audio/pitch_detector.dart';
import 'package:flowgroove/services/audio/pitch_worker.dart';
import 'package:flowgroove/services/audio/pitch_worker_web.dart' as web;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('100 frames start one worker, and stopping ends it', () async {
    final input = _Microphone();
    final workers = <_Worker>[];
    final detector = PitchDetector(
      audioInput: input,
      startWorker: () {
        final worker = _Worker();
        workers.add(worker);
        return worker;
      },
    );
    await detector.startListening();

    // The first chunk fills one frame, each further hop makes the next one.
    input.stream.add(Uint8List(PitchDetector.bufferSize * 2));
    await pumpEventQueue();
    for (var i = 1; i < 100; i++) {
      input.stream.add(Uint8List(PitchDetector.hopSize * 2));
      await pumpEventQueue();
    }

    expect(workers, hasLength(1));
    expect(workers.single.frames, 100);
    await detector.stopListening();
    expect(workers.single.closed, isTrue);
    await detector.dispose();
  });

  for (final (name, start) in <(String, dynamic Function())>[
    ('isolate', PitchWorker.new),
    ('web', web.PitchWorker.new),
  ]) {
    test('the $name worker answers frame after frame', () async {
      final dynamic worker = start();
      for (var i = 0; i < 3; i++) {
        final map =
            await worker.analyse(_request(440)) as Map<String, Object?>?;
        expect(
          PitchAnalysisResult.fromMap(map!).frequencyHz,
          closeTo(440, 0.3),
        );
      }
      worker.close();
      expect(await worker.analyse(_request(440)), isNull);
    });

    test('closing the $name worker answers the waiting frame', () async {
      final dynamic worker = start();
      final waiting = worker.analyse(_request(440));
      worker.close();
      expect(await waiting, isNull);
    });
  }
}

Map<String, Object?> _request(double frequency) {
  final bytes = Uint8List(PitchDetector.bufferSize * 2);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < PitchDetector.bufferSize; i++) {
    final value = math.sin(2 * math.pi * frequency * i / 44100);
    data.setInt16(i * 2, (value * 28000).round(), Endian.little);
  }
  return <String, Object?>{
    'bytes': bytes,
    'sampleRate': 44100.0,
    'noiseFloorDb': -70.0,
    'minFrequency': 35.0,
    'maxFrequency': 2100.0,
  };
}

class _Worker implements PitchWorker {
  int frames = 0;
  bool closed = false;

  @override
  Future<Map<String, Object?>?> analyse(Map<String, Object?> request) async {
    frames++;
    return const PitchAnalysisResult(
      frequencyHz: null,
      confidence: 0,
      rmsDb: -120,
    ).toMap();
  }

  @override
  void close() => closed = true;
}

class _Microphone implements AudioInput {
  final StreamController<Uint8List> stream = StreamController();

  @override
  bool isRecording = false;
  @override
  int get sampleRate => 44100;
  @override
  Future<TunerPermissionState> permissionStatus() async =>
      TunerPermissionState.granted;
  @override
  Future<TunerPermissionState> requestPermission() async =>
      TunerPermissionState.granted;
  @override
  Future<Stream<Uint8List>> start() async {
    isRecording = true;
    return stream.stream;
  }

  @override
  Future<void> stop() async => isRecording = false;
  @override
  Future<void> dispose() => stop();
}
