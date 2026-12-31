import 'package:fake_async/fake_async.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/screens/songs/chordpro_sync_controller.dart';
import 'package:flowgroove/utils/chordpro.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Song blank() => Song(
    id: 'x',
    title: '',
    artist: '',
    createdAt: DateTime(2020),
    updatedAt: DateTime(2020),
  );

  group('x_flowgroove_section extras round-trip', () {
    test('bars + colour survive songToChordPro -> chordProToSong', () {
      final song = blank().copyWith(
        title: 'T',
        sections: [
          Section(
            id: 's1',
            name: 'Verse 1',
            duration: 4,
            colorValue: 0xFFE65100,
            chordChart: '[Am]hi',
          ),
        ],
      );
      final parsed = chordProToSong(songToChordPro(song), base: blank());
      expect(parsed.sections.single.duration, 4);
      expect(parsed.sections.single.colorValue, 0xFFE65100);
      expect(
        parsed.unknownDirectives,
        isEmpty,
      ); // x_flowgroove_section is known
    });
  });

  group('reconcileSections', () {
    test('chords-only text edit keeps id/duration/colour', () {
      final existing = [
        Section(
          id: 'v1',
          name: 'Verse',
          duration: 3,
          colorValue: 0xFF112233,
          chordChart: '[Am]old',
        ),
      ];
      // Parsed from hand-typed text (no extras directive) → duration 1, no colour.
      final parsed = [
        Section(id: 'cp_sec_0', name: 'Verse', chordChart: '[Am]new'),
      ];
      final out = reconcileSections(existing, parsed);
      expect(out.single.id, 'v1'); // identity preserved
      expect(out.single.duration, 3); // extra preserved
      expect(out.single.colorValue, 0xFF112233); // extra preserved
      expect(out.single.chordChart, '[Am]new'); // content updated
    });

    test('reorder preserves each section identity', () {
      final existing = [
        Section(id: 'a', name: 'Verse', colorValue: 0xFFAAAAAA),
        Section(id: 'b', name: 'Chorus', colorValue: 0xFFBBBBBB),
      ];
      final parsed = [
        Section(id: 'x', name: 'Chorus'),
        Section(id: 'y', name: 'Verse'),
      ];
      final out = reconcileSections(existing, parsed);
      expect(out.map((s) => s.name).toList(), ['Chorus', 'Verse']);
      expect(out[0].id, 'b'); // Chorus kept its id/colour
      expect(out[0].colorValue, 0xFFBBBBBB);
      expect(out[1].id, 'a');
    });

    test('repeated names match in order', () {
      final existing = [
        Section(id: 'c1', name: 'Chorus', colorValue: 0xFF111111),
        Section(id: 'c2', name: 'Chorus', colorValue: 0xFF222222),
      ];
      final parsed = [
        Section(id: 'p1', name: 'Chorus'),
        Section(id: 'p2', name: 'Chorus'),
      ];
      final out = reconcileSections(existing, parsed);
      expect(out[0].id, 'c1');
      expect(out[0].colorValue, 0xFF111111);
      expect(out[1].id, 'c2');
      expect(out[1].colorValue, 0xFF222222);
    });

    test('unmatched parsed section is added as new', () {
      final existing = [Section(id: 'v1', name: 'Verse')];
      final parsed = [
        Section(id: 'p1', name: 'Verse'),
        Section(id: 'p2', name: 'Bridge'),
      ];
      final out = reconcileSections(existing, parsed);
      expect(out.length, 2);
      expect(out[0].id, 'v1');
      expect(out[1].id, 'p2'); // new section kept as-is
      expect(out[1].name, 'Bridge');
    });
  });

  group('text edits', () {
    ChordProSyncController editor(List<Section> sections) {
      final c = ChordProSyncController(sections: sections);
      addTearDown(c.dispose);
      return c;
    }

    void type(ChordProSyncController c, String text) => c
      ..updateFromText(text)
      ..flushPending();

    test('bars=1 in the text makes a long section one bar', () {
      final c = editor([Section(id: 'v', name: 'Verse', duration: 4)]);
      type(c, c.text.replaceAll('bars=4', 'bars=1'));
      expect(c.sections.single.duration, 1);
    });

    test('taking the bars line out keeps the length', () {
      final c = editor([Section(id: 'v', name: 'Verse', duration: 4)]);
      type(c, c.text.replaceAll('{x_flowgroove_section: bars=4}\n', ''));
      expect(c.sections.single.duration, 4);
    });

    test('reorder and rename in the text keeps every id unique', () {
      final c = editor([
        Section(id: 'v', name: 'Verse', chordChart: '[Am]v'),
        Section(id: 'c', name: 'Chorus', chordChart: '[C]c'),
      ]);
      type(
        c,
        '{start_of_verse: Chorus}\n[C]c\n{end_of_verse}\n'
        '{start_of_verse: New}\n[Am]v\n{end_of_verse}',
      );
      expect(c.sections.map((s) => s.name), ['Chorus', 'New']);
      expect(c.sections.first.id, 'c');
      expect(c.sections.map((s) => s.id).toSet(), hasLength(2));
    });

    test('a capo typed in the text is kept when the map changes', () {
      final c = editor([]);
      expect(c.capo, isNull);
      type(c, '{capo: 5}');
      c.updateFromMap([Section(id: 'v', name: 'Verse')]);
      expect(c.capo, 5);
      expect(c.text, contains('{capo: 5}'));
    });

    test('a rename in the text keeps the section', () {
      final c = editor([
        Section(id: 'v', name: 'Verse', chordChart: '[Am]v'),
        Section(id: 'c', name: 'Chorus', chordChart: '[C]c'),
      ]);
      type(c, c.text.replaceAll('label="Verse"', 'label="Intro"'));
      expect(c.sections.map((s) => s.id), ['v', 'c']);
    });

    test('sections added in two sittings do not share an id', () {
      final c = editor([Section(id: 'cp_sec_1', name: 'Verse')]);
      type(c, '${c.text}\n{start_of_verse: Bridge}\n[F]x\n{end_of_verse}');
      expect(c.sections.map((s) => s.id).toSet(), hasLength(2));
    });
  });

  group('ChordProSyncController', () {
    test('updateFromMap regenerates the text', () {
      final c = ChordProSyncController(sections: []);
      c.updateFromMap([Section(id: 'a', name: 'Intro', chordChart: '[C]')]);
      expect(c.sections.single.name, 'Intro');
      expect(c.text, contains('Intro'));
      c.dispose();
    });

    test('debounced text edit reconciles onto existing structure', () {
      late ChordProSyncController c;
      fakeAsync((async) {
        c = ChordProSyncController(
          sections: [
            Section(
              id: 'v1',
              name: 'Verse',
              duration: 3,
              colorValue: 0xFF112233,
              chordChart: '[Am]old',
            ),
          ],
          debounce: const Duration(milliseconds: 10),
        );
        c.updateFromText(c.text.replaceAll('[Am]old', '[Am]new'));
        async.elapse(const Duration(milliseconds: 9));
        expect(c.sections.single.chordChart, '[Am]old'); // not before time
        async.elapse(const Duration(milliseconds: 1));
      });
      expect(c.sections.single.id, 'v1'); // identity kept
      expect(c.sections.single.duration, 3); // extra kept
      expect(c.sections.single.colorValue, 0xFF112233);
      expect(c.sections.single.chordChart, contains('[Am]new'));
      c.dispose();
    });

    test(
      'isImportConflict only when structure differs over a non-empty map',
      () {
        const doc = '{start_of_chorus: Chorus}\n[C]x\n{end_of_chorus}';
        final withMap = ChordProSyncController(
          sections: [Section(id: 'a', name: 'Verse')],
        );
        expect(withMap.isImportConflict(doc), isTrue);
        final empty = ChordProSyncController(sections: []);
        expect(empty.isImportConflict(doc), isFalse);
        withMap.dispose();
        empty.dispose();
      },
    );

    test('applyImport replace vs append', () {
      final c = ChordProSyncController(
        sections: [Section(id: 'a', name: 'Verse')],
      );
      c.applyImport([Section(id: 'b', name: 'Chorus')], ImportMode.append);
      expect(c.sections.map((s) => s.name).toList(), ['Verse', 'Chorus']);
      c.applyImport([Section(id: 'z', name: 'Outro')], ImportMode.replace);
      expect(c.sections.map((s) => s.name).toList(), ['Outro']);
      c.dispose();
    });
  });
}
