# Live session: handoff (2026-12-06)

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
- **Board:** #237 (slice 1) is in Needs Check, waiting for the user to mark it Done. #238 (slice 2) is in Todo.
- **Slice 2** (setlist mode, join from the event link): plan in `SLICE2.md`.
  - 9 tasks.
  - 2 design frames, which need approval before any UI code.
  - 3 questions with defaults: followers see the next song only; End clears the event's live link; the click stops when the song changes.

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
