# Handoff 2026-12-12: remaining UX audit design items built and merged

State: second01 has the Save placement (#275) and the per-gig / rehearsal / hint work (#277). The P3 polish is PR #278 (merged once CI is green). All items below come from `UXUI_audit/2026-08-18/` (AUDIT_2026-08-18.md, fix_plan.csv) and were still open in `UXUI_audit/2026-12-11-recheck.md`. No release was cut; the CHANGELOG "Unreleased" block lists the user-facing changes.

## Owner decisions (2026-12-12 evening)
- Save button (P1-8, P3-12): in portrait Save goes into the bottom shell bar; in landscape the bar is a side rail, so Save goes into a top app bar. "Save must never be hidden."
- Build every remaining audit design item (P1-4, P1-7, P1-11, P3-3, P3-5, P3-6, P3-8, P3-10, P3-11) without further questions, merge into second01 when CI is green, and review the renders afterwards.
- Follow the design system strictly: tokens only, existing components, FigCraft specs updated with `Design-Approved: repo owner, 2026-12-12`, parity and ratchet green.
- Also merged: #273 (google-services 4.4.0 → 4.4.2) and #274 (live jam test roles doc matches 0.40.0).

## What was done, and why
| Item | PR | What | Why this way |
| --- | --- | --- | --- |
| P1-8, P3-12 Save | #275 | `StandardScreenScaffold.primaryAction` publishes Save to the shell via `MenuScopeData.primaryAction`; portrait shows it in the bar, landscape adds `RailTitleBar` above the content. Outside the shell the pinned `PrimaryActionBar` stays. | One bar instead of two stacked bars in portrait; the landscape rail has no room, so a top bar keeps Save visible. Tree shape stays fixed so the navigator never remounts. |
| P1-4 per-gig key/BPM | #277 | `SetlistItem.keyOverride/bpmOverride`, `GigOverride.applyGigOverride`, sheet "Key & BPM for this gig" (reuses `KeyBpmRow`), info dot in a reserved slot on every row, metronome queue applies it. | The song document stays the band's truth; a gig value lives on the setlist entry. The reserved slot keeps rows from shifting (stable layout S1–S5). |
| P1-7 rehearsal presets | #277 | "Same as last time" card copies the latest rehearsal; slots move by whole weeks to the next future date; all members default to Required. | Most bands rehearse on a fixed weekly slot; re-entering it every week was the audit's top friction. |
| P1-11 hidden gestures | #277 | Setlist editor hint text; "Add to band…" shown to non-editors with an explanation snackbar. | Swipe and long-press had no visible affordance. |
| P3-3 labels | #278 | Tooltips on 23 icon-only IconButtons; transport bar buttons get semantic labels. | The design system's icon-button component is Material `IconButton`, so labels go on it rather than into a new wrapper widget (a wrapper would be an unlinked reused component). |
| P3-5 keyboard | #278 | `MetronomeKeyboardShortcuts` (Focus with onKeyEvent) on metronome and Concert Mode; click cursors; Enter on Forgot password. | A Focus handler runs before the app-wide Space/arrow shortcuts and leaves text fields alone; a global keyboard handler could not stop arrow focus traversal. |
| P3-6 dialogs | #278 | Eight yes/no AlertDialogs use `ConfirmationDialog`; `design/surfaces.py` prefers an anchored spec over a name match. | Their specs already asked for the shared icon + Danger button. Left alone: dialogs with fields or 3+ actions, delete-account (its progress dialog shares the inventory entry), the drum editor's discard prompt. |
| P3-8 light theme | #278 | Dialog theme sets title/content colours from the palette. | A light render of all 134 frames showed white dialog titles on the light surface; the painters named in the audit already used theme colours. |
| P3-10 onboarding | #278 | `FirstRunHint` (one tip at a time, remembered in SharedPreferences) on Home and Songs; "Help for this screen" in More on phones opens the wiki page in a sheet (`WikiPanel(path:)`). | Phones had no help at all; the desktop wiki panel already had the content. |
| P3-11 batch | #278 | Songs ⋮ → Select songs; `UnifiedItemList.selectedIds`; `SongSelectionBar` with Add to band (reuses the band picker sheet), Add tags, Delete with Undo. | Batch operations were one-by-one only (audit D-4). |

## Checks
- Each PR: `make design-guard` green, ratchet unchanged, render test (only `lab_recording_sheet` fails in the cloud container, as on second01), parity 0 locked frames failing, tests of the touched areas green, CI green.
- New unlocked parity frames: `gig_override_sheet` (order 0.78, existing KeyBpmRow label wrap) and `help_sheet` ("weak": few stable labels). Locking needs the owner (parity_lock.txt is a gate file).
- Before/after renders: the "FlowGroove UX audit renders" page shared in the project thread.

## Open / for the owner
- Review the renders; say which layouts to change.
- Device checks: portrait/landscape Save on a phone and tablet; gig override in Perform; keyboard shortcuts on web/desktop; Help sheet on a phone.
- Guests on a shared event see the song's own key/BPM, not the gig value (the server event view does not carry overrides).
- Still open from the audit: P2-5 (GA4 console setup, owner account).
