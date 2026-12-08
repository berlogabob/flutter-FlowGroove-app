# Live session: open questions for the user
Work does not wait on these; each lists the default taken.

| # | Question | Default taken | Since |
|---|---|---|---|
| Q1 | Approve the FigCraft frames (live_follow, waiting, host badge, share sheet, tablet; PNGs in design/png/live/ (3 dark drafts so far: follow, waiting, share sheet))? | UI built from the specs as written; restyle later if rejected | 2026-12-05 — ANSWERED: approved ("Designs ok. Work with it") |
| Q2 | Who may follow: keep "any signed-in user with the link", or restrict to band members + event guests? | Any signed-in user with the link (capability doc id, get-only) | ANSWERED: anyone signed in with the link |
| Q3 | Session lifetime: 12 h TTL on expiresAt needs a Firestore TTL policy (console/gcloud). Enable it? | Field written; policy not enabled (needs your go: it is a prod config change) | ANSWERED: 24 h (8e2e7481); TTL policy enabled in prod |
| Q4 | Deploy rules + serverTime callable to prod? | Not deployed; done in the branch and emulator only | ANSWERED: DEPLOYED 2026-12-05 (rules + serverTime, us-central1) |
| Q5 | Merge target: feat/live-session was cut from audio/sequencer (not second01). | Keep it stacked on audio/sequencer | ANSWERED: merge into second01 (main working branch) when ready |

## Slice 2
| # | Question | Answer |
|---|---|---|
| S1 | What followers see of the setlist | The next song only |
| S2 | What End does to the event | Clears the event's live link |
| S3 | Follower click on a song change | Keeps following, because the host keeps playing (changed from "stop") |
| S4 | Design approval | Approved from Flutter render screenshots; the FigCraft build failed on AppBottomBar |
