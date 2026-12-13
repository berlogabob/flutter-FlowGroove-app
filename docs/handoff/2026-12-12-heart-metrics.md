# Handoff 2026-12-12: HEART metrics mapped, missing signals added, dashboard recipe written

State: branch `claude/project-thread-cj1pbl` off second01 (after 0.40.0, PR #277). One PR with the code and the docs.
The full Goals-Signals-Metrics table and the dashboard recipe: `docs/plans/heart/HEART_METRICS.md`.

## Why

HEART was set up in the July audit (`UXUI_audit/AUDIT.md`, "HEART framework analysis") and instrumented in PR #106,
then cleaned up in 0.40.0 (audit 2026-08-18 P2-1…P2-4, P2-6). What was missing: (1) a table that ties each HEART
goal to the event names that actually fire, (2) the GA4 console work and a dashboard (P2-5), and (3) a few signals
needed to compute the metrics the audit asked for.

## What was checked

- Every `AnalyticsService.log*` call site in `lib/` (all HEART events have a live caller; no dead ones left).
- Which metric in the July audit's HEART section each event can serve; gaps listed below.
- Parameter types against the firebase_analytics plugin.

## Code changes and the reason for each

| Change | Reason |
|---|---|
| `_log` sends bool parameters as `1`/`0` | GA4 accepts only text and numbers. The plugin asserts on a bool, `_log` caught it, so every event with a flag (`setlist_saved`, `consent_changed`, `concert_mode_started`, `setlist_performed`, `gig_override_set`) was silently dropped in debug builds and DebugView; in release the bool is not a valid GA4 value either. Found by the new unit test. |
| New `song_search` event, once when the song search box goes from empty to non-empty (no query text) | `search_song_open` had no denominator, so "search success rate" (T) could not be computed. |
| `availability_voted` now carries `band_id` | Retention metric "bands with 2+ members active in the same week" needs to group votes by band. |
| `setlist_saved` carries `band_id` for band setlists | Same metric, and "band setlist saved by a second member" (shared-setlist collaboration). |
| `band_joined` sends `band_id` + `source` (`link`/`code`) only, through the consent-checked `_log` | It used to send the invite code and the band name. An invite code is a join credential and should not sit in analytics; a band name is user text. `source` splits invite-link joins from typed-code joins for the adoption funnel. |
| ARCHITECTURE.md analytics section | Named a `join_completed` event that never existed (it is `band_joined`); now points to the HEART doc. |

Tests: `test/services/analytics_service_test.dart` (new transport tests for each change, consent-off and SDK-failure
cases for the new events), plus the existing tests of the touched screens. `make design-guard` passes;
`design/surfaces.json` regenerated (one dialog anchor moved by one line).

## Decisions

- **No in-app satisfaction prompt.** It is new UI (needs design approval) and the July audit deferred it. Happiness
  uses support contacts, analytics opt-outs, Play rating and Android vitals for now.
- **`band_id` is not registered as a GA4 custom dimension.** Too many values; GA4 would lump them into "(other)".
  Band-level numbers come from the BigQuery export.
- **Funnels and retention live in GA4 Explorations**, weekly overview in Looker Studio: the Looker Studio GA4
  connector cannot draw funnels or cohorts.
- **Left alone (not HEART events, noted for later):** older direct events still send booleans and user text:
  `song_added` (title, artist, bool flags), `band_created` (band name), the drum events (bool `sync_with_click`).
  They bypass `_log` and are gated only at SDK level. Worth routing through `_log` and stripping names in a later PR.
- Crash-free rate needs Crashlytics (audit P0-11, new package): not added; use Play Console vitals.

## Open: owner tasks (need the Google account)

1. GA4: data retention → 14 months (do first, not retroactive).
2. GA4: register the custom dimensions and metrics listed in the HEART doc, step 1.2–1.3.
3. GA4: mark the five key events (after each has fired once from the new build).
4. Firebase: link BigQuery export (daily).
5. Build the four Explorations and the Looker Studio report following the HEART doc.
6. Verify in DebugView with a debug build of this branch.

## Next for agents

- After merge and a release, update `UXUI_audit/2026-08-18/fix_plan.csv` P2-5 to done once the owner reports the
  dashboard links live.
- Optional follow-up PR: route legacy events through `_log`, drop band names / song titles from analytics.
