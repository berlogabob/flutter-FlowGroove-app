import 'dart:typed_data';

import 'package:flowgroove/services/audio/audio_note_edit.dart';
import 'package:flowgroove/services/audio/song_copy.dart';
import 'package:flutter_test/flutter_test.dart';

/// An ADTS stream of frames carrying [payloads] bytes each: AAC-LC, 44.1 kHz,
/// one channel, 7-byte headers.
Uint8List adts(List<int> payloads) {
  final out = BytesBuilder();
  for (final payload in payloads) {
    final length = 7 + payload;
    out
      ..add([
        0xFF,
        0xF1,
        0x50,
        0x40 | (length >> 11),
        (length >> 3) & 0xFF,
        ((length & 7) << 5) | 0x1F,
        0xFC,
      ])
      ..add(List.filled(payload, payload & 0xFF));
  }
  return out.toBytes();
}

void main() {
  test('the pad makes the lead-in whole frames', () {
    expect(leadPad(2112), 960); // Apple's encoder: three frames
    expect(leadPad(2048), 0); // Android's: two
    expect(leadPad(1024), 0);
    expect(leadPad(0), 0);
    expect(leadPad(1), 1023);
  });

  test('lead frames are dropped whole, and the rest is untouched', () {
    final stream = adts([10, 20, 30, 40]);
    final cut = dropLeadFrames(stream, 3)!;
    expect(parseAdtsFrames(cut)!.length, 1);
    expect(cut, stream.sublist(stream.length - 47));
    expect(dropLeadFrames(stream, 0), stream);
    // Nothing would be left, or it is no AAC at all.
    expect(dropLeadFrames(stream, 4), isNull);
    expect(dropLeadFrames(Uint8List.fromList([1, 2, 3]), 1), isNull);
  });

  test('only ADTS AAC counts as a copy', () {
    expect(isSongCopy(adts([10])), isTrue);
    expect(isSongCopy(Uint8List.fromList('RIFF....WAVE'.codeUnits)), isFalse);
    expect(isSongCopy(Uint8List(0)), isFalse);
  });

  test('a copy is made at the rate the engine mixes at', () {
    expect(songCopyRate, 44100);
    expect(aacFrame, 1024);
  });
}
