# Handoff 2026-12-08: live session slice 2 merged, not released
State: 0.38.0+2384 is the latest release. Slice 2 is merged into second01 (#241). `setEventLive` and `getEventView` are deployed to prod. The app with slice 2 is not built or deployed anywhere.

## Open, in order
1. Merge PR #244 (these docs).
2. Mark #238 Done on board #8 if you agree. #237 is also waiting in Needs Check.
3. #243: launchpad host controls (next/prev song; End is hidden on songs without MIDI backing).
4. Release 0.39.0 from second01 via a release/0.39.0 PR. Then deploy web (make deploy-app-hosting) and the Hugo wiki.

## Decisions this session
- The host keeps playing across song changes, so the follower click keeps following (plan Q3 changed).
- The event's live link lives in the server-only `eventPublication/live`, written by the `setEventLive` callable.
- Personal events link with the host's uid as owner.
- The design was approved from Flutter render screenshots, because the FigCraft build failed (another session's area).

## Gotchas (only new ones)
- `firebase deploy` failed on the global `path-to-regexp` override in functions/package.json; it is removed.
- A non-interactive functions deploy needs TELEGRAM_BOT_TOKEN, SUPPORT_GROUP_ID and ADMIN_IDS. Use a temporary `functions/.env.repsync-app-8685c` and delete it afterwards.
- Mac Chrome :9222 serves no CDP json. For the P30 use `adb forward tcp:9333 localabstract:chrome_devtools_remote`.

Left running: the FigCraft app (port 47321), owned by the other session.
