# Handoff 2026-12-12: clumsy-user test bot

## What was built and why

`scripts/clumsy_bot/` is the "clumsy user" from the live-jam roles doc: an LLM drives
the app on Android emulators as each tester role, makes the listed mistakes on purpose,
and writes down bugs and UX snags. It replaces hand-walking the four roles before a
release. See `scripts/clumsy_bot/README.md` for setup and commands.

- `bot.py`: one role per run. Each step takes a screenshot and the accessibility nodes
  (adb `uiautomator`), asks the model for one JSON action (tap, type, clear, back,
  scroll, wait, open the role's link, done) plus findings, and does it with adb.
- `roles.py`: the four roles and their mistakes, taken from
  `docs/testing/live-jam-test-roles.md`.
- `run_all.py`: reseeds the emulator, runs the organizer on one emulator until the
  session is live, then the drummer (app), outsider and newcomer (link in Chrome) on
  the second emulator.

## Decisions (the owner's answers, 2026-12-12)

| Question | Choice | Why |
|---|---|---|
| Model access | local `claude` CLI, `sonnet` | no API key on the Mac; uses the subscription |
| Swappable model | `--backend openai` | the studio PC's local vision models speak the OpenAI API |
| Steps per role | 40 | about 10 to 15 minutes and $2 to $3 of model use per role |
| Devices | two emulators | organizer and a follower must be online at once; the P30 is skipped for now |
| Newcomer way in | web link in emulator Chrome | the Android app links cover only `/join` and `/event`, not `/#/live` |
| Code | this repo, PR into second01 | |
| Findings | vault report + roles doc | |

Safety: the bot only drives a build that logs "Using Firebase emulators", only opens
the role's own local link, and the seed script refuses to run without emulator hosts.
Screenshots and run logs stay in `scripts/clumsy_bot/runs/` (not committed).

## Setup problems solved on the way

- Firebase emulators need Java 21+ (`JAVA_HOME=/opt/homebrew/opt/openjdk@21`) and
  `functions/node_modules` (`npm ci` in `functions/`), or the callables do not load.
- Flutter web draws a blank page in emulator Chrome with WebGL on. Chrome flags
  `--disable-webgl --disable-webgl2` force the CPU renderer.
- `http://10.0.2.2:8765` is not a secure origin, so browser storage misbehaves there;
  the flag `--unsafely-treat-insecure-origin-as-secure=http://10.0.2.2:8765` fixes it.
- Flutter web text fields are not EditText nodes, and `adb input text` appends, so the
  bot got a `clear` action (Ctrl+A, Delete).

## Runs

1. First run: every role stuck on the login screen. The bot found finding 1 below.
2. After the fix (PR 276): organizer reached the goal in 17 steps; drummer could not
   find the session (38 steps); outsider and newcomer hit the setup problems above.
3. Rerun of outsider and newcomer: newcomer signed up and landed on the live session
   (37 steps). Outsider signed in and lost the link; confirmed by hand (finding 2).

Model use: about $16 for the first runs and about $12 for the reruns, at list price, on the subscription.

## Findings

Confirmed:

1. **Fixed in PR 276.** Login applied the sign-up strength rule (uppercase, lowercase,
   digit). Sign-up only needs 6 characters, so such accounts, and every seeded test
   account (`jam-test-1234`), could not sign in.
2. **Fixed in PR 281.** Email sign-in from a live link lands on Home and the link is lost
   (web, outsider). Likely cause: on the auth change the router redirects `/login` to
   `/main/home` (`app_router.dart`, "Logged in and on auth pages"), which unmounts
   `LoginScreen` while `_afterLoginSuccess` is still awaiting analytics, and its
   `if (!mounted) return` drops the pending live session. Sign-up reached the session
   in this run, but it has the same shape and may race too.
3. **Fixed in PR 282.** A jam the organizer starts from the band's setlist screen
   (song unloaded first) has no `bandId`, so band members get no "Live now" card. The
   drummer searched Home, Bands, Setlists and Rehearsals for 38 steps.

Reported by the bot, worth a look:

4. "Go live" with no song starts a jam with little explanation of what followers see.
5. After closing the share sheet the link is only behind an unlabeled QR icon by LIVE.
6. The notification permission prompt pops up on the first Play in a live session.
7. The login page reached from a live link says "Sign in to manage your band" and does
   not mention the session waiting for you.
8. Password fields have no show-password toggle; "Incorrect password" stays up while
   retyping; "No account found" does not point to Sign Up; the email typed on Sign In
   is not carried to Create Account.
9. On web the keyboard hides Sign In and Confirm Password and the page does not scroll.
10. The jam follow screen shows the bar counter as "1659 : 2" for a newly joined follower.
11. The Rehearsals title "Live Jam Test Band Re…" is cut off.

Not app problems (test setup): blank web page with WebGL, the Google button in
Portuguese and its `origin_mismatch` on `10.0.2.2`, Chrome autofill offering another
test account, the red emulator banner covering the bottom buttons.

Unverified: "Passwords do not match" staying after the fix (newcomer step 35) may be
the bot appending text rather than the app.

## Follow-up (2026-12-13): fixes and reruns

The owner asked for every problem found to be closed, so findings 2 and 3 were fixed
and the roles rerun on a local build with PRs 276, 281 and 282 merged together.

- PR 281 (finding 2): login and register now hold the router's "signed in on an auth
  page" redirect (`authScreenNavigating`) until they have navigated themselves.
  Rerun: the outsider signed in from the link and landed on the live view.
- PR 282 (finding 3): clearing the loaded song keeps the metronome's band, and Go live
  tags a jam with it. The organizer rerun then found a second way the session stayed
  hidden: going live from the plain metronome first and loading the band's setlist
  after. The host now tags the session with the band the first time it publishes a
  band song. Rerun: the session doc had `bandId: live-jam-band`, and the drummer found
  "Join live: Live now · Jam In C" on Home, joined, left by mistake and got back in.
- Harness: reseeding while the functions emulator runs deleted the band again.
  The seed deletes the old band, and `onBandDeleted` then wipes the one just recreated.
  `run_all.py` now waits, checks the band and seeds a second time if it is gone.
  The Chrome flags file on the follower emulator can vanish after a cold boot; write
  it again at setup.

New findings from the reruns:

12. **Fix in PR 283.** Followers see the "Current section" and "Next section" cards empty
    although the host has "Jam In C" (4 sections) loaded; only the beat counter moves.
    The published song has `sections` but empty `spans`, which the follow screen
    seems to need. Seen in three runs (drummer and outsider).
13. **Unverified.** On web, opening the live link a second time in a new tab while
    signed in showed the login page, and the next sign-in kept spinning.
14. The bar counter starts at the host's bar ("296 : 1") for someone who just joined.

## State at stop (2026-12-13)

- Merged into second01: PR 276 (login password rule), PR 281 (live link kept through
  sign-in), PR 282 (jams tagged with the band, "Live now").
- Open, all checks green, owner approved the merge: PR 283 (finding 12) and this PR
  (the bot and these notes). The merge was waiting on a permission prompt when work
  stopped.
- Emulators, Firebase emulators and the local web server are stopped. Nothing runs.

## Next

- Merge PR 283 and this PR.
- Check finding 13 by hand on a real browser.
- Move the model to the studio PC with `--backend openai` and compare.
