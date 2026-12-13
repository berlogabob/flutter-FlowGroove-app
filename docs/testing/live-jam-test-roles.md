# Live jam session: three test roles

Three people try the live session ("play along with the host") for the first
time. Each role starts from a different place, so together they cover every
way into the session. Use them for manual test runs, for the role tests in
the repo, and later as the script for a UX test bot that plays a clumsy user.

Names are roles, not people. Accounts exist only in the local Firebase
emulators (see "Running it locally").

| Role | Uses the app? | In the band? | Plays | Account |
|---|---|---|---|---|
| 1. Organizer | yes | yes, admin | keys | `organizer@jam.test` |
| 2. Drummer | yes | yes, member | drums | `drummer@jam.test` |
| 3. Newcomer | no, installs it today | no | any | signs up during the test |
| 3b. Outsider (variant) | yes | no | guitar | `outsider@jam.test` |

Seeded data: band "Live Jam Test Band" (invite code `JAM123`) with the
organizer and the drummer, the song "Jam In C" (4 sections with chords) and
the gig setlist "Jam night".

## Goal for every role

Reach the follow screen (`/live?s=<id>`, spec `live_follow*`) and see the
host's song, the current section and its chords, and the beat. The test
passes when each follower sees the section change within a bar of the host.

## Role 1: Organizer (host)

Signed in, admin of the band, wants to start a jam and bring the others in.

1. Home → Bands → Live Jam Test Band → Setlists → "Jam night"
   (spec `band_setlist_view`). Or open the song "Jam In C" from Songs.
2. "Open in Metronome" (setlist menu) or "Metronome" (song page). The
   metronome screen loads the song (spec `metronome`).
3. Tap "Go live" in the bar above the song controls. With no song loaded it
   starts a jam instead (see "Jam mode"). The share sheet opens (spec `live_share_sheet`) with a
   QR code, the link, "Copy link" and "Share".
4. Share the link with the drummer and the newcomer (messenger, or show the QR).
5. Start the click. With a setlist, step songs with next / previous.
6. "End" stops the session for everyone. The header badge shows LIVE while on
   (spec `live_host_badge`).

Expect: the session starts in under 2 s; the host keeps control after
changing songs; "End" moves followers to "Session ended".

## Role 2: Drummer (existing band member)

Signed in on their own phone, already in the band, does not know where the
session is.

1. Receives the link (or scans the QR on the organizer's phone).
2. The link (`https://app.flowgroove.app/#/live?s=<id>`) opens the follow
   screen in the web app; check too whether the installed app takes it over.
   While the host's click is stopped they see "Waiting for the host to start" (spec
   `live_follow_waiting`).
3. Host starts: the section strip moves with the beat; the setlist position and
   next song show when the host plays a setlist (spec `live_follow_setlist`).
4. "Click" turns the local click on or off; "Leave" goes back.

Expect: no sign-in step (already signed in); the follow screen in one tap
from the link.

Without the link: when the organizer went live from the band setlist, the
drummer sees "Live now · Jam night" at the top of Home, of the band setlist
page and of the confirmed rehearsal that uses it, and gets a Telegram message
with the link if they linked Telegram. One tap on Join opens the follow
screen. Since 0.40.0 a session the organizer started on a single band song
(no setlist) also shows on Home as "Live now · <song title>", as long as the
host is in that band. A jam (no song) is joined only by link.

## Role 3: Newcomer (never used the app)

Gets the link from the organizer in a chat, has no account and maybe no app.

1. Opens the link. It opens the web app in the browser; nothing needs to be
   installed.
2. Not signed in: the app sends them to Login (spec `login`) and remembers the
   session.
3. Taps "Sign Up" → Register (spec `register`): email, password, confirm.
   "Continue with Google" on the login screen is the other way in.
4. After "Create Account" the app opens the live session they came for, not
   Home. (Fixed with these roles: sign-up used to drop the link.)
5. Same follow screen as the drummer. They are not in the band, and do not
   need to be: anyone signed in with the link can follow.

Expect: link → sign-up → follow screen with no extra navigation. The link
alone does not show anything signed out; that is by design (the rules ask for
a signed-in user).

### 3b. Outsider (uses the app, not in the band)

Same as the drummer, but they never see the band's setlists or songs. Checks
that following needs only the link and leaks nothing else.

## Jam mode (no song)

A jam is a live session started with no song loaded: no setlist, no
sections. Everyone gets the tempo and the beat like in rehearsal, picks the
part they play, and sees who plays what (specs `live_follow_jam`,
`live_share_sheet_jam`).

A jam never shows in Live now: followers join it only by the link or QR.

1. Organizer: Metronome with no song loaded → "Go live". The sheet says
   "Jam session"; under the link, "Your part" (Keys) and "Who plays what".
   The part stays on the session doc (`hostRole`).
2. Drummer and newcomer: open the link or scan the QR (there is no Live now
   card for a jam). The follow screen says
   "Jam session · Jam · waiting for the host to start", the beat row with the
   tempo, and the same chips; each taps their part (Drums, Vocals). Their
   part lives in `liveSessions/<id>/players/<uid>` and is refreshed every
   minute while the screen is open.
3. Organizer starts the click: followers see "Jam · following host", the
   beat moves, "Click" plays it on their phone.
4. Everyone sees the same roster, sorted by part: Vocals, Guitar, Bass, Keys,
   Drums, Other. The host is tagged "host", your own row "you".
5. "Leave" takes a follower off the roster; a follower whose app died drops
   off after 3 minutes. The last part picked is remembered for the next jam.
6. Loading a song during a jam turns it into a normal song session for
   everyone.

Expect: one tap to be on the roster; every phone shows the same roster
within a second or two.

## Mistakes to try (for the clumsy-user bot)

- Organizer taps "Go live" before loading a song: it starts a jam. Is it
  clear that loading a song turns it into a song session?
- Organizer closes the share sheet and cannot find the link again (the LIVE
  badge's QR button reopens it).
- Newcomer taps "Sign In" with no account, gets an error, then finds "Sign Up".
- Newcomer types mismatched passwords; fixes them; still lands on the session.
- Newcomer chooses "Try Demo Account": the demo account can follow but is
  read-only.
- Drummer opens an old link after the session ended ("Session ended" or
  "Host is offline" after 3 min without a heartbeat).
- Drummer taps "Leave" by mistake and wants back in (only via the link again).

## Automated coverage

- `functions/test/firestore-rules-live-jam-roles.test.js`: who can read, steer
  and end a session, per role.
- `functions/test/firestore-rules-live-jam-roles.test.js` also walks the jam
  roster: each role writes only its own part, everyone reads the roster.
- `test/widgets/live_roster_test.dart`: drummer picks a part, sees the
  roster, leaves; a remembered part is picked again.
- `functions/test/callable-live-jam-roles.test.js`: the event's Join live link
  per role.
- `test/screens/register_screen_test.dart`: sign-up resumes a pending live
  session or band invite.

## Running it locally

```sh
firebase emulators:start --only auth,firestore,functions,storage
FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 \
  node scripts/seed_live_jam_roles.js
flutter run -d chrome --dart-define=USE_FIREBASE_EMULATOR=true
```

The seed script refuses to run without the emulator variables. On an Android
emulator add `--dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2`. Every seeded
account uses the password `jam-test-1234`. Use one browser profile or device
per role.

## Findings from walking the roles (2026-12-11)

1. Fixed: a newcomer who signed up with email lost the live link (and a band
   invite code) and landed on Home.
2. Fixed by A and B below: band members had no in-app entry to a running
   session; only the link or QR worked.
3. Fixed in 0.40.0: a newcomer who signs up from an event share link that
   grants editing keeps that link (register claims it like login does).

## Findings from the clumsy-user bot (2026-12-12)

The bot in `scripts/clumsy_bot/` walked all four roles on two Android emulators. Full
log: `docs/handoff/2026-12-12-clumsy-user-bot.md`.

1. Fixed: the login form applied the sign-up password rule, so `jam-test-1234` (and
   any 6-character password without an uppercase letter) could not sign in.
2. Fixed: signing in with email from a live link landed on Home; the link was lost.
3. Fixed: a jam started in the band's context (or that loads band music later) had
   no band, so the drummer got no "Live now" card.
4. Fix in PR 283: followers saw empty "Current section" and "Next section" cards for a song
   without backing; they now get the whole chart.

## Proposed: how a band member finds a running session

There are no user journeys in the repo yet. FigCraft holds one spec per
screen state (`live_follow*`, `live_share_sheet`, `event_share_live`), not
the paths between them. These were the proposals; **A and B are chosen and
built** (2026-12-11): `LiveNowCard` (specs `home_live_now`,
`band_setlist_view_live`), the `getMyLiveSessions` callable and the
`onEventLiveLinked` Telegram ping.

What already exists: when the organizer goes live with a band setlist loaded
("Open in Metronome" from the setlist), the app links the session to that
setlist (`eventPublication/live`), and `getEventView` already returns its id
to band members. Only the in-app place to show it is missing.

**A. "Live now" where the band's gig already shows (recommended).**
Organizer: setlist → Open in Metronome → Go live (unchanged). Drummer: opens
the app → Home shows a "Live now · Jam night" card above everything else →
taps it → follow screen. The same "Join live" row sits at the top of the band
setlist page and on the rehearsal card when the rehearsal uses that setlist.
Newcomer: still joins by link the first time; once in the band, gets A.
Cost: one read per upcoming band event, a card and a row, two new specs.

**B. Ping in the band's Telegram group.** When the organizer goes live on a
band setlist, the bot posts "Live now: Jam night, tap to follow" with the
link. Works with the app closed and reaches everyone at once. No new screen.
Complements A; it does not replace it, because not every band uses Telegram.

**C. Band tab badge only.** A LIVE dot on the band in My bands, the session
behind one more tap. Cheapest, but the drummer has to know to look there.

Gaps for every option: a plain member who hosts cannot link the event
(`setEventLive` needs an admin or editor). A session started from a single
band song now shows on Home (0.40.0); a jam is still link-only by design.
