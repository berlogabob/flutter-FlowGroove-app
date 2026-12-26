import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flowgroove/screens/practice_regions/recording_audio.dart';
import 'package:flowgroove/services/audio/audio_file_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late String? url;
  late Future<Uint8List> Function(String) fetch;
  late Int16List? decoded;
  late int fetches;
  late int arrived;
  late RecordingAudio audio;

  setUp(() {
    final previous = audioFileCache;
    audioFileCache = (_, _) async => null;
    addTearDown(() => audioFileCache = previous);
    url = 'a.wav';
    fetches = arrived = 0;
    decoded = Int16List(4);
    fetch = (_) async => Uint8List(2);
    audio = RecordingAudio(
      url: () => url,
      fetcher: () => (url) {
        fetches++;
        return fetch(url);
      },
      durationMs: () => 1000,
      decode: (bytes, {required sampleRate, required durationMs}) async =>
          decoded,
      onSamples: () => arrived++,
    );
  });

  test('downloads and decodes once', () async {
    final both = await Future.wait([
      audio.ensureSamples(),
      audio.ensureSamples(),
    ]);
    expect(both, everyElement(same(decoded)));
    expect(await audio.ensureSamples(), same(decoded));
    await audio.readBytes();
    expect((fetches, arrived), (1, 1));
  });

  test('tries again after a failed download', () async {
    fetch = (_) async => throw const SocketException('offline');
    audio.zoomAsked = true;
    await expectLater(audio.readBytes(), throwsA(isA<SocketException>()));
    expect(await audio.ensureSamples(), isNull);
    audio.retryZoom();
    expect(audio.zoomAsked, isFalse);
    fetch = (_) async => Uint8List(2);
    expect(await audio.ensureSamples(), same(decoded));
  });

  test('a file that cannot be decoded is not asked for by the zoom', () async {
    decoded = null;
    audio.zoomAsked = true;
    expect(await audio.ensureSamples(), isNull);
    audio.retryZoom();
    expect(audio.zoomAsked, isTrue);
  });

  test('drops the samples of a file that was replaced meanwhile', () async {
    final gate = Completer<Uint8List>();
    fetch = (_) => gate.future;
    final old = audio.ensureSamples();
    await pumpEventQueue();
    url = 'b.wav';
    audio.reset();
    gate.complete(Uint8List(2));
    expect(await old, isNull);
    expect((audio.samples, arrived), (null, 0));
  });
}
