# Master handoff 2026-12-13: everything done, planned and in progress

Written for the next agent, who starts with no memory of earlier sessions. The owner is moving to a
different Claude account, so this repo is the only shared record. Read this file first, then the
newer dated notes in `docs/handoff/`. Every thread adds its own dated note there.

State at writing (2026-12-13, evening): `second01` is at the merge of PR 286, release
**0.41.0+2387** is tagged and on GitHub Releases, and four PRs are open (see "Open pull requests").

## 1. Ground rules

- **Branches.** `second01` is the real main. Releases are cut from it. `main` is only a backup.
  Open PRs against `second01`.
- **Repo rules.** `AGENTS.md` applies to every agent and every task: design tokens only, reuse
  `lib/widgets/`, stable layout S1-S5, the FigCraft spec is the contract, never edit gate files,
  never weaken a test, public repo (no personal names, emails, local home paths, screenshots,
  secrets). Refer to the person as "the owner" in anything committed.
- **Security details stay out of the repo.** The full audit report with findings is kept
  locally on the owner's Mac, not here. Only fixes and their tests are public.
- **Merging.** The owner allowed agents to merge into `second01` and to run deploys from the Mac.
  In practice agent auto mode blocks a merge unless the owner says OK in the thread for that PR,
  so ask once with a decision card. Docs-only PRs may be merged by the agent.
- **PRs are authored as the owner's account**, so requesting the owner's review fails (422):
  assign the owner instead.

## 2. How the owner wants to work

- Ask all questions up front, **one by one, each with a suggested answer** (a multiple-choice card
  with a recommended option works best).
- **Log everything, with reasons.** Each thread writes a `docs/handoff/<date>-<topic>.md` note with
  what was done, decisions, why, and the state at stop. User-facing changes also go in the
  `CHANGELOG.md` Unreleased block in the same PR.
- Close every problem found before releasing.
- Design changes need the owner's approval. When given, commit with a line
  `Design-Approved: repo owner, <date>` (no names).
- Standing design decisions: Save sits in the bottom bar in portrait and in a top app bar in
  landscape. No in-app CSAT prompt. iOS/iPad release skipped for now.

## 3. Machines and paths

- **Mac** (main machine): repo at `~/Documents/GitHub/flutter_repsync_app`. Only place with the
  release keystore, so signed APK/AAB builds and tag pushes happen there (CI has no keystore,
  and cloud sessions cannot push tags). Remote Control on `~/Documents` works without a prompt.
  The Android test phone is connected to the Mac over USB (adb). Don't drive the phone with scripts
  while the owner is using it. Watch free SSD space before builds.
- **Windows studio PC**: a clone of `second01` under the user profile (`MyHermes\FlowGroove`).
  It shows about 36 files "modified" that are only CRLF noise: never commit them. Never built (no
  `local.properties`). It also runs Unsloth Studio with local LLMs (section 7).
- **Cloud sessions**: work in the cloud clone; the owner often can't approve device folder prompts
  from the phone.

## 4. Cloud testing gotchas

- Flutter SDK: download from `storage.googleapis.com` (pubspec needs Dart ^3.14).
- `scripts/ftest.sh` uses macOS `mktemp` and fails on Linux: run `flutter test <files>` directly.
- Never run `dart format lib/`. The repo is not fully formatted; format only touched files whose
  baseline is already formatted (not `login_screen`, `app_router`, `performance_sheet_screen`,
  `main_shell`).
- FigCraft specs anchor dialogs by source line (±3) through `design/surfaces.py`. Adding lines above
  an anchored dialog unlinks its spec, so add new code below anchors (or at file end), then
  regenerate `design/surfaces.json`. `surfaces.json` conflicts between PRs are normal: regenerate
  after merging.
- `diff_lint` flags raw values in re-indented old lines: avoid wrapping existing widget trees.
- Icon-only buttons: use Material `IconButton` with a `tooltip:`; a new wrapper widget becomes an
  unlinked reused component. `RouteLoadError` must stay used fewer than 3 times in `lib/screens`.
- Approved layout change workflow: update `design/figcraft/specs/*.json` (keep each file's JSON
  formatting), `build.py check`, render with
  `RENDER_OUT=design/render flutter test test/design_render/render_test.dart`, run
  `python3 design/figcraft/parity_check.py`, commit with the Design-Approved line. A new sheet or
  dialog also needs an opener in `test/design_render/openers.dart` and a key in
  `design/render_keys.txt`.
- Functions/rules tests: `npm i -g firebase-tools` plus Java; the emulator works in the cloud.
- Kotlin: the cloud has no Android SDK (dl.google.com blocked). Type-check and unit-test with
  kotlinc 2.1 (GitHub releases) + JUnit/hamcrest + the Robolectric android-all 14 jar (Maven
  Central) + the flutter_embedding jar. Run JUnit from `android/app` (BackingMixerTest reads
  `../../test/fixtures`).
- CI job `firebase-emulator-checks` builds a real Android APK and often fails with "Failed to start
  Dart Development Service": re-run the failed jobs.
- Song Map analysis offline: a throwaway flutter test calling `estimateGrid` → `gridOfSong` →
  `analyseStructureRequest` on ffmpeg PCM (22050 Hz mono). Android imports transcode to AAC 128k,
  so round-trip through AAC to match the phone.

## 5. What was done (2026-12-08 to 2026-12-13)

Releases:
- **0.39.0+2385** (2026-12-08): live session for jams. Released and deployed.
- **0.40.0+2386** (2026-12-12, PR 272): jam mode, Live now, shared setlist merge, Crashlytics tied to
  analytics consent, analytics P2-1..4/6, UX audit batch. Published on GitHub from the Mac.
- **0.41.0+2387** (2026-12-13, PR 284): first Google Play build (internal testing), target API 36,
  privacy policy corrected (audio notes and pictures are uploaded), UX audit design items, Song Map
  fixes 285/286. Built, tagged and released from the Mac; AAB signed with the upload key.

Merged PRs into `second01`:

| PR | What |
|---|---|
| 250 | Deploy health check reads config.js from app.flowgroove.app |
| 251 | Event links open the app (/event deep links, #189) |
| 252 | Song Map: stereo playback, click headroom, exact-grid click (#247) |
| 253 | Metronome: live setlist/song sync extracted (#178) |
| 254, 255 | Handoffs: 0.40.0 prep, repo audit |
| 257 | Security: access and secret-exposure holes closed (audit step 1) |
| 258 | Data-loss bugs, audit items 5-11 |
| 259 | Security tests in CI, delete cascades, lyrics budget (audit step 5) |
| 260 | Audio and live session fixes, audit items 12-14 |
| 261 | Open items from the UX audit re-check |
| 263 | Three live jam test roles; live links resume after sign-up |
| 264 | Live now card and Telegram ping for running sessions |
| 265 | Android click keeps bar phase on tempo change (audit finding 18) |
| 266 | Tidy-up: no local paths/emails, README version, CHANGELOG headings (finding 20) |
| 267 | Shared setlists: 3-way merge of running order |
| 268 | Audio notes keep edits when linking a take; share with a band song |
| 269 | July UX audit screenshots moved to branch `archive/uxui-audit-screenshots` |
| 270 | firestore.indexes.json matches the live indexes |
| 271 | Jam mode: go live with no song, pick your part, see who plays what |
| 272 | Release 0.40.0 |
| 273 | google-services 4.4.2 so release builds work |
| 274 | Live jam test roles doc matches 0.40.0 |
| 275 | Save in the shell bar (UX P1-8, P3-12) |
| 276 | Login accepts existing passwords that miss the sign-up rule |
| 277 | Per-gig key/BPM, rehearsal presets, gesture hints (UX P1-4, P1-7, P1-11) |
| 278 | UX P3 polish (P3-3/5/6/8/10/11) |
| 279 | HEART metrics: signals mapped to GA4 events, missing events added, dashboard recipe |
| 281 | Live link kept when signing in from it |
| 282 | Jam started in a band's context shows in Live now |
| 284 | Release 0.41.0+2387 (Play internal testing prep) |
| 285 | Song Map: phrases counted from band entry after a free-time intro |
| 286 | Android click and drums follow a song's own drifting bars |

Issues closed 2026-12-12 (already fixed on `second01`): #247 #178 #189 #231 #179 #237 #238 #243.
The UX audit (`UXUI_audit/`) design items are all done; only P2-5 (GA4 console, owner account)
is left from it.

Detailed notes per topic: `2026-12-12-ux-audit-design-items.md`, `2026-12-12-heart-metrics.md`,
`2026-12-13-play-internal-testing.md`, `2026-12-13-song-map-free-time-intro.md`,
`2026-12-13-android-click-follows-song-bars.md`, and the older 12-08/12-10 notes.

## 6. Open pull requests (state at writing)

| PR | What | State | Next step |
|---|---|---|---|
| 280 | Clumsy-user test bot (`scripts/clumsy_bot/`) + its log `docs/handoff/2026-12-12-clumsy-user-bot.md` | Draft. No app code. The bot's handoff says the owner approved the merge; it was waiting on a permission prompt when work stopped | Confirm the OK, mark ready, merge when CI is green |
| 283 | Live follow: followers see the whole chart when the host has no backing (bot finding 12) | Draft, CI green, mergeable. Same owner OK as 280 | Merge |
| 287 | Song Map: don't put bar 1 on the snare (`_backbeatShift`, assumes 4/4 rock backbeat) | Draft, CI green earlier; needs the owner's OK | Ask the owner, merge, then phone check |
| 288 | Docs: Play internal testing status after the 0.41.0 build | Docs only | Merged together with this note |

## 7. What was planned and not done

Product / code:
- **Song Map naming**: too many sections (Summer of '69 had 17, 13 after PR 287), generic
  "Part X"/"Bridge 1-5" names, identical part names side by side ("Outro a" ×5), 2-bar parts inside
  4-bar runs. AAC import makes small files larger.
- **Bot findings still open** (from `2026-12-12-clumsy-user-bot.md` on PR 280): 4 (jam start has
  little explanation), 5 (share link only behind an unlabeled QR icon), 6 (notification prompt on
  first Play in live), 7 (login from a live link doesn't mention the session), 8 (no show-password
  toggle, stale errors, email not carried to sign-up), 9 (web keyboard hides buttons, no scroll),
  10 and 14 (bar counter shows the host's bar for a new follower), 11 (truncated Rehearsals title),
  13 (unverified: second live tab shows login, sign-in spins; check by hand).
- **Analytics follow-up**: legacy direct events (`song_added`, `band_created`, drum events) still send
  bools or user text; `firebase_analytics` drops bool params. Convert them like `_log` (1/0).
- **Live section positions without backing**: guessing from `Section.duration` waits on deciding its
  unit (see `audio_region.dart`).
- GitHub issues still open: #151 (iOS metronome starvation, needs an iOS device), #77 (remote MCP
  connector with OAuth, needs an OAuth provider account), #180 (event participants epic: all phases
  closed, only real-data walks left), #177 (graph-audit tracking), Play #42/#48/#49/#50 (close as the
  Play steps below get done).
- Vault plan items from 2026-12-11: 1 metronome help to wiki (done in 0.39), 2 live jam test roles
  (done, PR 263), 3 jam mode (done, PR 271), 4 shared setlists (done, PR 267), 5 audio notes (done,
  PR 268), 6 UX audit re-check (done).

Test bot:
- The bot runs on the Mac with the local `claude` CLI and two Android emulators. Next: merge PR 280,
  then move the model to the studio PC's local models with `--backend openai` and compare. Using the
  real test phone was skipped for now.
- Tester guides per role (Organizer, Drummer, Newcomer, Outsider, plus a combined PDF) were written
  as notes in the owner's notes vault; the PDFs are outside the repo.

Local models on the studio PC:
- Unsloth Studio exposes an OpenAI-compatible API on the PC (port 8888, `/v1`). Two 35B MoE
  (3B active) models are compared for coding: Qwen4-35B-A3B and Ornith-1.5-35B-A3B. Plan: 100 points
  (Aider Polyglot 35, LiveCodeBench 25, FlowGroove tasks 25, agentic 15 optional). Paused: the PC was
  offline from 2026-12-12 and the owner planned to reboot it on Monday 2026-12-14. Partial
  LiveCodeBench results are in the owner's vault. PC GPU/RAM still unknown.

HEART / GA4 (P2-5, owner's Google account, see `docs/plans/heart/HEART_METRICS.md`):
- Set GA4 data retention to 14 months; register the custom dimensions and metrics listed there;
  mark the 5 key events; link BigQuery; build the GA4 Explorations (funnels, cohorts) and the weekly
  Looker Studio report. None done as of 2026-12-13. `band_id` stays BigQuery-only (not a custom
  dimension).

## 8. Owner to-dos (cannot be done by an agent)

Google Play (details in `2026-12-13-play-internal-testing.md`, answers in `playstore/`):
1. Internal testing ▸ Testers: create the email list.
2. Upload the 0.41.0+2387 AAB (copy kept on the Mac), Google-managed app signing, notes from
   CHANGELOG 0.41.0; publish and share the opt-in link.
3. App content forms from `playstore/PLAY_APP_CONTENT.md` (audience 16-17 + 18+, advertising ID
   Yes/Analytics, no ads) and the store listing from `playstore/LISTING.md`.
4. Redeploy the website so `flowgroove.app/privacy/` shows the corrected policy, then enter that URL.
5. Capture 6-8 phone screenshots (list in `playstore/LISTING.md`).
6. After the first upload: copy the **App signing key SHA-256** (App integrity ▸ App signing) into
   `site/static/.well-known/assetlinks.json` next to the two existing fingerprints, and redeploy the
   site. Without it Play-installed apps don't open flowgroove.app links.
- Risk for production review only: `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` is Play-restricted.
  Reviewers need a normal account (demo account is read-only); credentials only in the Console.

Security:
- Rotate the Telegram bot token (reason in the private audit report on the Mac). Deferred by the
  owner on 2026-12-11, still owed.

Deploys from the Mac (confirm which already ran; not all are recorded):
- `make deploy-functions` (delete-cascade trigger from PR 259, `getMyLiveSessions` and the Telegram
  ping from PR 264).
- `firebase deploy --only firestore:rules` (jam players subcollection, PR 271) and
  `firestore:indexes` (eventPublication.bandId collection-group index, PR 264).
- Web app (`make deploy-app-hosting`) and site (`make deploy-hugo`) for 0.41.0 and the privacy page.
- A non-interactive functions deploy needs a temporary functions env file with the Telegram and
  admin variables; delete it afterwards.

Phone checks (no build with PRs 285-287 installed yet):
- Re-run **Analyze song** on the three rehearsal test songs ("Are You Gonna Go My Way",
  "You Give Love a Bad Name" with Keep not Stretch, "Summer of '69") and check that bar 1 is on the
  kick; listen to Click & drums following the drift.
- Tempo drag mid-bar and tempo ramps on Android (PR 265); data-loss fixes (PR 258); audio and live
  fixes (PR 260); review the UX audit renders.
- The band's existing song "Give In to Me" (stored at double tempo 174; the recording is 87 BPM,
  E minor) is not yet in the band's rehearsal setlist dated 2026-10-11. Use that existing setlist,
  don't create a new one. Needs the phone; the owner hasn't said who adds it.

## 9. First steps for the next agent

1. Read `AGENTS.md`, this file and any newer `docs/handoff/` notes.
2. Ask the owner (one by one, with suggested answers) about merging 280, 283 and 287, and which
   deploys and Play steps are already done.
3. After the Play upload, add the app-signing fingerprint to `assetlinks.json` in a PR.
4. Then pick from section 7, starting with the open bot findings and Song Map naming.
