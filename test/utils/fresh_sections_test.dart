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

  test('takes a longer, renamed or rewritten section', () {
    final active = _song(sections: [verse]);
    for (final edited in [
      verse.copyWith(duration: 8),
      verse.copyWith(name: 'Chorus'),
      verse.copyWith(chordChart: '[C]y'),
    ]) {
      final updated = withFreshSections(active, [
        _song(sections: [edited], day: 2),
      ]);
      expect(updated?.sections.single.toJson(), edited.toJson());
    }
    // A newer save with the same sections changes nothing.
    expect(
      withFreshSections(active, [
        _song(sections: [verse.copyWith()], day: 2),
      ]),
      isNull,
    );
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
