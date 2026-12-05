# Live Session: one host plays, everyone follows (slice 1: one song)

## Context
A jam-session organiser asked for this: performers see the same song position, the current section's chords and lyrics, and a tempo blink, with an optional click. Slice 1 covers one song. The host drives the launchpad pads, and any signed-in user who has the link follows. Setlist and event orchestration is slice 2.

Decided with the user:
- Followers are signed-in users with a link.
- Followers see the visuals and can turn on a local click.
- Slice 1 is one song.

## How it fits the current app
| Need | Already exists | New |
|---|---|---|
| Host controls | `LaunchpadView` pads + `backingTransportProvider` (playingId, queuedId, quantized `_launch`, songBar) | A "Go live" button and a listener that publishes changes. The engine is not touched. |
| Tempo / click | `metronomeProvider` (bpm, timeSignature, isPlaying, countIn) | Follower click starting on a computed bar boundary |
| Chords / lyrics | `Section.chordChart` + `ChordChartView` + `chordpro.dart` | – |
| Beat blink | `_PulseDot` in `concert_mode_screen.dart:250` | Moved to a shared widget |
| Song map | `SectionSpan{sectionId,startBar,bars}` | Follower section strip built from the spans |
| Realtime | Firestore `.snapshots()` → `StreamProvider.autoDispose.family` | `liveSessions/{id}` doc |
| Access | Band rules block outsiders; there is no anonymous auth | The song is copied into the session doc. Rule: `get` for any signed-in user, no `list`, so the auto-id is the capability. Only the host can write, and not the demo account. |
| Clock | Nothing exists | `serverTime` callable; the client keeps the sample with the smallest round trip, `offset = server - (t0+t1)/2` |
| Routing | go_router, signed-in redirect, cold-start auth wait (join link) | `/live?s=<id>`, query param only, never `extra` |
| Slice 2 | Setlist `loadSetlistQueue`, event share links, `getEventView` | The host steps through `SetlistItem`s and the song snapshot is swapped per item |

**Core idea.** The host writes only when something changes: start, stop, tempo, pad queued or launched. It never writes per beat. Each follower works out the position locally:

```
bar(now) = anchorBar + (now + offset - anchorServerMs) / barMs
```

Queued pads are announced before their bar boundary, so Firestore's 100–300 ms delay doesn't show.

**Doc shape.** `liveSessions/{id}`:
- `hostUid`, `status` (`live` or `ended`), `createdAt`, `expiresAt` (TTL)
- `song{title, artist, bpm, beatsPerBar, sections[{id,name,colorValue,chordChart,notes}], spans[]}`
- `transport{playing, bpm, beatsPerBar, anchorBar, anchorServerMs, playingId, queuedId, queuedAtBar}`

## Phase D: design first in FigCraft (before any Dart)
Specs follow `design/figcraft/SPEC.md` and reuse existing nodes from `song_map_*.json`, `concert_mode.json` and `metronome_launchpad.json`. There are 5 new frames, each in Dark and Light, on the "Song Map" page:
1. `live_follow`: follower screen while playing. It has a section strip with the current section lit, a big current chord chart, a smaller next section below, a pulse dot, bar:beat, BPM and a click toggle.
2. `live_follow_waiting`: the "Waiting for host" and "Session ended" states.
3. `live_host_badge`: the launchpad transport with a LIVE badge and an End button.
4. `live_share_sheet`: the link, a copy/share action and a QR code (reusing the band-invite QR pattern).
5. `live_follow_tablet`: wide layout for an iPad on a music stand.

Gates: `build.py check` and `dryrun` on each spec, then `build.py screen` and a PNG export for my review. The frames get `source` anchors, so `surfaces.py` links them once the Dart exists. Implementation starts only after the user approves the PNGs.

## Execution model: small tracked tasks
The task data goes in `docs/plans/live-session/`:
- `PLAN.md`: this file, trimmed
- `tasks.json`: the `plan_run.py` format
- `ledger.jsonl`
- `STATUS.md`
- `FINAL.txt`

The runner is `scripts/plan_run.py` with `PLAN_DIR=docs/plans/live-session PLAN_WT=flutter_repsync_live`, in a new worktree on branch `feat/live-session` cut from `audio/sequencer`. It is launched with `run_in_background`, never with nohup.

Small changes to the runner:
- **R1:** a per-task `pi_model` field passed as `PI_MODEL`, plus a `--compare` mode. Compare mode runs the same task on ornith and flint in turn, rolling back between them, and logs both to the ledger with secs, verdict and diff. Only the winner is committed.
- **R2:** a per-task wall timeout of 600 s. A timeout is logged as `verdict:"stuck"` and moves on to the fallback executor.
- **R3:** `scripts/plan_status.sh` takes the plan dir as an argument. It shows the runner alive or dead, a done/stuck/pending count from the ledger, the last 5 ledger lines, and the last commits. The user can run it at any time.

Rules from memory:
- One file per task, with an allowlist guard and `must_contain`.
- Verify must see a real diff.
- Untracked tooling is backed up first, because pi runs clobber files.
- `git status` is checked after each batch.

Executors:
- **pi on Studio:** `studio/ollama/ornith-1.5:35b` vs flint.
  - "flint1.1nrw" is not in `~/.pi/agent/models.json`. Task T00 queries Studio's `/v1/models`, adds the exact id and smoke-tests it.
- **codex:**
  - `gpt-6-luna` for mechanical work;
  - "terra" for logic. Its exact id is confirmed in T00 with `codex exec -m <id> "reply ok"`.
  - The codex fallback uses luna unless the task says terra.
- **Claude:** Haiku/Sonnet subagents only for review and the PNG/design checks. Opus (me) does the architecture, this plan and the final verification.

## Tasks (each under 10 min on a local model)
| ID | Exec | File(s) | What |
|---|---|---|---|
| T00 | me | – | Worktree; back up untracked files; confirm flint and terra model ids; R1–R3 runner changes plus a test for `--compare` |
| D1–D5 | codex luna | `design/figcraft/specs/live_*.json` | One spec per frame (Dark and Light in one task when the spec has `_light`) |
| D6 | me | – | `build.py check/dryrun/screen` and PNGs → **user approval gate** |
| L01 | pi compare | `lib/models/live_session.dart` | `LiveSession` + `LiveTransport` with toJson/fromJson |
| L02 | pi compare | `test/models/live_session_test.dart` | JSON round-trip test |
| L03 | pi compare | `lib/utils/live_clock.dart` | Pure `barAt(transport, nowServerMs)` → (bar, beat, phase) |
| L04 | pi compare | `test/utils/live_clock_test.dart` | Wrap, tempo change, and queued switch on the boundary |
| L05 | pi compare | `lib/utils/clock_offset.dart` | `pickOffset(samples)` keeps the smallest round trip |
| L06 | pi compare | `test/utils/clock_offset_test.dart` | Test for L05 |
| F01 | codex luna | `functions/src/time.js` + `functions/index.js` | `serverTime` callable |
| F02 | codex luna | `functions/test/time.test.js` | Test for F01 |
| R01 | codex terra | `firestore.rules` | `liveSessions` rule |
| R02 | codex terra | `test/rules/live_sessions.test.js` (path follows existing rules tests) | get allowed, list denied, unauthenticated denied, non-host write denied, demo denied |
| L07 | codex luna | `lib/repositories/live_session_repository.dart` | create / updateTransport (`update()` only) / end / watch |
| L08 | codex luna | `lib/providers/data/data_providers.dart` | `liveSessionProvider` family |
| L09 | codex terra | `lib/services/server_clock.dart` | Calls `serverTime` 3 times, uses `pickOffset`, caches the result |
| L10 | codex terra | `lib/providers/live_session_providers.dart` | `LiveHostController`: listens to the transport and metronome and publishes; the anchor maps the `Transport` clock to wall clock minus the latency offset |
| L11 | codex terra | `test/providers/live_host_controller_test.dart` | Fake repo; checks one write per change and none per beat |
| U01 | pi compare | `lib/widgets/pulse_dot.dart` + `concert_mode_screen.dart` | Move `_PulseDot` out of concert mode into a shared widget |
| U02 | codex luna | `lib/widgets/live/live_section_strip.dart` | Strip from the spans, current section lit (from spec D1) |
| U03 | codex terra | `lib/screens/live/live_follow_screen.dart` | Ticker + L03, strip, `ChordChartView` current and next, pulse dot, waiting/ended states |
| U04 | codex luna | router file | `/live` route with query-param id and cold-start auth wait |
| U05 | codex luna | `lib/widgets/practice/launchpad_view.dart` | Go live / LIVE badge / End, share sheet |
| U06 | codex terra | `lib/providers/data/metronome_provider.dart` | Follower click `startAt(serverMs)`; if the start can't be scheduled precisely, delay it, with a `shortcut:` comment |
| U07 | codex luna | `test/screens/live_follow_screen_test.dart` | Widget test: waiting → playing → section change → ended |

`after` dependencies:
- L02 depends on L01, L04 on L03, L06 on L05.
- L07 depends on L01, and L08 on L07.
- L10 depends on L03, L07 and L09.
- U03 depends on U01, U02, L03 and L08.
- U04 depends on U03.
- U05 depends on L10.
- U06 depends on L09.

Expected outcome of the model comparison: 7 pi-compare tasks produce a table (task, ornith secs/verdict, flint secs/verdict). I'll summarise it in `docs/plans/live-session/MODEL_COMPARE.md`.

## Verification
- Each task: targeted `dart analyze` / test plus `make design-guard`, the allowlist guard, and a real diff.
- After each batch: full `flutter test` with pipefail, and `git status` showing no stray files.
- Before merge:
  - `flutter build apk` and `flutter build web`;
  - rules tests in the emulator (JDK 21+) and the functions tests;
  - deploy the rules and `serverTime` before the client.
- Device test: host on the P30, followers on web and the iPad. Start, change tempo and queue pads; the follower must switch on the boundary. Film both screens and measure blink skew; the target is under 80 ms.
- Design: `surfaces.py` shows the 5 frames linked to their code; a P30 capture of `/live` is compared with the D1 PNG.

## Out of scope (slice 2+)
Setlist/event orchestration (jam guests through the event share link), backing audio on followers, presence ("who's following"), host handoff.
