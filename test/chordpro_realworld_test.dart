import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/utils/chordpro.dart';
import 'package:flutter_test/flutter_test.dart';

/// A ChordPro chart as a musician would paste it (made-up lyrics): plain `: Label`
/// section headers, a `{comment: Intro}` header with chords before the first
/// block, repeated choruses, and a slash-named final section. Guards that
/// [chordProToSong] syncs the header metadata AND the full section/song-map
/// structure — not just FlowGroove's own `songToChordPro` output.
const _porchLight = '''
{title: Porch Light}
{artist: The Glass Birds}
{key: Dm}
{time: 4/4}
{tempo: 123}
{capo: 0}

{comment: Intro}
[Dm] [Gm] [Bb] [A7]

{start_of_verse: Verse 1}
[Dm]We left the porch light [Gm]on,
[Bb]Counted every passing car until the [A7]dawn.
{end_of_verse}

{start_of_verse: Verse 2}
[Dm]You took the morning [Gm]train,
[Bb]So far beyond the river and the [A7]rain.
{end_of_verse}

{start_of_chorus: Chorus}
[Dm]We only waved across the [Gm]yard,
[Bb]I read the letter [A7]twice.
{end_of_chorus}

{start_of_verse: Verse 3}
[Dm]The kettle [Gm]sings, the room is cold,
{end_of_verse}

{start_of_chorus: Chorus}
[Dm]We only waved across the [Gm]yard,
{end_of_chorus}

{start_of_chorus: Chorus}
[Dm]We only waved across the [Gm]yard,
{end_of_chorus}

{start_of_bridge: Bridge}
[Dm]Light... [Bb]light,
{end_of_bridge}

{start_of_chorus: Chorus}
[Dm]We only waved across the [Gm]yard,
{end_of_chorus}

{start_of_chorus: Final Chorus / Outro}
[Dm]We only waved across the [Gm]yard,
[Dm]light
{end_of_chorus}
''';

void main() {
  Song blank() => Song(
    id: 'x',
    title: '',
    artist: '',
    createdAt: DateTime(2020),
    updatedAt: DateTime(2020),
  );

  group('chordProToSong on real-world ChordPro', () {
    final p = chordProToSong(_porchLight, base: blank());

    test('syncs header metadata', () {
      expect(p.song.title, 'Porch Light');
      expect(p.song.artist, 'The Glass Birds');
      expect(p.song.ourKey, 'Dm');
      expect(p.song.ourBPM, 123);
      expect(p.song.accentBeats, 4); // time 4/4
      expect(keyToScale(p.song.ourKey!).quality, 'minor'); // D minor
    });

    test('keeps real section labels incl. comment-Intro and slash names', () {
      expect(p.sections.map((s) => s.name).toList(), [
        'Intro',
        'Verse 1',
        'Verse 2',
        'Chorus',
        'Verse 3',
        'Chorus',
        'Chorus',
        'Bridge',
        'Chorus',
        'Final Chorus / Outro',
      ]);
    });

    test('captures the Intro chords that precede the first block', () {
      expect(p.sections.first.name, 'Intro');
      expect(p.sections.first.chordChart, '[Dm] [Gm] [Bb] [A7]');
    });

    test('derives the song map from section order', () {
      expect(
        songMapSummary(p.sections.map((s) => s.name).toList()),
        'Intro · Verse 1 · Verse 2 · Chorus · Verse 3 · Chorus ×2 · Bridge · '
        'Chorus · Final Chorus / Outro',
      );
    });
  });
}
