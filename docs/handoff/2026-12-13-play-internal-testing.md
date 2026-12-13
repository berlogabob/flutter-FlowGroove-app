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

## Still to do (owner, in Play Console)
1. Build the signed AAB on the Mac (`make release SKIP_BUMP=1` after this PR merges; the
   upload keystore is only there, CI has no keystore secret).
2. Internal testing: create a tester list, upload the AAB, roll out, share the opt-in link.
3. App content forms from `playstore/PLAY_APP_CONTENT.md`; store listing from
   `playstore/LISTING.md`; phone screenshots still to capture.
4. After the first upload: copy the **App signing key** SHA-256 from Play Console
   (Test and release ▸ App integrity) into `site/static/.well-known/assetlinks.json`, keep
   the upload-key fingerprint, deploy the site. Without it, Play-installed apps don't open
   flowgroove.app links (Play re-signs the app with Google's key).

## Gotchas
- `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` is a Play-restricted permission. Internal testing
  has no review, but production review may ask for a justification or its removal.
- The in-app demo account is read-only; reviewers need a normal account (credentials go in
  the Play Console only, never in the repo).
