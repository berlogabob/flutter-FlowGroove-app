import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/services/audio/song_structure.dart'
    show SongStructure;
import 'package:flutter_test/flutter_test.dart';

void main() {
  var n = 0;
  String id() => 'r${n++}';
  setUp(() => n = 0);

  const structure = SongStructure(
    sections: [
      (startMs: 0, endMs: 2000, label: 'A', name: 'Chorus 1'),
      (startMs: 2000, endMs: 3000, label: 'B', name: 'Part B 2'),
      (startMs: 3000, endMs: 5000, label: 'A', name: 'Chorus 2'),
    ],
    parts: [
      (startMs: 0, endMs: 1000, sectionIndex: 0, letter: 'a'),
      (startMs: 1000, endMs: 2000, sectionIndex: 0, letter: 'b'),
      (startMs: 2000, endMs: 3000, sectionIndex: 1, letter: 'a'),
      (startMs: 3000, endMs: 4000, sectionIndex: 2, letter: 'a'),
      (startMs: 4000, endMs: 5000, sectionIndex: 2, letter: 'b'),
    ],
    levels: [],
  );

  group('AudioRegion section JSON', () {
    test('round-trips with and without section and copies section', () {
      for (final section in [null, 'Chorus 1']) {
        final region = AudioRegion(
          id: 'r',
          name: 'Chorus 1 a',
          startMs: 0,
          endMs: 1000,
          sectionId: 's',
          section: section,
        );
        final json = region.toJson();
        expect(json.containsKey('section'), section != null);
        final back = AudioRegion.fromJson(json);
        expect(back.section, section);
        expect(back.toJson(), json);
        expect(region.copyWith(name: 'new').section, section);
        expect(region.copyWith(section: 'Verse 2').section, 'Verse 2');
      }
    });

    test('old JSON loads unchanged and non-string section is tolerated', () {
      final json = <String, dynamic>{
        'id': 'old',
        'name': 'Intro',
        'startMs': 0,
        'endMs': 1000,
      };
      final region = AudioRegion.fromJson(json);
      expect(region.section, isNull);
      expect(region.toJson(), json);
      expect(AudioRegion.fromJson({...json, 'section': 42}).section, isNull);
    });
  });

  group('regionsFromStructure', () {
    test('tiles the file and names each part by its section occurrence', () {
      final regions = regionsFromStructure(structure, newId: id);
      expect(regions.map((r) => r.name), [
        'Chorus 1 a',
        'Chorus 1 b',
        'Part B 2 a',
        'Chorus 2 a',
        'Chorus 2 b',
      ]);
      expect(regions.map((r) => r.section), [
        'Chorus 1',
        'Chorus 1',
        'Part B 2',
        'Chorus 2',
        'Chorus 2',
      ]);
      expect(
        [for (final r in regions) (r.startMs, r.endMs)],
        [(0, 1000), (1000, 2000), (2000, 3000), (3000, 4000), (4000, 5000)],
      );
      expect(regions.map((r) => r.id).toSet(), hasLength(5));
      expect(regions.every((r) => r.sectionId == null), isTrue);
    });

    test('sorts parts and fills lead-in and boundary gaps', () {
      final regions = regionsFromStructure(
        SongStructure(
          sections: structure.sections,
          parts: [
            (startMs: 1200, endMs: 2000, sectionIndex: 0, letter: 'b'),
            (startMs: 100, endMs: 1000, sectionIndex: 0, letter: 'a'),
          ],
          levels: const [],
        ),
        newId: id,
      );
      expect(
        [for (final r in regions) (r.name, r.startMs, r.endMs)],
        [('Chorus 1 a', 0, 1000), ('Chorus 1 b', 1000, 2000)],
      );
      expect(
        regionsFromStructure(
          const SongStructure(sections: [], parts: [], levels: []),
          newId: id,
        ),
        isEmpty,
      );
    });
  });

  test(
    'renameSection keeps occurrence numbers, part letters and other regions',
    () {
      final regions = regionsFromStructure(structure, newId: id);
      final before = regions[2].copyWith(sectionId: 'linked', skip: true);
      final input = [...regions]..[2] = before;
      final renamed = renameSection(input, 'part b', 'Verse');
      expect((renamed[2].section, renamed[2].name), ('Verse 2', 'Verse 2 a'));
      expect(renamed[2].toJson(), {
        ...before.toJson(),
        'section': 'Verse 2',
        'name': 'Verse 2 a',
      });
      expect(renamed[0], same(input[0]));
      expect(before.section, 'Part B 2');
      const legacy = AudioRegion(
        id: 'old',
        name: 'Part B 2 a',
        startMs: 0,
        endMs: 1000,
      );
      expect(renameSection([legacy], 'Part B', 'Verse').single, same(legacy));
    },
  );

  group('jogDeltaMs', () {
    const detent = math.pi / 12;

    test('slow motion moves one ms per detent, preserving fractions', () {
      expect(
        jogDeltaMs(detent, math.pi / 2, beatMode: false),
        closeTo(1, 1e-9),
      );
      expect(jogDeltaMs(detent / 4, 0, beatMode: false), closeTo(0.25, 1e-9));
    });

    test('fast motion moves ten ms per detent and blends linearly', () {
      expect(
        jogDeltaMs(detent, 3 * math.pi, beatMode: false),
        closeTo(10, 1e-9),
      );
      expect(
        jogDeltaMs(detent, 4 * math.pi, beatMode: false),
        closeTo(10, 1e-9),
      );
      expect(
        jogDeltaMs(detent, 2 * math.pi, beatMode: false),
        closeTo(5.5, 1e-9),
      );
    });

    test('beat motion moves one beat per detent at any speed', () {
      for (final speed in [0.0, 4 * math.pi]) {
        expect(
          jogDeltaMs(detent, speed, beatMode: true, beatMs: 500),
          closeTo(500, 1e-9),
        );
      }
    });

    test(
      'direction comes from angle, with acceleration using absolute speed',
      () {
        expect(
          jogDeltaMs(-detent, -3 * math.pi, beatMode: false),
          closeTo(-10, 1e-9),
        );
        expect(
          jogDeltaMs(-detent, -math.pi / 2, beatMode: false),
          closeTo(-1, 1e-9),
        );
        expect(
          jogDeltaMs(-detent, 0, beatMode: true, beatMs: 500),
          closeTo(-500, 1e-9),
        );
      },
    );
  });

  group('regionsFromCuts', () {
    test('sorts and drops duplicate, out-of-range and nearby cuts', () {
      final cuts = [3500, 1000, -100, 100, 1000, 1200, 500, 3900, 4500];
      final regions = regionsFromCuts(cuts, durationMs: 4000, newId: id);
      expect(
        [for (final r in regions) (r.startMs, r.endMs)],
        [(0, 500), (500, 1000), (1000, 3500), (3500, 4000)],
      );
      expect(regions.every((r) => r.name.isEmpty), isTrue);
      expect(regions.map((r) => r.id).toSet(), hasLength(4));
      expect(cuts.first, 3500);
    });

    test('keeps names and section links only at matching starts', () {
      final regions = regionsFromCuts(
        [1000, 2000],
        durationMs: 3000,
        newId: id,
        keepNamesFrom: const [
          AudioRegion(
            id: 'old',
            name: 'Intro',
            startMs: 0,
            endMs: 1500,
            sectionId: 'intro',
          ),
          AudioRegion(id: 'gone', name: 'Verse', startMs: 1500, endMs: 3000),
        ],
      );
      expect(regions.first.name, 'Intro');
      expect(regions.first.sectionId, 'intro');
      expect(regions.first.id, isNot('old'));
      expect(
        regions.skip(1).every((r) => r.name.isEmpty && r.sectionId == null),
        isTrue,
      );
    });

    test('no usable cuts covers the file; no duration yields no regions', () {
      expect(regionsFromCuts([], durationMs: 300, newId: id).single.endMs, 300);
      expect(regionsFromCuts([], durationMs: 0, newId: id), isEmpty);
    });
  });

  group('gridCuts', () {
    test('four-bar cuts include the offset and exclude file endpoints', () {
      expect(
        gridCuts(
          const AudioGrid(bpm: 120, offsetMs: 500),
          everyBars: 4,
          durationMs: 16500,
        ),
        [500, 8500],
      );
      expect(
        gridCuts(const AudioGrid(bpm: 120), everyBars: 4, durationMs: 24000),
        [8000, 16000],
      );
    });

    test('negative offsets advance from bar zero into the file', () {
      expect(
        gridCuts(
          const AudioGrid(bpm: 120, offsetMs: -500),
          everyBars: 4,
          durationMs: 16000,
        ),
        [7500, 15500],
      );
      expect(
        gridCuts(const AudioGrid(bpm: 120), everyBars: 0, durationMs: 16000),
        isEmpty,
      );
    });
  });

  group('AudioGrid', () {
    const grid = AudioGrid(bpm: 120, offsetMs: 500); // 2000 ms bars

    test('bar math round-trips', () {
      expect(grid.barMs, 2000);
      expect(grid.barAt(4500), 2);
      expect(grid.msOfBar(2), 4500);
      expect(grid.barAt(0), -0.25);
    });

    test('first downbeat wraps the stored offset by whole bars', () {
      expect(grid.firstDownbeatMs, 500);
      expect(grid.copyWith(offsetMs: 4500).firstDownbeatMs, 500);
      expect(grid.copyWith(offsetMs: -1500).firstDownbeatMs, 500);
      expect(grid.copyWith(offsetMs: 4000).firstDownbeatMs, 0);
      expect(
        const AudioGrid(bpm: 170, offsetMs: 2471).firstDownbeatMs,
        closeTo(1059.235294, 0.000001),
      );
    });

    test('display bars count downbeats and share a tolerance at seams', () {
      final lateGrid = grid.copyWith(offsetMs: 2500);
      expect(lateGrid.displayBarsIn(0, 300), (first: 1, count: 0));
      expect(lateGrid.displayBarsIn(0, 500), (first: 1, count: 0));
      expect(lateGrid.displayBarsIn(0, 2500), (first: 1, count: 1));
      expect(lateGrid.displayBarsIn(0, 2750), (first: 1, count: 1));
      expect(lateGrid.displayBarsIn(2750, 4300), (first: 2, count: 1));
      expect(lateGrid.displayBarsIn(0, 2751), (first: 1, count: 2));
      expect(lateGrid.displayBarsIn(2751, 4300), (first: 3, count: 0));
    });

    test('snap goes to the nearest bar line inside the file', () {
      expect(grid.snap(5300, durationMs: 60000), 4500);
      expect(grid.snap(5600, durationMs: 60000), 6500);
      expect(grid.snap(100, durationMs: 60000), 500);
      expect(grid.snap(59900, durationMs: 60000), 60000);
    });
  });

  test('beat snap uses 120 BPM and a 250 ms offset, then clamps', () {
    const grid = AudioGrid(bpm: 120, offsetMs: 250);
    expect(snapToBeat(grid, 490, durationMs: 5000), 250);
    expect(snapToBeat(grid, 510, durationMs: 5000), 750);
    expect(snapToBeat(grid, 1250, durationMs: 5000), 1250);
    expect(snapToBeat(grid, -500, durationMs: 5000), 0);
    expect(snapToBeat(grid, 4990, durationMs: 5000), 4750);
    expect(snapToBeat(grid, 5100, durationMs: 5000), 5000);
  });

  group('zeroCrossingNear', () {
    test('finds rising and falling sine crossings at 44.1 kHz', () {
      final sine = Int16List.fromList(
        List.generate(
          44100,
          (i) => (16000 * math.sin(2 * math.pi * 5 * i / 44100)).round(),
        ),
      );
      expect(zeroCrossingNear(sine, 44100, 97), 100);
      expect(zeroCrossingNear(sine, 44100, 203), 200);
      expect(zeroCrossingNear(sine, 44100, 150), 150);
    });

    test('square crossings prefer the quieter sample on either side', () {
      final square = Int16List.fromList(
        List.generate(100, (i) => i < 20 || i >= 60 ? -100 : 20),
      );
      expect(zeroCrossingNear(square, 1000, 18), 20);
      expect(zeroCrossingNear(square, 1000, 62), 59);
      expect(zeroCrossingNear(square, 1000, 40), 40);
      expect(zeroCrossingNear(square, 1000, 18, searchMs: 1), 18);
    });

    test('selects nearest crossing in samples before rounding to ms', () {
      final pcm = Int16List(4410)..fillRange(0, 4410, 100);
      pcm.fillRange(2230, pcm.length, -10);
      expect(zeroCrossingNear(pcm, 44100, 50), 51);
    });

    test('empty, silent, invalid and out-of-range inputs stay unchanged', () {
      expect(zeroCrossingNear(Int16List(0), 44100, 50), 50);
      expect(zeroCrossingNear(Int16List(100), 1000, 50), 50);
      final pcm = Int16List.fromList([-100, 10, -100]);
      expect(zeroCrossingNear(pcm, 1000, -1), -1);
      expect(zeroCrossingNear(pcm, 1000, 3), 3);
      expect(zeroCrossingNear(pcm, 0, 1), 1);
    });
  });

  group('splitRegions', () {
    test('first split turns the whole file into two regions', () {
      final r = splitRegions(
        const [],
        atMs: 10000,
        durationMs: 30000,
        newId: id,
      );
      expect(
        [for (final x in r) (x.startMs, x.endMs)],
        [(0, 10000), (10000, 30000)],
      );
      expect(r.map((x) => x.id).toSet().length, 2);
    });

    test('cuts the region under the playhead, keeps its name left', () {
      final start = [
        const AudioRegion(id: 'a', name: 'Intro', startMs: 0, endMs: 8000),
        const AudioRegion(id: 'b', name: 'Verse', startMs: 8000, endMs: 20000),
      ];
      final r = splitRegions(start, atMs: 14000, durationMs: 20000, newId: id);
      expect(
        [for (final x in r) (x.name, x.startMs, x.endMs)],
        [('Intro', 0, 8000), ('Verse', 8000, 14000), ('', 14000, 20000)],
      );
    });

    test('a cut too close to an inner boundary is ignored', () {
      final start = [
        const AudioRegion(id: 'a', name: '', startMs: 0, endMs: 4000),
        const AudioRegion(id: 'b', name: '', startMs: 4000, endMs: 8000),
      ];
      expect(
        splitRegions(start, atMs: 4200, durationMs: 8000, newId: id),
        same(start),
      );
      expect(
        splitRegions(start, atMs: 3800, durationMs: 8000, newId: id),
        same(start),
      );
      expect(
        splitRegions(start, atMs: 10, durationMs: 8000, newId: id),
        same(start),
      );
    });

    test('a cut near the file start or end splits off a skipped edge', () {
      final start = [
        const AudioRegion(id: 'a', name: 'Intro', startMs: 0, endMs: 8000),
      ];
      final lead = splitRegions(start, atMs: 120, durationMs: 8000, newId: id);
      expect(
        [for (final r in lead) (r.startMs, r.endMs, r.skip)],
        [(0, 120, true), (120, 8000, false)],
      );
      expect(lead[1].name, 'Intro');
      final tail = splitRegions(lead, atMs: 7700, durationMs: 8000, newId: id);
      expect(
        [for (final r in tail) (r.startMs, r.endMs, r.skip)],
        [(0, 120, true), (120, 7700, false), (7700, 8000, true)],
      );
      // A skipped lead-in can be nudged down to minEdgeMs.
      expect(moveBoundary(lead, 0, 0)[0].endMs, minEdgeMs);
    });
  });

  test('moveBoundary keeps both sides at least minRegionMs', () {
    final start = [
      const AudioRegion(id: 'a', name: '', startMs: 0, endMs: 4000),
      const AudioRegion(id: 'b', name: '', startMs: 4000, endMs: 8000),
    ];
    final r = moveBoundary(start, 0, 7900);
    expect(r[0].endMs, 8000 - minRegionMs);
    expect(r[1].startMs, 8000 - minRegionMs);
  });

  test('mergeRegion hands its time to a neighbour', () {
    final start = [
      const AudioRegion(id: 'a', name: 'A', startMs: 0, endMs: 4000),
      const AudioRegion(id: 'b', name: 'B', startMs: 4000, endMs: 8000),
      const AudioRegion(id: 'c', name: 'C', startMs: 8000, endMs: 9000),
    ];
    expect(
      [for (final x in mergeRegion(start, 1)) (x.id, x.endMs)],
      [('a', 8000), ('c', 9000)],
    );
    expect(
      [for (final x in mergeRegion(start, 0)) (x.id, x.startMs)],
      [('b', 0), ('c', 8000)],
    );
  });

  test('remapSelection follows regions, not indices, across a split', () {
    const before = [
      AudioRegion(id: 'a', name: 'Intro', startMs: 0, endMs: 4000),
      AudioRegion(id: 'b', name: 'Verse', startMs: 4000, endMs: 8000),
    ];
    var n = 0;
    String id() => 'n${n++}';
    // Split before the loop: Verse moves from index 1 to 2.
    final early = splitRegions(before, atMs: 2000, durationMs: 8000, newId: id);
    expect(remapSelection(before, early, (1, 1)), (2, 2));
    // Split inside the loop: the run covers both halves, same span.
    final inside = splitRegions(
      before,
      atMs: 6000,
      durationMs: 8000,
      newId: id,
    );
    expect(remapSelection(before, inside, (1, 1)), (1, 2));
    expect(remapSelection(before, mergeRegion(before, 1), (0, 0)), (0, 0));
    expect(remapSelection(before, mergeRegion(before, 1), (1, 1)), null);
    expect(remapSelection(before, const [], (0, 1)), null);
  });

  test('toggleSelection builds contiguous runs', () {
    expect(toggleSelection(null, 2), (2, 2));
    expect(toggleSelection((2, 2), 3), (2, 3)); // transition drill
    expect(toggleSelection((2, 3), 0), (0, 3));
    expect(toggleSelection((0, 3), 3), (0, 2));
    expect(toggleSelection((0, 3), 0), (1, 3));
    expect(toggleSelection((0, 3), 1), (1, 1));
    expect(toggleSelection((1, 1), 1), isNull);
  });

  test('loopSpan adds pre-roll without going below zero', () {
    final regions = [
      const AudioRegion(id: 'a', name: '', startMs: 0, endMs: 4000),
      const AudioRegion(id: 'b', name: '', startMs: 4000, endMs: 8000),
      const AudioRegion(id: 'c', name: '', startMs: 8000, endMs: 12000),
    ];
    expect(loopSpan(regions, (1, 2), preRollMs: 2000), (2000, 12000));
    expect(loopSpan(regions, (0, 0), preRollMs: 2000), (0, 4000));
  });

  test('SongLabEntry round-trips grid and regions', () {
    final entry = SongLabEntry(
      id: 'e',
      songId: 's',
      type: LabEntryType.recording,
      authorId: 'u',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
      grid: const AudioGrid(bpm: 98.5, offsetMs: 120, beatsPerBar: 3),
      regions: const [
        AudioRegion(
          id: 'a',
          name: 'Chorus',
          startMs: 0,
          endMs: 4000,
          sectionId: 'sec1',
        ),
      ],
    );
    final back = SongLabEntry.fromJson(entry.toJson());
    expect(back.grid!.bpm, 98.5);
    expect(back.grid!.offsetMs, 120);
    expect(back.grid!.beatsPerBar, 3);
    expect(back.regions.single.name, 'Chorus');
    expect(back.regions.single.sectionId, 'sec1');
  });

  group('linkToSongMap', () {
    test('builds one section per consecutive run of parts', () {
      final parts = regionsFromStructure(structure, newId: id);
      final result = linkToSongMap(parts, const [], newId: id);
      expect(result.created!.map((s) => s.name), [
        'Chorus',
        'Part B',
        'Chorus',
      ]);
      final ids = result.created!.map((s) => s.id).toList();
      expect(result.regions.map((r) => r.sectionId), [
        ids[0],
        ids[0],
        ids[1],
        ids[2],
        ids[2],
      ]);
      expect(result.unmatched, 0);
      // A later run with the same display name is a separate occurrence.
      final repeated = linkToSongMap(
        [...parts, parts.first],
        const [],
        newId: id,
      );
      expect(repeated.created, hasLength(4));
    });

    test('links each run to the n-th base name, ignoring case', () {
      final parts = regionsFromStructure(structure, newId: id);
      final result = linkToSongMap(parts, [
        Section(id: 'first', name: 'chorus'),
        Section(id: 'verse', name: 'Verse'),
        Section(id: 'second', name: 'CHORUS'),
      ], newId: id);
      expect(result.regions.map((r) => r.sectionId), [
        'first',
        'first',
        null,
        'second',
        'second',
      ]);
      expect(result.created, isNull);
      expect(result.unmatched, 1);
    });

    const regions = [
      AudioRegion(id: 'a', name: 'Intro', startMs: 0, endMs: 1000),
      AudioRegion(id: 'b', name: 'Chorus', startMs: 1000, endMs: 2000),
      AudioRegion(id: 'c', name: '', startMs: 2000, endMs: 3000),
      AudioRegion(id: 'd', name: 'chorus', startMs: 3000, endMs: 4000),
    ];

    test('builds a map in play order when the song has none', () {
      final r = linkToSongMap(regions, const [], newId: id);
      expect(r.created!.map((s) => s.name), ['Intro', 'Chorus', 'chorus']);
      expect(r.regions[2].sectionId, isNull);
      expect([
        r.regions[0].sectionId,
        r.regions[1].sectionId,
        r.regions[3].sectionId,
      ], r.created!.map((s) => s.id).toList());
    });

    test('links the n-th occurrence and never rewrites an existing map', () {
      final sections = [
        Section(id: 's1', name: 'Chorus'),
        Section(id: 's2', name: 'Verse'),
        Section(id: 's3', name: 'Chorus'),
      ];
      final r = linkToSongMap(regions, sections, newId: id);
      expect(r.created, isNull);
      expect(r.regions.map((x) => x.sectionId), [null, 's1', null, 's3']);
      expect(r.unmatched, 1); // Intro has no counterpart
    });
  });

  group('click sync', () {
    test('only whole-BPM grids sync', () {
      expect(canSyncToClick(null), isFalse);
      expect(canSyncToClick(const AudioGrid(bpm: 120)), isTrue);
      expect(canSyncToClick(const AudioGrid(bpm: 98.5)), isFalse);
    });

    test('regionSpans maps regions to bars from the downbeat', () {
      const grid = AudioGrid(bpm: 120, offsetMs: 1000); // 2000 ms bars
      final spans = regionSpans(const [
        AudioRegion(id: 'pickup', name: '', startMs: 0, endMs: 1000),
        AudioRegion(id: 'intro', name: '', startMs: 1000, endMs: 9000),
        AudioRegion(id: 'verse', name: '', startMs: 9000, endMs: 25100),
      ], grid);
      expect(
        [for (final s in spans) (s.sectionId, s.startBar, s.bars)],
        [('intro', 0, 4), ('verse', 4, 8)],
      );
    });

    test('alignToDownbeat drops a pickup or pads silence', () {
      final pcm = Int16List.fromList(List.generate(10, (i) => i + 1));
      expect(alignToDownbeat(pcm, 3, 1000), [4, 5, 6, 7, 8, 9, 10]);
      expect(alignToDownbeat(pcm, -2, 1000).take(4), [0, 0, 1, 2]);
      expect(alignToDownbeat(pcm, 0, 1000), same(pcm));
    });
  });

  test('skipTarget jumps over a run of skipped regions', () {
    const regions = [
      AudioRegion(id: 'a', name: '', startMs: 0, endMs: 1000, skip: true),
      AudioRegion(id: 'b', name: '', startMs: 1000, endMs: 2000, skip: true),
      AudioRegion(id: 'c', name: 'Verse', startMs: 2000, endMs: 5000),
      AudioRegion(id: 'd', name: '', startMs: 5000, endMs: 6000, skip: true),
    ];
    expect(skipTarget(regions, 500), 2000);
    expect(skipTarget(regions, 2500), isNull);
    expect(skipTarget(regions, 5500), 6000);
    expect(AudioRegion.fromJson(regions.first.toJson()).skip, isTrue);
    expect(regions[2].toJson().containsKey('skip'), isFalse);
  });

  test('cropRegions keeps the window, shifted to zero', () {
    const regions = [
      AudioRegion(id: 'a', name: 'A', startMs: 0, endMs: 3000),
      AudioRegion(id: 'b', name: 'B', startMs: 3000, endMs: 6000),
      AudioRegion(id: 'c', name: 'C', startMs: 6000, endMs: 9000),
    ];
    final r = cropRegions(regions, startMs: 1000, endMs: 6000);
    expect(
      [for (final x in r) (x.name, x.startMs, x.endMs)],
      [('A', 0, 2000), ('B', 2000, 5000)],
    );
    const grid = AudioGrid(bpm: 120, offsetMs: 500);
    // Bar lines (every 2 s from 0.5 s) stay on the same audio.
    expect(cropGrid(grid, 1000).offsetMs, 1500);
  });

  test('cropRegions counts from where the audio was really cut', () {
    // Asked for from 1000 ms; the AAC frame it fell in starts at 988 ms.
    const regions = [
      AudioRegion(id: 'a', name: 'A', startMs: 0, endMs: 1000),
      AudioRegion(id: 'b', name: 'B', startMs: 1000, endMs: 3000),
      AudioRegion(id: 'c', name: 'C', startMs: 3000, endMs: 6000),
    ];
    final r = cropRegions(regions, startMs: 1000, endMs: 6000, zeroMs: 988);
    // B and C keep their place on the audio; nothing is left of A, though
    // 12 ms of it are in the file.
    expect(
      [for (final x in r) (x.name, x.startMs, x.endMs)],
      [('B', 12, 2012), ('C', 2012, 5012)],
    );
  });
}
