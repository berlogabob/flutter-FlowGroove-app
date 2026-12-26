import 'dart:io';

import 'package:flowgroove/services/audio/song_peaks_native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // On a Mac the system's decoder is asked too, so its channel can stand in
  // for Android's here. Elsewhere there is no decoder to ask.
  test(
    'samples the decoder wrote to a file are the song, and the files go',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const audio = MethodChannel('com.flowgroove/audio');
      final temp = Directory.systemTemp.createTempSync('song_decode_');
      addTearDown(() => temp.deleteSync(recursive: true));
      messenger
        ..setMockMethodCallHandler(paths, (_) async => temp.path)
        ..setMockMethodCallHandler(audio, (call) async {
          final out = (call.arguments as Map)['out'] as String;
          File(out).writeAsBytesSync([1, 0, 255, 255]);
          return null;
        });
      addTearDown(() {
        messenger
          ..setMockMethodCallHandler(paths, null)
          ..setMockMethodCallHandler(audio, null);
      });
      final adts = Uint8List.fromList([0xFF, 0xF1, 0, 0]);
      expect(await decodeSongPcm(adts, sampleRate: 8000, durationMs: 1), [
        1,
        -1,
      ]);
      expect(temp.listSync(), isEmpty);
    },
    skip: Platform.isMacOS ? false : 'needs a Mac',
  );
}
