import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flutter_test/flutter_test.dart';

Song _song({List<Section> sections = const [], int bpm = 100, int day = 1}) =>
    Song(
      id: 's1',
      title: 'Live Test',
      artist: 'A',
      ourBPM: bpm,
      sections: sections,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026, 1, day),
    );

void main() {
  final verse = Section(id: 'v', name: 'Verse', chordChart: '[Am]x');

  test('takes edited sections but keeps the metronome copy otherwise', () {
    final active = _song(bpm: 132);
    final fresh = _song(sections: [verse], day: 2);
    final updated = withFreshSections(active, [fresh]);
    expect(updated!.sections, [verse]);
    expect(updated.ourBPM, 132);
  });

  test('null when nothing changed or the song is gone', () {
    final active = _song(sections: [verse]);
    expect(
      withFreshSections(active, [
        _song(sections: [verse]),
      ]),
      isNull,
    );
    expect(withFreshSections(active, const []), isNull);
  });
}
