# 2026-12-13 — Google Play: first internal testing release

## Goal
Get FlowGroove (`com.flowgroove.app`) from a fresh Play Console app record to a first
internal testing release.

## Done in this thread
- Release **0.41.0+2387** cut from `second01` (0.40.0 plus the UX audit design items merged
  since). Chosen by the repo owner over a 0.40.1 patch.
- `targetSdk` 35 → **36**. Why: Google Play has required API 36 for new apps and updates
  since 2026-08-31, so a targetSdk 35 bundle can't be published. Checked for Android 16
  behaviour changes that bite: no edge-to-edge opt-out, no fixed `screenOrientation`, no
  `resizeableActivity=false`, no explicit predictive-back flag in the manifest.
- Privacy policy and delete-account page corrected. Why: the policy said audio is never
  recorded or uploaded, but audio notes (Recorder, Song Lab takes, attached audio files) are
  uploaded to Firebase Storage (`lab_audio/`), and profile/band pictures too. Play's Data
  safety form has to match the policy. Claims were checked against `storage.rules` and the
  account-delete function (personal `lab_audio/user/<uid>/` is purged, band audio stays).
- `playstore/PLAY_APP_CONTENT.md` (Data safety, content rating, permissions) and
  `playstore/LISTING.md` updated to match.

## Decisions
- Target audience: 16–17 and 18+, to match the privacy policy (not for under 16s).
- Advertising ID: kept and declared for Analytics (owner's choice); the privacy policy now says so.

## Build (done 2026-12-13)
- `make release SKIP_BUMP=1` on the Mac: tag `v0.41.0+2387` and GitHub release pushed;
  "Release 0.41.0+2387" commit on second01.
- AAB signed with the upload key (CN=FlowGroove), SHA-256
  `4E:F0:BB:90:64:10:50:75:5A:06:59:A6:A7:0F:81:9E:27:87:54:9F:F6:74:6C:77:03:C6:AE:92:ED:07:85:DE`
  (already in assetlinks.json). Not the debug key.
- versionCode 2387, versionName 0.41.0, targetSdk 36: checked on the APK from the same build
  (bundletool isn't installed on the Mac, so the AAB itself wasn't inspected).
- A copy of the AAB for upload is in the owner's Documents folder (FlowGroove-release/).

## Still to do (owner, in Play Console), as of 2026-12-13 evening
1. Internal testing ▸ Testers: create an email list and save.
2. Internal testing ▸ Create new release: upload the AAB, keep Google-managed app signing,
   release name 0.41.0, notes from CHANGELOG 0.41.0. Save and publish; share the opt-in link.
3. App content forms from `playstore/PLAY_APP_CONTENT.md` (target audience 16–17 + 18+,
   advertising ID Yes/Analytics, no ads); store listing from `playstore/LISTING.md`.
4. Redeploy the website so https://flowgroove.app/privacy/ shows the corrected policy before
   entering it as the privacy policy URL.
5. Capture 6–8 phone screenshots (list in `playstore/LISTING.md`).
6. After the first upload: copy the **App signing key** SHA-256 (Test and release ▸ App
   integrity ▸ App signing) into `site/static/.well-known/assetlinks.json` next to the upload
   key, and redeploy the site. Without it, Play-installed apps don't open flowgroove.app links
   (Play re-signs the app with Google's key).

## Gotchas
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` is a Play-restricted permission. Internal testing
  has no review, but production review may ask for a justification or its removal.
- The in-app demo account is read-only; reviewers need a normal account (credentials go in
  the Play Console only, never in the repo).
