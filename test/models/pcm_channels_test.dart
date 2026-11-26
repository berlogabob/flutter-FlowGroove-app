import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Frames 0..9: left is the frame number, right its negative.
  Int16List stereo() {
    final pcm = Int16List(20);
    for (var frame = 0; frame < 10; frame++) {
      pcm[frame * 2] = frame;
      pcm[frame * 2 + 1] = -frame;
    }
    pcmChannels[pcm] = 2;
    return pcm;
  }

  test('a stereo buffer is cut to the downbeat by whole frames', () {
    // 3 ms at 1 kHz is three frames, six samples.
    final cut = alignToDownbeat(stereo(), 3, 1000);
    expect(cut, hasLength(14));
    expect(cut.take(4), [3, -3, 4, -4]);
    expect(pcmChannels[cut], 2);
  });

  test('a pickup before the file is padded by whole frames', () {
    final padded = alignToDownbeat(stereo(), -2, 1000);
    expect(padded, hasLength(24));
    expect(padded.take(6), [0, 0, 0, 0, 0, 0]);
    expect(padded.skip(6).take(2), [1, -1]);
    expect(pcmChannels[padded], 2);
  });

  test('a buffer with no mark is mono, as it always was', () {
    final mono = Int16List.fromList([10, 11, 12, 13]);
    expect(pcmChannels[mono], isNull);
    final cut = alignToDownbeat(mono, 1, 1000);
    expect(cut, [11, 12, 13]);
    expect(pcmChannels[cut], isNull);
  });
}
