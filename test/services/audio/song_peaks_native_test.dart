import 'dart:async';
import 'dart:io';

import 'package:flowgroove/services/audio/song_encoder_native.dart';
import 'package:flowgroove/services/audio/song_peaks_native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(List<Object> parts) => Uint8List.fromList([
  for (final part in parts)
    if (part is String) ...part.codeUnits else ...(part as List<int>),
]);

/// A mono 16-bit 1 kHz WAV of [ms] milliseconds, as the app's decoder writes it.
Uint8List _wavOf(int ms) {
  final data = ByteData(44 + ms * 2)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 1000, Endian.little)
    ..setUint32(40, ms * 2, Endian.little);
  return data.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const audio = MethodChannel('com.flowgroove/audio');
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('peaks_test');
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
  });
  tearDown(() {
    messenger
      ..setMockMethodCallHandler(paths, null)
      ..setMockMethodCallHandler(audio, null);
    dir.deleteSync(recursive: true);
  });

  test('a song decoded again after the cache dropped its WAV', () async {
    var decodes = 0;
    messenger.setMockMethodCallHandler(audio, (call) async {
      decodes++;
      File((call.arguments as Map)['out'] as String).writeAsBytesSync([1]);
      return null;
    });
    final path = '${dir.path}/song.mp3';

    final both = await Future.wait([songWav(path), songWav(path)]);
    expect(decodes, 1, reason: 'callers at the same time share one decode');
    await songWav(path);
    expect(decodes, 1, reason: 'a WAV that is there is reused');

    both.first.deleteSync();
    expect((await songWav(path)).existsSync(), isTrue);
    expect(decodes, 2);
  });

  test('a loop file cut short is written again', () async {
    final path = '${dir.path}/song.mp3';
    File('${dir.path}/song.full.wav').writeAsBytesSync(_wavOf(1000));
    final first = await loopWav(path, 100, 600, isAndroid: true);
    final whole = File(first!).lengthSync();
    expect(whole, 44 + 1000);

    File(first).writeAsBytesSync(Uint8List(100));
    final again = await loopWav(path, 100, 600, isAndroid: true);
    expect(File(again!).lengthSync(), whole);
  });

  test('a failed decode or copy is logged without a file path', () async {
    const secret = 'My Own Song';
    messenger.setMockMethodCallHandler(audio, (call) async {
      throw PlatformException(code: 'io', message: '/music/$secret.mp3');
    });
    final lines = <String>[];
    final original = debugPrint;
    debugPrint = (message, {wrapWidth}) => lines.add('$message');
    addTearDown(() => debugPrint = original);
    final adts = Uint8List.fromList([0xFF, 0xF1, 0x50, 0x80, 0, 0, 0, 0]);

    await runZoned(
      () async {
        await decodeSongPeaks(adts);
        await const PlatformSongEncoder().encode(adts, padFrames: 0);
        await loopWav('/music/$secret.mp3', 0, 10, isAndroid: true);
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => lines.add(line),
      ),
    );

    expect(lines.where((l) => l.contains('failed')), hasLength(3));
    expect(lines.join(), isNot(contains(secret)));
  });

  test('a song file is told by its first bytes, whatever its name', () {
    // The system's decoder goes by the extension it is given, and refuses a
    // WAV handed to it as `.aac`: a 48 kHz WAV then went through a reader
    // that does not resample, and played 8% slow.
    expect(
      audioTypeOf(
        _bytes([
          'RIFF',
          [0, 0, 0, 0],
          'WAVEfmt ',
        ]),
      ),
      'wav',
    );
    expect(
      audioTypeOf(
        _bytes([
          [0xFF, 0xF1, 0x50, 0x80],
        ]),
      ),
      'aac',
    );
    expect(
      audioTypeOf(
        _bytes([
          [0xFF, 0xFB, 0x90, 0x64],
        ]),
      ),
      'mp3',
    );
    expect(
      audioTypeOf(
        _bytes([
          'ID3',
          [4, 0, 0, 0],
        ]),
      ),
      'mp3',
    );
    expect(
      audioTypeOf(
        _bytes([
          'fLaC',
          [0, 0, 0, 34],
        ]),
      ),
      'flac',
    );
    expect(
      audioTypeOf(
        _bytes([
          [0, 0, 0, 32],
          'ftypM4A ',
        ]),
      ),
      'm4a',
    );
    expect(
      audioTypeOf(
        _bytes([
          'FORM',
          [0, 0, 0, 0],
          'AIFF',
        ]),
      ),
      'aiff',
    );
    expect(
      audioTypeOf(
        _bytes([
          'OggS',
          [0, 2, 0, 0],
        ]),
      ),
      isNull,
    );
    expect(audioTypeOf(Uint8List(0)), isNull);
  });
}
