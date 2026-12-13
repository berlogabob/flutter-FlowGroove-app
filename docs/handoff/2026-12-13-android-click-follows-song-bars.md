# Handoff 2026-12-13: Android click follows a song that drifts

State: branch `claude/android-click-follows-bars` off second01, draft PR against second01. Kotlin compiled and unit-tested
in the cloud (kotlinc 2.1 + Robolectric android-all); not yet heard on a phone.

## Why
On the Song Map, a recording made without a click (e.g. "You Give Love a Bad Name", "Are You Gonna Go My Way") gets a bar
map (`AudioGrid.bars`): its bars drift about ±0.2 s from one steady tempo. The sequencer engines (web, iOS, macOS) follow
the bar map. Android's native engine ran one fixed tick interval, so `songLocks` refused these songs there and Click &
drums showed "Needs a whole-number BPM grid" (the message is about the other case; the real reason was the bar map).
A rounded steady click would slide up to half a beat off the band, so the owner chose (2026-12-13): make Android follow
the drift.

## What changed
- `SongBars` (BackingMixer.kt): a song's bars in seconds from bar 0, extrapolated past both ends with the nearest bar's
  length, as Dart's `AudioGrid.bars`.
- `absoluteTickFrame` / `barStartFrame` take optional `bars`: ticks then fall evenly inside each song bar. Without bars
  nothing changes (all existing callers and tests).
- `BackingMixer.load(..., barStarts)`: kept with the stems. `mix` uses them for the engine's bar starts and for where it
  reads the song, so the song plays straight through (1:1) while the bars follow it. `clickBars(bpm, interval)` hands
  them to the click only while the engine runs the grid the stems were rendered on (the same "audible" rule as before).
- `MetronomeEngine` render loop: asks `clickBars` for the active and the pending config; ticks (`mixTicks`), tails, bar
  callbacks and `rebaseGrid` all use them. When stems are loaded or cleared while the click runs, the grid is rebased
  onto the new bars with the bar phase kept.
- `firstTickAtOrAfter` walks back as well as on when following bars (they can be a beat off the steady estimate).
- `MainActivity` `backingLoad` reads `barStarts`; `PlatformBackingEngine.load` sends them.
- Dart: `followsSongBars` (Android, not web). `songLocks` allows bar-map grids there; `attachAudio` computes `barStarts`
  and renders the drums on the song's bars (`renderDrumsOnBars`) for Android as it did for the sequencer.

## Checks
- Kotlin: SongBarsTest (5 new: tick placement and extrapolation, back-walking search, song read 1:1 through the bars,
  click bars only on the render grid, rebase onto the same bars keeps the grid) + the 26 existing tests: all pass.
- Dart: new tests for the platform channel (`barStarts` sent), `attachAudio` on Android (bars passed in seconds from
  bar 0) and `songLocks` on Android; the "whole-BPM engine" test now pins a non-Android platform, its assertions unchanged.
  `flutter test test/providers test/services/audio/seq test/services/audio/backing_engine_platform_test.dart
  test/screens/practice_regions_screen_test.dart test/screens/practice_regions test/models/audio_grid_bars_test.dart`:
  all pass. `make design-guard`: green.
- MainActivity.kt was not compiled in the cloud (needs the Flutter embedding); CI's Android APK build compiles it.

## For the owner (phone check)
On the A24: open Bad Name's Song Map, turn on Click & drums, play from a few places (start, middle, last chorus) and
listen whether the click stays with the drums; try a loop pad and Drums on. Debug builds log `[click] song on its click`.
