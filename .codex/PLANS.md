# PLANS

> **Historical (April 2026).** Kept as a record; it does not describe the current
> code, branch or plan. The current rules are in the root `AGENTS.md`.

## Active plan — 2026-10-23

`docs/plans/systemic-ux/PLAN.md` is the current execution contract;
`docs/plans/systemic-ux/activity.json` is the single live task/problem registry.
Whole-app UX/UI scope, not Practice-only. All new findings extend this scope.
Ornith 35b / Studio LAN is the primary bounded drafting/implementation worker;
Hermes independently accepts results and updates state/history. No new release
until every open item and final recheck is verified. `make activity-status` shows
current counts; `make release-check` must currently fail closed.

The April roadmap below is preserved as historical context, not the active queue.

## Current Goal

Execute the remediation roadmap for the April 24 audit: security hardening first, then deploy reproducibility, test baseline recovery, architecture cleanup, and CI.

## Mode

- strict sequential
- no subagents by default
- file-based durable memory

## Validation

- web runtime config must stay public-only
- `make deploy-stable` must match the working Hugo `/` + Flutter `/app/` layout
- critical client privileged flows must move off the client path
- metronome BPM behavior must stay normalized to `1-400` (`MetronomeTempoRange`) across runtime and UI controls
- each milestone must include a concrete targeted validation command

## Milestones

| ID | Milestone | Status | Validation |
|---|---|---|---|
| M1 | Prepare the detailed remediation plan and align `.codex` state | complete | plan stored in docs and `.codex/` |
| M2 | Security stage 1: remove secret-bearing web config paths and disable client Telegram privileged API usage | complete | targeted tests and docs confirm public-only client config |
| M3 | Fix canonical FTP backup/upload/rollback paths in `Makefile` | complete | `make -n deploy-stable` shows correct lftp layout |
| M4 | Recover test baseline, provider testability, and CI after security/deploy stabilization | complete | full `flutter test` and GitHub Actions Checks are green; remaining skips are Firebase-emulator integration groups only |
| M5 | Recover Firebase emulator acceptance coverage and reclassify legacy integration tests | complete | fast suite is green, emulator suite has dedicated harness/CI path, and quick-action coverage lives in the screen layer |

## Next Plan Template

For the next real task, replace the goal and use this shape:

| ID | Milestone | Status | Validation |
|---|---|---|---|
| M1 | Define bounded change | pending | command or review step |
| M2 | Implement | pending | tests/analyze/manual check |
| M3 | Update docs/memory/handoff | pending | files updated |
