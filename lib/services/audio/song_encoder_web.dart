import 'dart:typed_data';

import 'song_copy.dart';
import 'song_peaks_web.dart';

/// The browser's encoder for the copy of a song.
// shortcut: not written yet. It makes nothing, so the copier vouches for no
// copy and a browser uploads the original, as it always has. The WebCodecs
// encoder replaces this body.
class PlatformSongEncoder implements SongEncoder {
  const PlatformSongEncoder();

  @override
  Future<Uint8List?> encode(Uint8List source, {required int padFrames}) async =>
      null;

  @override
  Future<Int16List?> decode(Uint8List adts) =>
      decodeSongPcm(adts, sampleRate: songCopyRate, durationMs: 0);
}

/// The app's copier.
final songCopier = SongCopier(const PlatformSongEncoder());
