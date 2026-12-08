import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final beats in [4, 3]) {
    test('basic beat in $beats/4', () {
      final pattern = defaultDrumPattern(beatsPerBar: beats);
      expect(pattern.bars, 1);
      expect(pattern.beatsPerBar, beats);
      expect(pattern.stepsPerBeat, 4);
      expect(
        pattern.hits.where((hit) => hit.note == 36).map((hit) => hit.step),
        [0, 8],
      );
      expect(
        pattern.hits.where((hit) => hit.note == 38).map((hit) => hit.step),
        beats == 4 ? [4, 12] : [4],
      );
      expect(
        pattern.hits.where((hit) => hit.note == 42).map((hit) => hit.step),
        beats == 4 ? [0, 2, 4, 6, 8, 10, 12, 14] : [0, 2, 4, 6, 8, 10],
      );
      expect(pattern.hits, hasLength(beats * 3));
    });
  }
}
