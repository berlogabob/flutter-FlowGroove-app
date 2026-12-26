import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'audio_note_edit.dart';
import 'song_copy.dart';
import 'song_peaks_native.dart';

const _audio = MethodChannel('com.flowgroove/audio');

/// The system's AAC encoder, on a Mac, on iOS and on Android: `toAac` on the
/// app's audio channel reads any file the system knows, resamples it to
/// 44.1 kHz and writes ADTS AAC-LC, 160 kbps in stereo.
class PlatformSongEncoder implements SongEncoder {
  const PlatformSongEncoder();

  @override
  Future<Uint8List?> encode(
    Uint8List source, {
    required int padFrames,
    String? path,
  }) async {
    // Android's reader goes by what is in a file, so it also takes kinds
    // this app has no name for (Opus, Ogg); Apple's goes by the extension.
    final type = audioTypeOf(source) ?? (Platform.isAndroid ? 'bin' : null);
    if (type == null) return null;
    // A picked file is read where it is when the reader will take it under
    // its own name: a master of hundreds of MB is not written out again.
    final own =
        path != null &&
        (Platform.isAndroid || path.toLowerCase().endsWith('.$type'));
    File? input;
    File? output;
    try {
      // Inside the try: a unit test has no temporary directory.
      final base =
          '${(await getTemporaryDirectory()).path}/'
          'copy_${DateTime.now().microsecondsSinceEpoch}';
      output = File('$base.out.aac');
      if (!own) {
        input = File('$base.$type');
        await input.writeAsBytes(source);
      }
      await _audio.invokeMethod<Object?>('toAac', {
        'in': own ? path : input!.path,
        'out': output.path,
        'sampleRate': songCopyRate,
        'bitrate': 160000,
        'padFrames': padFrames,
      });
      final bytes = await output.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (e) {
      // The type only: the message can hold the path of the user's song.
      debugPrint('toAac failed: ${e.runtimeType}');
      return null;
    } finally {
      for (final file in [input, output]) {
        if (file != null && file.existsSync()) file.deleteSync();
      }
    }
  }

  @override
  Future<Int16List?> decode(Uint8List adts) => decodeSongPcm(
    adts,
    sampleRate: songCopyRate,
    durationMs: adtsDurationMs(adts) ?? 0,
  );
}

/// The app's copier: it measures this device's encoder once and keeps what
/// it found.
final songCopier = SongCopier(const PlatformSongEncoder());
