# Handoff 2026-12-13: Song Map counts phrases from where the band comes in

State: branch `claude/project-thread-9irh5t` off second01, draft PR against second01. Not yet checked on a phone.

## What was tested
The owner asked for a hands-on test of the Song Map auto-map ("Analyze song") on three rehearsal songs:
"Are You Gonna Go My Way" (Lenny Kravitz), "You Give Love a Bad Name" (Bon Jovi), "Summer of '69" (Bryan Adams).
They were run two ways: offline in the cloud with the app's own code (`estimateGrid` → `gridOfSong` → `analyseStructure` →
`regionsFromStructure`, PCM from ffmpeg, also through a 128 kbps AAC round trip like the Android import), and in the app on
an Android phone in the owner's band.

- Tempo was right on all three (129, 122.7, 138.8 BPM against 129, 123, 139 published). About 2 s per song in the cloud,
  4 s on the phone.
- Weak spots, not fixed here: Summer of '69 splits into 17 sections (9 unnamed); "Bridge" is used for every late section
  (Bridge 1–5 on the Kravitz song); identical part names sit side by side ("Outro a" ×5); some 2-bar parts inside 4-bar runs.
- An "error" on Bad Name could not be reproduced: a re-run finished cleanly and the log showed nothing from the app. It
  most likely came from a script attaching a file on the same phone at the same moment.

## What was fixed, and why
**Owner report:** on Bad Name the intro looked one bar off, and so did the whole song.

**Cause:** the song opens with the chorus sung in free time; the band comes in at about 7.3 s. The grid's bars were run
back from the band over that opening, so the structure analysis counted its bars (and its 4/8-bar phrases) from 1.5 s.
The band comes in three bars later, so every phrase boundary landed one bar off the band's phrases (3 ≡ −1 mod 4).

**Fix:**
- `freeTimeEntryMs` (audio_analysis.dart): the first kick (`firstKickSeconds`) when the bars before it do not hold the
  grid (`_standing` / `_holds`, bar by bar on the grid's own bars, as `gridWithBars` weighs them) and it is at least two
  bars in. A guitar riff the drums join later stands on the grid and is left alone (the Kravitz intro: 12 of 28 beats on
  the line, 58 % of the hit weight).
- `analyseStructure(..., entryMs:)`: starts the analysed bars at the bar line nearest that entry. The opening stays in
  the first region (regions already include a pickup).
- `analyseStructureRequest` (auto_slice_sheet.dart, used by Analyze song and Auto-slice) passes it; the helper sits at
  the end of the file because a line added above the sheet's dialogs unlinks their FigCraft spec.

**Result offline:** Bad Name's Intro now ends 8 bars after the band comes in (0:23.1 instead of 0:17.2). The Kravitz song
and Summer of '69 give the same map as before.

## Click on the phone (not changed, needs a decision)
On Android, Click & drums said "Needs a whole-number BPM grid" for Bad Name. The real reason: `songLocks` refuses a grid
with a bar map (`grid.bars != null`) on engines without the sequencer (Android); the sequencer engines (web, iOS, macOS)
follow it. Bad Name and the Kravitz song drift about ±0.2 s from one steady tempo (not recorded to a click), so a rounded
steady click would drift away from the band; it is not a fix. Options: teach the Android engine to follow the bar map, or
offer a steady grid with a warning. The message text is in the FigCraft spec `practice_regions_speed_n.json`, so changing
it needs the owner's approval.

## Checks
- New tests: `freeTimeEntryMs` (sung opening → entry; riff on the grid → null; band from the start → null),
  `analyseStructure` entry (phrases counted from the entry bar; an entry within two bars changes nothing).
- `flutter test test/services/audio test/screens/practice_regions test/screens/practice_regions_screen_test.dart
  test/screens/practice_setup_wizard_test.dart`: all pass. `make design-guard`: green.

## For the owner
- Re-run Analyze song on Bad Name in the app and check the Intro and the next sections against the band.
- Decide on the Android click for songs whose tempo drifts (above).
