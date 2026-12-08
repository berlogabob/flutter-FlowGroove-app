# Handoff 2026-12-08: metronome cleanup + FigCraft sync merged; release 0.39.0 waits on collecting all work

State: last release 0.38.0+2384. second01 at b57339ff holds #240 (metronome help text removed, FigCraft ↔ code sync), #242 (design watcher fixes), #241 (live session slice 2). Nothing new is released. setEventLive and getEventView are deployed to prod (other session). The design watcher runs under launchd on this Mac.

## Open, in order
1. Merge PR #244 (live-session handoff docs, other session) once CI is green.
2. Collect any remaining work into second01, then cut ONE release: release/0.39.0 branch + PR into second01. Add the CHANGELOG lines for live session slice 2 then (the Unreleased section only has the metronome line).
3. Web deploy after the release (separate step: make deploy-app-hosting, make deploy-hugo for the metronome wiki page).
4. Board: #238 (slice 2) and #237 (slice 1) are in Needs Check; the user marks Done. #243 tracks the slice 2 UX gaps.

## Decisions this session
- Code is master for layout and text; tokens sync two-way. Gates: pre-commit, CI, launchd watcher on design/flowgroove-screens.figcraft (see design/figcraft/SPEC.md, Sync).
- AGENTS.md rule 4 kept; 18 stale spec labels pruned with Design-Approved: Andre, 2026-12-07.
- No release until all sessions' work is merged into second01.

## Gotchas (only new ones)
- Two sessions shared this checkout; one switched branches mid-commit and a commit landed on the other's branch. Use separate worktrees when another session is active.
- Design watcher: the applet must be re-signed after plutil edits, and design_sync.sh needs the login-shell PATH. Log: ~/Library/Logs/flowgroove-design-sync.log.
- codex-cli 0.174: --full-auto is gone; use -s workspace-write.
