# Handoff 2026-12-10: whole-repo audit done, 20 findings open, 0.40.0 still waiting on device checks

State: 0.39.0+2385 released and deployed. second01 at 54cbb4c2, clean. This session was a read-only audit: no code changed. Baseline at the audit: `flutter analyze` 0 errors and 0 warnings (934 infos), `flutter test` 3,940 passed and 4 skipped, CI green. PRs #251, #252 and #253 are still open and green.

The full report (20 findings with cases and fixes, the dead-code list, the never-done list) is in `audit_reports/2026-12-10-repo-audit.md`. That folder is local only and not in git. Numbers below are the report's finding numbers.

## Open, in order
1. Security findings 1, 2, 3, 4 and 17. Details stay in the local report because this repo is public. Finding 1 comes first and starts with an owner action (rotate a credential) before any code change.
2. Release 0.40.0: steps 1 to 7 of `2026-12-10-release-0-40-prep.md` are unchanged (listening test for #247, phone check for #189, merge #252 → #253 → #251, deploys, remove the `../frs-*` worktrees).
3. Data-loss and wrong-result bugs:
   - 5: Cyrillic titles all normalise to the same key, so imports match as duplicates. `lib/services/matching/song_normalizer.dart:43`, `:65`.
   - 6: Band About "Save" writes the wrong document. `lib/screens/bands/band_about_screen.dart:712`.
   - 7: Setlist swipe-delete has no confirm, and Undo restores without the event kit. `lib/screens/setlists/setlists_list_screen.dart:118-146`, `lib/screens/bands/band_setlists_screen.dart:129-148`, `lib/models/setlist.dart:256`.
   - 8: Song merge deletes break dividers from setlists. `lib/services/song_library_merge_service.dart:64-74`, `:138-148`.
   - 9: Offline edits to linked songs are lost while the app says "queued". `lib/providers/song_form_provider.dart:413-419`.
   - 10: Whole-document saves from a stale copy overwrite a bandmate's edits. `lib/screens/metronome_screen.dart:89-99`, `lib/screens/setlists/create_setlist_screen.dart:456-510`.
   - 11: Saves drop `defaultTuningPresetId` (`lib/providers/song_form_provider.dart:538-581`) and the performer roster (`lib/screens/setlists/create_setlist_screen.dart:430-454`).
4. Audio and live session:
   - 12: Android stop from the notification or a call never reaches Dart. `android/app/src/main/kotlin/com/flowgroove/app/MainActivity.kt:269-270`.
   - 13: Web backing pad is silent after a tab switch or Next song. `lib/providers/metronome_runtime_providers.dart:843-851`.
   - 14: Live session: a dead host stays "live", End removes another host's link, a failed clock sync is cached. `lib/providers/live_session_providers.dart:211-239`, `functions/src/events.js:455-458`, `lib/services/server_clock.dart:23`.
   - 18: Tempo changes glitch the click. `MetronomeEngine.kt:396-410`, `lib/providers/metronome_runtime_providers.dart:805-841`, `lib/providers/data/metronome_provider.dart:104-124`.
5. Gates and cleanup:
   - 15: Rules and functions security tests do not run in CI (`.github/workflows/checks.yml:190-193` runs only `npm run test:mcp`), and `make deploy-rules` has no test gate (`Makefile:540-548`). Changing the workflow needs a task that names the file (AGENTS.md rule 5).
   - 16: Deleting a band, setlist or account leaves orphaned data. `functions/src/bands.js:321-325`, `functions/src/account.js:97-138`, `functions/src/events.js:1120-1127`.
   - 19: One slow lyrics site fails the whole autofill. `functions/src/metadata/resolver.js:275-288`.
   - 20: Rule 9 breaches in tracked files (local home paths, screenshots, a contact email in two source files), README still says 0.14.0, CHANGELOG has five "Unreleased" blocks.
6. Dead code: about 2,100 lines and one dependency (`cupertino_icons`) can go; the list is in the local report. Do not delete DrumKitView, DrumPracticePanel or MidiSongPanel (kept on purpose).
7. Promised but never built: setlist delete confirm, rehearsal delete UI, the "Coming soon" chip in `lib/screens/bands/rehearsals/rehearsal_edit_screen.dart:326`, Storage demo lock, crash telemetry, per-gig tempo override, rate limits.
8. `stash@{0}` (Song Map chips off where there is no backing engine) is not applied. It needs a `Design-Approved` line from the owner.
9. Issues that look done but are still open: #179, #243, #231, #77, #177. The owner closes them.

## Decisions this session
- Security findings are not written into tracked files while the repo is public. They live in `audit_reports/` (excluded locally) and in the agent's private memory.
- Nothing was fixed: the audit was a report only.

## Gotchas
- `InstrumentStrip` was deleted on 2026-11-21 (88730b59). It survives only in the tag `backup/pre-console-2026-10-23`, and that tag is local, not on origin.
- Not checked by the audit: the functions emulator tests, device behaviour, browser behaviour.
