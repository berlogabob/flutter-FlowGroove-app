# Handoff 2026-12-13: the "one" is not put on the snare

State: branch `claude/downbeat-not-on-backbeat` off second01 (after #285 and #286), PR against second01.

## Owner report
Summer of '69 on the phone: the map "starts before the measure, on the drum hit, and the whole song grid is shifted".

## Cause
`estimateGrid` picks the "one" from the beat with the strongest onsets (often the snare), then the low-band comb, then an
on-beat first kick. In Summer of '69 and You Give Love a Bad Name (through the Android AAC import), all three ended on a
backbeat: measured over the whole song, the chosen beat and the one two later carried the snare (180–400 Hz) and the
other two carried the kick, by 1.4–1.6×. Every bar line therefore sat one beat early, on the snare.
The Kravitz song shows no such pattern and is unchanged.

## Fix
`_backbeatShift` (audio_analysis.dart): band-pass energy (kick around 70 Hz, snare around 260 Hz) from 10 ms before to
80 ms after every beat, summed per beat of the bar. When beats 1+3 of the current count carry 1.25× more snare than 2+4
and 2+4 carry 1.25× more kick, the "one" moves to the kick beat (the next one unless the other kick beat is clearly
stronger). Applied in `estimateGrid` after the kick override, and in `estimateBars` (bar-map songs) the same way, so
both paths count alike. Measured: Summer of '69 0.389 → 0.821 s (+1 beat), Bad Name 1.542 → 2.031 s (+1 beat; same
phase as 75 ms), Kravitz unchanged.

Shortcut: assumes a rock/pop backbeat in 4/4; a song with its snare on 1 and 3 would be counted as if on 2 and 4.

## Checks
- New test: snare pickup + louder snare on 2 and 4 → downbeat on the kick (fails before the fix: 1999 ms, passes after).
- `flutter test test/services/audio`: all pass. `make design-guard`: green.
- The maps change for the songs this affects: Summer of '69 now has 13 sections (was 17). Names still need checking by ear.

## For the owner
Re-run Analyze on Summer of '69 and Bad Name on the phone (a build with #285, #286 and this) and check bar 1.

## State at stop (owner asked to stop and save, 2026-12-13 evening)
- #285 (free-time intro) and #286 (Android click follows song bars) are merged into second01.
- This PR (#287) is open as a draft against second01, with CI green. It is not merged: merging waits for the owner's OK.
- Not checked on a phone yet: no second01 build with #285/#286/#287 has been installed on the test phone. Next step: build it,
  then re-run Analyze on the 3 rehearsal songs (Bad Name with "Keep", not Stretch) and listen to Click & drums following the drift.
- Not done: adding the band's existing song "Give In to Me" (stored at double tempo, 174; the recording is 87 BPM, E minor) to the
  rehearsal setlist. It needs the phone (the account is only reachable there); the owner hasn't said yet whether to do it himself.
- Still open in Song Map: too many sections, generic "Part X"/"Bridge" names, duplicate part names; AAC import makes small files larger.
