# Live session: handoff (2026-12-08)

## Shipped
Slice 1 in **0.38.0+2384** (2026-12-05).
- GitHub release with APK and AAB, signed with the same key as 0.37.1.
- app.flowgroove.app deployed.
- Firestore rules, `serverTime` callable and 24 h TTL on `liveSessions` are live in prod.
- PRs: #232 Add MIDI fix, #233 feature, #234 plan, #235 release, #236 changelog, wiki and history.

## Verified on devices
P30 Chrome as host; A24 Chrome and Mac Chrome as followers, signed in as demo.
- Go live, share sheet and QR.
- Follower waiting, playing and ended states.
- Start bar, loop wrap, pad switch on the bar boundary, section strip, current and next chords.

## Not verified
- Follower click audio. The click is optional and off by default.
- Blink skew measured on video.
- Native Android host. Both phones run the Obtainium release, and a debug build can't be installed over it without uninstalling.

## Open
- **Wiki on flowgroove.app:** needs a Hugo deploy (`make deploy-hugo`, via fedora because FTP hangs from the Mac). The user runs it.
- **Board:** #237 (slice 1) and #238 (slice 2) are in Needs Check, waiting for the user to mark them Done.
- **Slice 2** merged into second01 as #241 (2026-12-08), released in 0.39.0. `setEventLive` and `getEventView` are deployed to prod. The P30 device test passed.
  - Q3 changed from the plan: the host keeps playing across next/previous, so the follower click keeps following.
  - UX gaps: no next-song control on the launchpad (only Concert Mode); a song with no MIDI backing hides the launchpad, so LIVE/End disappear. Tracked in #243 (done 2026-12-08: PR #248, released in 0.39.0+2385).
  - Event link: the `setEventLive` callable writes the server-only `eventPublication/live`; `getEventView` returns `liveSessionId` only while the session is live.
  - Deploy note: a non-interactive `firebase deploy --only functions` needs the Telegram params; use a temporary `functions/.env.repsync-app-8685c` and delete it afterwards.
- **Next release** (0.39.0) carries slice 2, the metronome cleanup (#240) and the FigCraft sync system. Cut it from second01 via a release/0.39.0 PR.

## Where things are
- Code:
  - `lib/models/live_session.dart`
  - `lib/utils/live_clock.dart`
  - `lib/providers/live_session_providers.dart` (host controller)
  - `lib/screens/live/live_follow_screen.dart`
  - `lib/widgets/live/live_share_sheet.dart`
  - `lib/widgets/practice/launchpad_view.dart` (`_LiveBar`)
- Backend: `functions/src/time.js`, and the `liveSessions` match in `firestore.rules`.
- History of the run: `ledger.jsonl`, `ISSUES.md` (I1–I35), `MODEL_COMPARE.md`, `QUESTIONS.md`.
