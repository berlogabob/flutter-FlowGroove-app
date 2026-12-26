# FlowGroove Deployment Guide

**Last Updated:** June 16, 2026  
**Version:** 0.14.0+203

## Deployment Modes

There are three distinct deployment paths in this repo.

### 1. GitHub Pages Preview

```bash
make deploy-pages
```

Publishes the Flutter web app to the `docs/` root and keeps the other files there.

- Flutter app: `https://berlogabob.github.io/flutter-FlowGroove-app/`

`make -f Makefile.hugo deploy-all` is not a working preview: it copies the app to `docs/app/`, which git ignores, so the pushed preview has no new app.

### 2. GitHub Pages Flutter-Only Publish

```bash
make deploy-test
```

This publishes only the Flutter web app and overwrites `docs/` root output. Use it only when that destructive behavior is intentional.

### 3. Production Deploy

```bash
make deploy-stable
```

Publishes:

- Hugo landing page to `https://flowgroove.app/` via FTP
- Flutter web app to `https://app.flowgroove.app/` via Firebase Hosting
- FTP `/app/` is only a redirect page to `app.flowgroove.app`

`make hugo-build-prod` checks the built site (links, assets, dates, theme script) and stops the deploy on a fault.

### iOS invite and event links

`site/static/.well-known/apple-app-site-association` already claims `/join` and `/event`, but the iOS app has no associated domains: that needs a paid Apple account. Until then these links open the browser on an iPhone, also with the app installed.

## Configuration Sources

### Demo Config

Used by default for preview-oriented builds:

- `web/config.demo.js`
- `assets/env.demo.json`

### Generated Runtime Config

Production config is generated from local non-tracked env sources and exported shell variables.

Relevant files:

- `web/config.template.js`
- `scripts/generate-web-config.sh`
- `scripts/inject-web-config.sh`
- `scripts/build-mobile-with-env.sh`
- `scripts/load-deploy-env.sh`
- `scripts/preflight-ftp-deploy.sh`

The generated web config is now public-only. For production web it should emit:

- `FIREBASE_API_KEY`
- `SPOTIFY_PROXY_URL` (optional)

## Recommended Workflows

### Local Hugo Development

```bash
make -f Makefile.hugo serve
```

### Safe GitHub Pages Preview

```bash
make -f Makefile.hugo deploy-all
```

### Production FTP Publish

Recommended local setup:

```bash
cp .env.example .env
cp .ftp-env.example .ftp-env  # optional FTP-only override
```

Required values include:

- `FTP_HOST`
- `FTP_USER`
- `FTP_PASS`
- `FTP_DIR` (optional; defaults in Makefile)
- `FIREBASE_API_KEY`

Then run:

```bash
make deploy-stable
```

This target now performs a preflight check before any backup or upload:

- loads `.env` and optional `.ftp-env`
- blocks deploy if tracked examples contain real FTP values
- blocks deploy if `web/config.js` is tracked
- blocks deploy if staged changes include backup/archive/secret-bearing paths

### Android Release

```bash
make release
```

This builds APK + AAB and attempts the tagged GitHub release flow.

For a small test APK to share by hand (under 30 MB, arm64 only), run:

```bash
FG_COMPRESS_NATIVE_LIBS=1 FLUTTER_BUILD_ARGS="--split-per-abi --target-platform android-arm64" ./scripts/build-mobile-with-env.sh apk
```

`FLUTTER_BUILD_ARGS` adds flags to `flutter build`. `FG_COMPRESS_NATIVE_LIBS=1` stores the native libraries compressed (smaller APK, slightly larger install). Store builds leave both unset.

Mobile builds now use compile-time dart-defines instead of bundled `assets/env.json`.
If local `.env` exists, the build script uses it. Otherwise it falls back to the tracked demo source `assets/env.demo.json`.
`TRACK_ANALYSIS_API_KEY` is intentionally excluded from client build inputs until that integration moves behind a backend proxy.

## What The Main Targets Do

### `make -f Makefile.hugo deploy-all`

1. Builds Hugo to `docs/`
2. Builds Flutter web with `/flutter-FlowGroove-app/app/` base href
3. Copies Flutter output into `docs/app/`
4. Commits and pushes `docs/`

### `make deploy-test`

1. Copies demo web config
2. Builds Flutter web for `/flutter-FlowGroove-app/`
3. Removes existing `docs/*`
4. Copies Flutter output into `docs/`
5. Commits and pushes the Flutter-only result

### `make deploy-stable`

1. Runs the preflight and production environment check.
2. Builds Hugo for production.
3. Backs up the current FTP site, excluding `/app/`.
4. Uploads Hugo to the FTP root with `mirror --delete`, excluding `/app/` and `.well-known/` so both remain intact.
5. Builds Flutter web with base href `/` and deploys it to Firebase Hosting at `https://app.flowgroove.app/`.
6. Runs the production health check; on failure, it automatically rolls back the Hugo FTP backup.

The FTP `/app/` path contains only a redirect page to `app.flowgroove.app`; FTP deploys never touch `app/**`.

## Security Notes

Current production safeguards:

- `web/config.js` must stay generated and untracked
- generated web runtime config must stay public-only
- Spotify web traffic must go through `SPOTIFY_PROXY_URL`; do not emit direct Spotify/Twitter/Telegram/RapidAPI secrets into `window.env`
- client Telegram Bot API methods are not an approved production path
- non-web app builds must use compile-time dart-defines, not bundled secret-bearing asset files
- production deploys are blocked until local FTP/runtime env values are present
- preview/GitHub builds force demo config so a leftover production `web/config.js` cannot leak into preview output
- demo Firebase keys remain in tracked demo config files

Treat any direct third-party credential in client config as a bug, not a supported deploy mode.

## Validation Commands

### Analyzer

```bash
flutter analyze
flutter analyze lib test
```

### Tests

```bash
flutter test
flutter test test/config/
```

### Security Audit

```bash
bash test/security/git_audit_test.sh
```

## Known Deployment Risks

### Risk 1: Wrong GitHub Pages Command

- Safe dual deploy: `make -f Makefile.hugo deploy-all`
- Destructive Flutter-only deploy: `make deploy-test`

### Risk 2: Credential Hygiene Before FTP Deploy

If FTP credentials were previously exposed in tracked history or examples, rotate them before using `make deploy-stable`. The preflight gate protects the current tree, but it cannot rotate hosting credentials for you.

### Risk 3: Live Analyzer Backlog

Historical snapshots are archived under `oldarchive/` and excluded from analyzer scope, but the live repo still carries a large lint backlog in app and test code.

## Documentation

- [README.md](README.md)
- [ARCHITECTURE.md](ARCHITECTURE.md)
- [site/README.md](site/README.md)
