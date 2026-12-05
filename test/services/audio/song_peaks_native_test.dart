import 'dart:typed_data';

import 'package:flowgroove/services/audio/song_peaks_native.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(List<Object> parts) => Uint8List.fromList([
  for (final part in parts)
    if (part is String) ...part.codeUnits else ...(part as List<int>),
]);

void main() {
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
