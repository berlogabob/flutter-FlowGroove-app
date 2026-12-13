# Play Console — App Content answers (#48)

Fill the Play Console forms from this sheet. Every answer must stay in sync with
`site/content/privacy.md` (live at https://flowgroove.app/privacy/).

## Data Safety

| Question | Answer |
|---|---|
| Does your app collect or share user data? | **Yes** (collects; does not share with third parties for their own use) |
| Data encrypted in transit? | Yes (Firebase, HTTPS only) |
| Can users request data deletion? | Yes — in-app (Profile → Delete account) and https://flowgroove.app/delete-account/ |

Collected data types:

| Type | Collected | Shared | Purpose | Optional? |
|---|---|---|---|---|
| Email address | Yes | No | Account management | Required for sign-in |
| Name (display name) | Yes | No | Account management, app functionality (band member lists) | Optional |
| Photos (profile and band pictures) | Yes | No | App functionality | Optional |
| User-generated content (songs, setlists, bands, rehearsals) | Yes | No | App functionality | — |
| Practice history (metronome session logs: start time, duration, tempo, linked song) | Yes | No | App functionality (weekly minutes, streak, session logbook) | — |
| User IDs (Firebase UID) | Yes | No | Account management | — |
| App interactions (analytics) | Yes — **on by default**, with an in-app opt-out (Settings → Privacy → Share usage analytics). Switching it off disables Firebase Analytics collection entirely, including automatic session events. | No | Analytics | Optional |
| Crash logs / diagnostics | Yes, via Firebase Crashlytics, **on by default**, same opt-out switch as analytics (Settings → Privacy → Share usage analytics) | No | App functionality, Analytics | Optional |
| Voice or sound recordings (audio notes, Recorder and Lab takes) | Yes, only when the user presses record; uploaded to Firebase Storage. Tuner audio stays on the device and is not collected. | No | App functionality | Optional |
| Music files (audio files attached to a song in the Lab) | Yes, when the user attaches one | No | App functionality | Optional |
| Approximate location | Yes: Google Analytics derives a coarse location from the masked IP address. Same opt-out as analytics. | No | Analytics | Optional |
| Device or other IDs (advertising ID, Analytics app-instance ID, Crashlytics installation ID) | Yes | No | Analytics | Optional |
| Precise location, contacts, financial, health, messages, browsing history | Not collected | — | — | — |

## Data deletion

- Account creation: **Yes** (email/password, Google)
- In-app deletion path: **Profile → Delete account** (server-authoritative cascade: auth user, songs, setlists, practice history, band memberships, profile picture, personal audio notes; recordings linked to a band song stay with the band)
- Web resource: `https://flowgroove.app/delete-account/`

## App access (reviewer account)

- All features require sign-in. Provide:
  - Email: `reviewer@flowgroove.app`
  - Password: (stored outside the repo — see the Play launch notes; never commit it)
- Instructions for reviewers:
  1. Open the app → "Sign in with email" → credentials above.
  2. The account is pre-seeded with a band ("Review Band"), songs, and a setlist.
  3. Tuner (Home → Tools → Tuner) asks for microphone permission — audio is processed on-device only.

## Content rating questionnaire (IARC)

Music & Audio utility app. Expected answers: violence No, sexuality No, language No,
controlled substances No, gambling No. Users interact or exchange content: **Yes** (band members
share songs, setlists, audio notes and live sessions; there is no open chat or public profile), user-generated content visible only to
self-selected band members (invite code/QR), no location sharing, no personal-info sharing
with other users beyond display name/email within a band.

## Target audience

- Age groups: **16–17** and **18 and over** (matches the privacy policy: not for under 16s).
  Not child-directed; no Families policy review. Appeal to children: No.

## Ads

- Contains ads: **No.**

## Advertising ID

- Does your app use advertising ID? **Yes.** Purpose: **Analytics** only (Firebase Analytics
  adds the AD_ID permission). Kept by the owner's choice on 2026-12-13; stated in the privacy policy.

## Foreground service declaration

- Type: `mediaPlayback` — `MetronomeForegroundService` (`AndroidManifest.xml`), keeps the
  metronome click running with the screen off during practice.
- Video/demo requirement: short screen recording of metronome playing → screen off → still
  playing (record during the #49 screenshot session).

## Permissions summary (for reference)

- `RECORD_AUDIO` — tuner pitch detection (on-device only) and audio notes the user records (uploaded, see privacy policy §Microphone & Audio).
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` — Settings offers to exempt the metronome from battery optimisation. Play restricts this permission; fine for internal testing, but production review may ask for a justification or its removal.
- `POST_NOTIFICATIONS` — metronome playback notification.
- `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_MEDIA_PLAYBACK` — metronome.
- `INTERNET` — Firebase.
- No storage, location, camera, or contacts permissions.
