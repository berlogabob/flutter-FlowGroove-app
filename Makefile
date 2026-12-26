# FlowGroove App - Deployment Makefile
# =====================================
# Quick Start:
#   make deploy-pages                → GitHub Pages (Flutter app)
#   make release                     → Build Android APK + GitHub Release
#   make deploy-stable               → Hugo on FTP, app on Firebase Hosting
#
# Demo Configuration:
#   - Firebase works out of the box (public key included)
#   - Spotify/Twitter disabled (add credentials later if needed)
#   - No .env file required for testing

SHELL := /bin/bash

include scripts/activity-release.mk

.PHONY: activity-status release-check
activity-status:
	@python3 scripts/activity_plan.py status
release-check:
	@python3 scripts/activity_plan.py gate

.DEFAULT_GOAL := help

.PHONY: help deploy-functions test-fast test-firebase-emulator deploy-rules deploy-stable deploy-hugo deploy-app-hosting build-web-hosting ftp-upload-hugo ftp-upload-app-redirect backup-production-hugo deploy-test release release-all build-all bump-version build-appbundle build-release-artifacts build-github-pages build-web build-web-github package-github-pages build-android hugo-build-prod check-env check-env-test check-env-prod preflight-prod help-env clean-exports

.PHONY: design design-check design-parity stable-layout-check design-metrics design-guard design-render design-diff design-watch-install design-watch-uninstall
design:
	python3 design/figcraft/build.py all

design-render:
	RENDER_OUT=design/render RENDER_PNG=1 RENDER_MATRIX=1 bash scripts/ftest.sh test/design_render/render_test.dart

design-diff:
	@set -euo pipefail; \
	root="$$PWD"; old=$$(mktemp -d); \
	trap 'rm -rf "$$old"' EXIT; \
	git archive HEAD~1 | tar -x -C "$$old"; \
	rm -rf design/render/old design/render/new; \
	mkdir -p design/render/old design/render/new; \
	(cd "$$old" && RENDER_OUT="$$root/design/render/old" RENDER_PNG=1 RENDER_MATRIX=1 bash scripts/ftest.sh test/design_render/render_test.dart); \
	RENDER_OUT="$$root/design/render/new" RENDER_PNG=1 RENDER_MATRIX=1 bash scripts/ftest.sh test/design_render/render_test.dart; \
	python3 design/figcraft/render_diff.py design/render/old design/render/new

design-parity:
	RENDER_OUT=design/render bash scripts/ftest.sh test/design_render/render_test.dart && python3 design/figcraft/parity_check.py

design-check: stable-layout-check
	python3 design/tokens/tokens.py check
	python3 design/surfaces.py --check
	python3 design/ratchet.py
	python3 design/figcraft/build.py check
	python3 design/figcraft/build.py dryrun
	python3 design/figcraft/build.py verify-components
	python3 design/figcraft/contrast.py

stable-layout-check:
	python3 scripts/check_stable_layout.py

design-metrics:
	python3 design/metrics.py --append

setup:
	git config core.hooksPath .githooks

design-guard: stable-layout-check
	python3 design/tokens/tokens.py check
	python3 -m unittest discover -s design/figcraft
	python3 design/surfaces.py --check
	python3 -m unittest design/test_gate_guard.py design/test_diff_lint.py
	python3 design/gate_guard.py
	python3 design/diff_lint.py
	python3 design/ratchet.py
	bash design/test_hooks.sh

design-watch-install:
	@set -euo pipefail; \
	root="$$PWD"; plist="$$HOME/Library/LaunchAgents/app.flowgroove.design-sync.plist"; \
	app="$$HOME/Applications/FlowGroove Design Sync.app"; executable="$$app/Contents/MacOS/applet"; \
	log="$$HOME/Library/Logs/flowgroove-design-sync.log"; \
	mkdir -p "$$(dirname "$$plist")" "$$(dirname "$$log")" "$$HOME/Applications"; \
	osacompile -o "$$app" -e 'do shell script "/bin/bash " & quoted form of "'"$$root/scripts/design_sync.sh"'" & " >> " & quoted form of "'"$$log"'" & " 2>&1"'; \
	plutil -replace CFBundleIdentifier -string app.flowgroove.design-sync "$$app/Contents/Info.plist"; \
	codesign -f -s - --identifier app.flowgroove.design-sync "$$app"; \
	{ printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' '<plist version="1.0"><dict>' '<key>Label</key><string>app.flowgroove.design-sync</string>' '<key>ProgramArguments</key><array>'; \
	  printf '<string>%s</string>\n' "$$executable"; \
	  printf '%s\n' '</array><key>WatchPaths</key><array>'; \
	  printf '<string>%s</string>\n' "$$root/design/flowgroove-screens.figcraft"; \
	  printf '%s\n' '</array><key>ThrottleInterval</key><integer>10</integer>'; \
	  printf '<key>StandardOutPath</key><string>%s</string>\n' "$$log"; \
	  printf '<key>StandardErrorPath</key><string>%s</string>\n' "$$log"; \
	  printf '%s\n' '</dict></plist>'; \
	} > "$$plist"; \
	launchctl bootstrap "gui/$$(id -u)" "$$plist"

design-watch-uninstall:
	@set -euo pipefail; \
	plist="$$HOME/Library/LaunchAgents/app.flowgroove.design-sync.plist"; \
	app="$$HOME/Applications/FlowGroove Design Sync.app"; \
	launchctl bootout "gui/$$(id -u)/app.flowgroove.design-sync" 2>/dev/null || true; \
	rm -f "$$plist"; \
	rm -rf "$$app"

DEPLOY_TIMESTAMP := $(shell date +%Y%m%d-%H%M%S)
BACKUP_DIR := backup/production-$(DEPLOY_TIMESTAMP)
BACKUP_INFO_FILE := /tmp/flowgroove-latest-backup.txt
FTP_DIR_DEFAULT := flowgroove.app
FIREBASE_EMULATOR_TEST_FILES := integration_test/auth_flow_test.dart integration_test/setlist_management_test.dart integration_test/two_phones_test.dart
GITHUB_PAGES_BASE_HREF ?= /flutter-FlowGroove-app/
# Cleared before each packaging: never point it at docs/, which holds hand-written files.
GITHUB_PAGES_DIST ?= dist/github-pages
HOSTING_WEB_DIST ?= dist/hosting-web
# The release commit holds the version files only; check-clean-tree refuses anything else.
RELEASE_GIT_PATHS ?= pubspec.yaml web/version.json

# =============================================================================
# HELP
# =============================================================================

help:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         FlowGroove App - Deployment Commands              ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🚀 Quick Start:"
	@echo ""
	@echo "  make build-all       # Build all 3 release artifacts (Firebase Hosting + Pages + Android), no deploy"
	@echo "  make release-all     # Deploy production + GitHub Pages + Android release"
	@echo "  make deploy-pages    # GitHub Pages (Flutter app)"
	@echo "  make release         # Build Android APK + GitHub Release"
	@echo "  make build-release-artifacts # Build GitHub Pages web + Android APK"
	@echo "  make deploy-stable   # Hugo on FTP, app on Firebase Hosting (app.flowgroove.app)"
	@echo "  make test-fast       # Full fast Flutter suite"
	@echo "  make test-firebase-emulator  # Auth/Firestore emulator acceptance suite"
	@echo ""
	@echo "📦 Combined (all three release types):"
	@echo ""
	@echo "  make build-all       - Build Firebase Hosting web + GitHub Pages web + Android APK/AAB (no deploy)"
	@echo "  make release-all     - Deploy Hugo via FTP + Firebase Hosting + GitHub Pages + Android release (outward-facing!)"
	@echo ""
	@echo "📋 All Commands:"
	@echo ""
	@echo "  make deploy-test     - Deploy Flutter-only build to GitHub Pages"
	@echo "  make deploy-stable   - Deploy Hugo to FTP, app to Firebase Hosting (app.flowgroove.app)"
	@echo "  make deploy-hugo     - Deploy ONLY Hugo site/blog/wiki to FTP (no app rebuild)"
	@echo "  make release         - Build Android APK + AAB + GitHub Release"
	@echo "  make build-release-artifacts - Build GitHub Pages web + Android APK"
	@echo "  make build-github-pages - Build GitHub Pages web artifact only"
	@echo "  make build-android   - Build Android APK only"
	@echo "  make build-web       - Build web app (production)"
	@echo "  make test-fast       - Run the canonical fast local Flutter suite"
	@echo "  make test-firebase-emulator - Run emulator-backed auth/setlist acceptance tests"
	@echo "  make clean-exports   - Archive chat exports"
	@echo "  make help-env        - Show environment variable setup"
	@echo ""
	@echo "📝 Documentation:"
	@echo ""
	@echo "  README.md                       - Project overview"
	@echo "  ARCHITECTURE.md                 - Current architecture"
	@echo "  DEPLOYMENT_GUIDE.md             - Deployment instructions"
	@echo ""

# =============================================================================
# PRE-DEPLOYMENT VALIDATION
# =============================================================================

test-fast: stable-layout-check
	@flutter test --exclude-tags firebase-emulator

check-clean-tree:
	@if [ -n "$$(git status --porcelain)" ]; then \
		echo "❌ Uncommitted changes. A release deploys the working tree: commit them or set them aside first."; \
		git status --short; \
		exit 1; \
	fi

test-firebase-emulator:
	@command -v firebase >/dev/null || (echo "❌ Firebase CLI not found. Install firebase-tools first."; exit 1)
	@java -version >/dev/null 2>&1 || (echo "❌ Java runtime not found. Install Java to run Firebase emulators."; exit 1)
	@# One run per file: started one after another in one run, the third app often lost its Dart Development Service.
	@firebase emulators:exec --project repsync-app-8685c --only auth,firestore "for f in $(FIREBASE_EMULATOR_TEST_FILES); do ./scripts/wait_device_network.sh $${FIREBASE_EMULATOR_TEST_DEVICE:-emulator-5554}; flutter test -d $${FIREBASE_EMULATOR_TEST_DEVICE:-emulator-5554} --tags firebase-emulator \$$f || exit 1; done"

check-env:
	@echo "Validating configuration..."

# For GitHub Pages test deployment - uses demo config (no credentials needed)
# The demo builds write it into build/web only: a local web/config.js is left alone.
check-env-test:
	@test -f web/config.demo.js

# For production FTP deployment - requires environment variables
preflight-prod:
	@./scripts/preflight-ftp-deploy.sh

check-env-prod: preflight-prod
	@./scripts/generate-web-config.sh

# =============================================================================
# TEST DEPLOYMENT - GitHub Pages (second01 branch)
# =============================================================================

deploy-test: check-env-test
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║  ⚠️  This copies the app over docs/ (GitHub Pages).        ║"
	@echo "║  Same as deploy-pages, with a confirmation.               ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@read -p "Continue? (y/N): " confirm && [ "$$confirm" = "y" ] || (echo "Aborted."; exit 1)
	@$(MAKE) deploy-pages

push-verified:
	bash scripts/push_verified.sh $(REV) $(BRANCH)

# Non-interactive Pages deploy (#149): Flutter app at docs/ root — the layout
# github.io actually serves (Pages source = second01/docs). release-all uses
# THIS.
deploy-pages: check-env-test build-web-github
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║      Deploying to GitHub Pages (second01 branch)          ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "📦 Copying to docs/..."
	@# Copy over the old build, never empty docs/ first: it also holds hand-written files (plans, handoff, testing).
	@# shortcut: files a newer build no longer ships stay in docs/, clear them by hand if they add up.
	@cp -r build/web/* docs/
	@echo "✅ Files copied to docs/"
	@echo ""
	@echo "📝 Committing changes..."
	@git add docs/
	@if git diff --cached --quiet; then echo "No changes to commit"; else git commit -m "docs: Deploy test build $$(cat web/version.json | grep version | head -1)"; fi
	@echo ""
	@echo "🚀 Pushing to second01 branch..."
	@bash scripts/push_verified.sh HEAD second01
	@echo ""
	@echo "✅ GitHub Pages deployment complete!"
	@echo "🌐 Test URL: https://berlogabob.github.io/flutter-FlowGroove-app/"
	@echo "⏱️  GitHub Pages build: 1-2 minutes"
	@echo ""

# =============================================================================
# PRODUCTION HUGO BUILD
# =============================================================================

hugo-build-prod:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Building Hugo (Production / flowgroove.app)       ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@./scripts/fetch-roadmap.sh || echo "⚠️  roadmap refresh skipped"
	@cd site && hugo --minify --cleanDestinationDir --baseURL "https://flowgroove.app/"
	@python3 site/scripts/check-flowgroove.py site/public
	@node site/scripts/test-flowgroove.cjs
	@echo "✅ Hugo production build complete"
	@echo ""

# =============================================================================
# STABLE DEPLOYMENT - Hugo on FTP, app on Firebase Hosting (app.flowgroove.app)
# =============================================================================

deploy-hugo: preflight-prod hugo-build-prod backup-production-hugo ftp-upload-hugo health-check-prod
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         ✅ Hugo-only FTP Deployment Complete!             ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🌐 Live URL: https://flowgroove.app/  (FTP /app/ redirect left untouched)"
	@echo "💾 Backup saved to: $(BACKUP_DIR)/"
	@echo "📝 To rollback: make rollback-production"
	@echo ""

deploy-stable: check-env-prod hugo-build-prod backup-production-hugo ftp-upload-hugo deploy-app-hosting health-check-prod
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         ✅ Production Deployment Complete!                ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🌐 Hugo (FTP):            https://flowgroove.app/"
	@echo "🌐 App (Firebase Hosting): https://app.flowgroove.app/"
	@echo "⏱️  SSL/CDN propagation: 1-5 minutes"
	@echo ""
	@echo "💾 Backup saved to: $(BACKUP_DIR)/"
	@echo ""
	@echo "📝 To rollback if needed:"
	@echo "   make rollback-production"
	@echo ""

# Backup current production before deploying
backup-production-hugo:
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Creating Production Backup (Hugo only, no /app/)  ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@mkdir -p $(BACKUP_DIR)
	@echo "📦 Downloading current production files (excluding app/**)..."
	@source ./scripts/load-deploy-env.sh && \
		LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; lcd $(BACKUP_DIR); mirror --exclude-glob app/** . .; bye"
	@echo "✅ Backup created at $(BACKUP_DIR)/ (app/ not included — Hugo deploy never touches it)"
	@echo ""
	@# Save latest backup path for auto-rollback
	@echo "$(BACKUP_DIR)" > $(BACKUP_INFO_FILE)
	@echo "💾 Latest backup: $(BACKUP_DIR)/"
	@echo ""

# Upload to FTP with SSL support
ftp-upload-hugo:
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Uploading Hugo only → FTP (flowgroove.app)        ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "📤 Uploading Hugo (site/public/) → / (root)... (app/** preserved)"
	@source ./scripts/load-deploy-env.sh && \
		LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; mirror --reverse --delete --exclude-glob .well-known/** --exclude-glob app/** site/public/ .; bye"
	@echo "📤 Uploading .well-known/ (Android App Links assetlinks.json) → /.well-known/ (merge, no delete)..."
	@source ./scripts/load-deploy-env.sh && \
		if [ -d site/public/.well-known ]; then \
			LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; mkdir -p .well-known; mirror --reverse site/public/.well-known/ .well-known/; bye"; \
		fi
	@echo "✅ Hugo upload complete (FTP /app/ redirect left untouched)"
	@echo ""

ftp-upload-app-redirect:
	@echo "📤 Uploading app redirect (deploy/app-redirect/) → FTP /app/ (merge, no delete)..."
	@source ./scripts/load-deploy-env.sh && \
		LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; mkdir -p app; mirror --reverse deploy/app-redirect/ app/; bye"
	@echo "✅ App redirect upload complete"
	@echo ""

# Health check after deployment (with auto-rollback on failure)
health-check-prod:
	@BACKUP_INFO_FILE="$(BACKUP_INFO_FILE)" ./scripts/health-check-prod.sh

# Automatic rollback (called by health-check-prod on failure)
auto-rollback:
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         🚨 AUTO-ROLLBACK INITIATED                        ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@if [ -f $(BACKUP_INFO_FILE) ]; then \
		BACKUP_DIR=$$(cat $(BACKUP_INFO_FILE)); \
		if [ -d "$$BACKUP_DIR" ]; then \
			echo "📦 Restoring from: $$BACKUP_DIR"; \
			source ./scripts/load-deploy-env.sh && \
			LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; lcd $$BACKUP_DIR; mirror --reverse --delete --exclude-glob app/** . .; bye"; \
			echo "✅ Auto-rollback complete!"; \
			echo "🌐 Production restored to previous version"; \
		else \
			echo "❌ ERROR: Backup directory not found: $$BACKUP_DIR"; \
			echo "🚨 Manual intervention required!"; \
		fi; \
	else \
		echo "❌ ERROR: No backup info found!"; \
		echo "🚨 Manual intervention required!"; \
		echo "📝 Available backups:"; \
		ls -1 backup/production-*/ 2>/dev/null || echo "   None found"; \
	fi
	@echo ""

# =============================================================================
# BUILD COMMANDS
# =============================================================================

# Build for web (demo config)
build-web:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║              Building Web (Demo Config)                   ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "📝 Updating version.json..."
	@./scripts/update-version-json.sh
	@echo ""
	@echo "🔨 Building web app..."
	@echo "   Demo-config web build with base href /"
	@flutter build web --release
	@echo ""
	@cp web/config.demo.js build/web/config.js
	@echo "✅ Build complete!"
	@echo "📊 Build size: $$(du -sh build/web | cut -f1)"
	@echo ""

# Build production web app for Firebase Hosting.
build-web-hosting: check-env-prod
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║     Building Web (Firebase Hosting / app.flowgroove.app)  ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "📝 Updating version.json..."
	@./scripts/update-version-json.sh
	@echo ""
	@if [ ! -f web/config.js ]; then \
		echo "❌ ERROR: web/config.js is missing. Run make check-env-prod first."; \
		exit 1; \
	fi
	@if ! grep -q "Generated at build time" web/config.js; then \
		echo "❌ ERROR: web/config.js must be generated by scripts/generate-web-config.sh for production builds."; \
		exit 1; \
	fi
	@echo "🔨 Building web app..."
	@echo "   Base href: / (Firebase Hosting - app.flowgroove.app)"
	@flutter build web --release --base-href "/"
	@echo ""
	@cp web/config.js build/web/config.js
	@echo "✅ Build complete!"
	@echo "📊 Build size: $$(du -sh build/web | cut -f1)"
	@echo ""

deploy-app-hosting: build-web-hosting
	@echo "🚀 Deploying to Firebase Hosting..."
	@firebase deploy --only hosting
	@echo "✅ Firebase Hosting deployment complete!"
	@echo "📊 Build size: $$(du -sh build/web | cut -f1)"
	@echo ""

# Build for GitHub Pages - with subdirectory.
# Override GITHUB_PAGES_BASE_HREF for forks/repo renames, for example:
#   make build-github-pages GITHUB_PAGES_BASE_HREF=/my-repo/
build-github-pages: check-env-test build-web-github

build-web-github:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Building Web (GitHub Pages / Subdirectory)        ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "📝 Updating version.json..."
	@./scripts/update-version-json.sh
	@echo ""
	@echo "🔨 Building web app..."
	@echo "   Base href: $(GITHUB_PAGES_BASE_HREF) (GitHub Pages)"
	@flutter build web --release --base-href "$(GITHUB_PAGES_BASE_HREF)"
	@echo ""
	@cp web/config.demo.js build/web/config.js
	@touch build/web/.nojekyll
	@echo "✅ Build complete!"
	@echo "📊 Build size: $$(du -sh build/web | cut -f1)"
	@echo ""

package-github-pages: build-github-pages
	@echo "📦 Packaging GitHub Pages build into $(GITHUB_PAGES_DIST)/..."
	@rm -rf "$(GITHUB_PAGES_DIST)"
	@mkdir -p "$(GITHUB_PAGES_DIST)"
	@cp -R build/web/. "$(GITHUB_PAGES_DIST)/"
	@echo "✅ GitHub Pages package ready: $(GITHUB_PAGES_DIST)/"
	@echo ""

build-release-artifacts: build-github-pages build-android
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Release Artifacts Ready                           ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🌐 GitHub Pages web: build/web/"
	@echo "📱 Android APK: build/app/outputs/flutter-apk/app-release.apk"
	@echo ""

# Build for Android APK - uses .env when present, else the demo config
build-android:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║              Building Android APK                         ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🤖 Building Android APK..."
	@./scripts/build-mobile-with-env.sh apk
	@echo ""
	@echo "✅ Android build complete!"
	@echo "📱 APK: build/app/outputs/flutter-apk/app-release.apk"
	@echo ""

# Build for Android App Bundle (Play Store) - uses .env when present, else the demo config
build-appbundle:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Building Android App Bundle (AAB)                 ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🤖 Building Android App Bundle..."
	@./scripts/build-mobile-with-env.sh appbundle
	@echo ""
	@echo "✅ AAB build complete!"
	@echo "📦 AAB: build/app/outputs/bundle/release/app-release.aab"
	@echo ""

# =============================================================================
# COMBINED RELEASE TARGETS (all three channels)
# =============================================================================

# Build all three release artifacts locally — no upload, no git push, no tag.
#   1. Firebase Hosting web (base-href /, production config) → $(HOSTING_WEB_DIST)/
#   2. GitHub Pages (base-href $(GITHUB_PAGES_BASE_HREF), demo config) → $(GITHUB_PAGES_DIST)/
#   3. Android      (APK + AAB)                          → build/app/outputs/
#
# Order matters: the production build is copied aside before the Pages build
# replaces build/web/. Requires production env (.env / .ftp-env).
build-all: build-web-hosting
	@echo "📦 Packaging Firebase Hosting web build → $(HOSTING_WEB_DIST)/..."
	@rm -rf "$(HOSTING_WEB_DIST)"
	@mkdir -p "$(HOSTING_WEB_DIST)"
	@cp -R build/web/. "$(HOSTING_WEB_DIST)/"
	@$(MAKE) package-github-pages
	@$(MAKE) build-android
	@$(MAKE) build-appbundle
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         ✅ All Release Artifacts Built                    ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🌐 Firebase Hosting web: $(HOSTING_WEB_DIST)/"
	@echo "🌐 GitHub Pages:     $(GITHUB_PAGES_DIST)/"
	@echo "📱 Android APK:      build/app/outputs/flutter-apk/app-release.apk"
	@echo "📦 Android AAB:      build/app/outputs/bundle/release/app-release.aab"
	@echo ""
	@echo "ℹ️  Nothing was deployed. To publish all three, run: make release-all"
	@echo ""

# Deploy Firestore + Storage security rules and Firestore indexes to Firebase.
# These are committed by the release flow but NOT auto-deployed, so production
# rules can drift behind the code. Deploy them here so a release never ships an
# app build whose required rules aren't live yet. Hard-fails if the firebase CLI
# is missing so a release can't silently skip rules. Uses the .firebaserc default
# project (repsync-app-8685c).
# Cloud Functions deploy. Functions had no Makefile target at all and no test
# gate, so a broken resolver could reach production by hand. firebase.json's
# predeploy hook runs the no-emulator suites; this adds the emulator-backed ones
# on top, which need JDK 21+.
deploy-functions:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║              Deploying Cloud Functions                    ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@command -v firebase >/dev/null 2>&1 || { \
		echo "❌ firebase CLI not installed — aborting."; \
		exit 1; \
	}
	@echo "🧪 Running the full functions suite (emulator suites need JDK 21+)..."
	@JH="$$(/usr/libexec/java_home -v 21+ 2>/dev/null || echo "$$JAVA_HOME")"; \
		JAVA_HOME="$$JH" PATH="$$JH/bin:$$PATH" npm --prefix functions test
	@echo ""
	@echo "🚀 Deploying functions..."
	firebase deploy --only functions
	@echo "✅ Functions deployed"

deploy-rules:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Deploying Firestore + Storage Rule                ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@command -v firebase >/dev/null 2>&1 || { \
		echo "❌ firebase CLI not installed — cannot deploy rules. Aborting release."; \
		exit 1; \
	}
	@echo "🧪 Running the Firestore and Storage rules tests (emulator, needs JDK 21+)..."
	@JH="$$(/usr/libexec/java_home -v 21+ 2>/dev/null || echo "$$JAVA_HOME")"; \
		JAVA_HOME="$$JH" PATH="$$JH/bin:$$PATH" npm --prefix functions run test:rules && \
		JAVA_HOME="$$JH" PATH="$$JH/bin:$$PATH" npm --prefix functions run test:storage-rules
	firebase deploy --only firestore:rules,firestore:indexes,storage
	@echo "✅ Firestore rules and indexes + Storage rules deployed"

# Deploy all three release channels — OUTWARD-FACING and largely irreversible.
#   0. Rules   → Firestore + Storage security rules (deployed FIRST)
#   0b. Functions → Cloud Functions (tests first; before the web app that calls them)
#   1. Production → Hugo on FTP, app on Firebase Hosting (app.flowgroove.app)
#   2. Pages   → GitHub Pages (Flutter app), git commit + push
#   3. Android → version bump + git tag + push + GitHub Release (APK + AAB)
# Bump ONCE up front so every channel (Firebase Hosting, GitHub Pages, Android) ships the
# SAME build number. The bump must run before deploy-stable builds the web app,
# so deploy-rules/deploy-stable are invoked in the recipe (not as prerequisites,
# which Make would run before the bump). release is told to skip its own bump.
# ponytail: no cross-channel rollback. If a later channel fails after the FTP push,
# prod is live at the new version with no matching tag/release. Recover with
# `make rollback-production`. Add a real orchestrator only if this bites repeatedly.
RELEASE_BRANCH ?= second01
release-all:
	@if [ "$(CURRENT_BRANCH)" != "$(RELEASE_BRANCH)" ] && [ -z "$(ALLOW_BRANCH)" ]; then \
		echo "❌ release-all on '$(CURRENT_BRANCH)'; expected '$(RELEASE_BRANCH)'."; \
		echo "   Switch to $(RELEASE_BRANCH) first, or override: make release-all ALLOW_BRANCH=1"; \
		exit 1; \
	fi
	@$(MAKE) check-clean-tree
	@$(MAKE) test-fast
	@./scripts/bump-build-number.sh $(LEVEL)
	@$(MAKE) deploy-rules deploy-functions deploy-stable
	@$(MAKE) deploy-pages
	@$(MAKE) release SKIP_BUMP=1
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         🎉 All Release Channels Deployed                  ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "🌐 Hugo (FTP):   https://flowgroove.app/"
	@echo "🌐 App:          https://app.flowgroove.app/ (Firebase Hosting)"
	@echo "🌐 GitHub Pages: https://berlogabob.github.io/flutter-FlowGroove-app/"
	@echo "📱 Android:      see GitHub Releases"
	@echo ""

# =============================================================================
# CONFIGURATION
# =============================================================================

# FTP Configuration (loaded by scripts/load-deploy-env.sh)

# =============================================================================
# RELEASE - ANDROID APK + GITHUB RELEASE
# =============================================================================

# Bump the build number (default) or a semver level: make bump-version LEVEL=patch
bump-version:
	@./scripts/bump-build-number.sh $(LEVEL)

# Full release: bump version FIRST so the built artifacts carry the new number,
# then build APK + AAB, tag, push, and create the GitHub Release.
# Override the bump with: make release LEVEL=patch|minor|major
release:
	@if [ -z "$(SKIP_BUMP)" ]; then \
		$(MAKE) check-clean-tree || exit 1; \
		echo "🔢 Bumping version before build..."; \
		./scripts/bump-build-number.sh $(LEVEL); \
	else \
		echo "🔢 Skipping bump (already bumped by release-all)."; \
	fi
	@$(MAKE) build-android
	@$(MAKE) build-appbundle
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Creating GitHub Release with Android APK          ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "📝 Updating version.json..."
	@./scripts/update-version-json.sh
	@echo ""
	@set -e; \
	NEW_VERSION="$$(grep '^version:' pubspec.yaml | sed 's/version: //' | tr -d '[:space:]')"; \
	echo "📦 Version: $$NEW_VERSION"; \
	echo ""; \
	if git rev-parse "v$$NEW_VERSION" >/dev/null 2>&1 || git ls-remote --exit-code --tags origin "v$$NEW_VERSION" >/dev/null 2>&1; then \
		echo "❌ Tag v$$NEW_VERSION already exists locally or on the remote — aborting before tagging."; \
		echo "   Run 'make release' again to bump to the next build number."; \
		exit 1; \
	fi; \
	echo "💾 Committing release-scoped changes..."; \
	git add $(RELEASE_GIT_PATHS); \
	if git diff --cached --quiet; then echo "No changes to commit"; else git commit -m "Release $$NEW_VERSION"; fi; \
	echo ""; \
	echo "🏷️  Creating git tag..."; \
	git tag -a "v$$NEW_VERSION" -m "Release $$NEW_VERSION"; \
	echo ""; \
	echo "🚀 Pushing to GitHub..."; \
	bash scripts/push_verified.sh HEAD "$$(git rev-parse --abbrev-ref HEAD)"; \
	git push origin "v$$NEW_VERSION"; \
	echo ""; \
	echo "📱 Creating GitHub Release..."; \
	command -v gh >/dev/null 2>&1 || { echo "❌ GitHub CLI not installed: the tag is pushed, the release was not created."; exit 1; }; \
	gh auth status >/dev/null 2>&1 || { echo "❌ GitHub CLI not authenticated: the tag is pushed, the release was not created."; exit 1; }; \
	if gh release view "v$$NEW_VERSION" >/dev/null 2>&1; then \
		echo "❌ Release v$$NEW_VERSION already exists: the local APK and AAB were not attached."; \
		exit 1; \
	fi; \
	gh release create "v$$NEW_VERSION" \
		--title "Release $$NEW_VERSION" \
		--notes "Release $$NEW_VERSION - $$(date +%Y-%m-%d)" \
		--target "$$(git rev-parse --abbrev-ref HEAD)" \
		build/app/outputs/flutter-apk/app-release.apk#flowgroove-android.apk \
		build/app/outputs/bundle/release/app-release.aab#aab; \
	echo "✅ GitHub Release created!"; \
	echo ""; \
	echo "╔═══════════════════════════════════════════════════════════╗"; \
	echo "║              🎉 Release Complete! 🎉                      ║"; \
	echo "╚═══════════════════════════════════════════════════════════╝"; \
	echo ""; \
	echo "📱 APK: build/app/outputs/flutter-apk/app-release.apk"; \
	echo "📦 AAB: build/app/outputs/bundle/release/app-release.aab"; \
	echo "🔗 Release: https://github.com/berlogabob/flutter-FlowGroove-app/releases/tag/v$$NEW_VERSION"; \
	echo ""

CURRENT_BRANCH := $(shell git rev-parse --abbrev-ref HEAD)

# =============================================================================
# UTILITIES
# =============================================================================

clean-exports:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Moving Chat Exports to Archive                    ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@./scripts/move-chat-exports.sh
	@echo ""

# Rollback production deployment
rollback-production:
	@echo ""
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║         Rolling Back Production Deployment                ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@if [ -f $(BACKUP_INFO_FILE) ]; then \
		BACKUP_DIR=$$(cat $(BACKUP_INFO_FILE)); \
		echo "📦 Latest backup: $$BACKUP_DIR"; \
		echo ""; \
		read -p "Use this backup for rollback? (y/N): " -n 1 -r; \
		echo ""; \
		if [[ $$REPLY =~ ^[Yy]$$ ]]; then \
			if [ -d "$$BACKUP_DIR" ]; then \
				echo "📤 Restoring from $$BACKUP_DIR..."; \
				source ./scripts/load-deploy-env.sh && \
				LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; mirror --reverse $$BACKUP_DIR/ .; bye"; \
				echo "✅ Rollback complete!"; \
				echo "🌐 Production restored to previous version"; \
			else \
				echo "❌ ERROR: Backup directory not found: $$BACKUP_DIR"; \
				exit 1; \
			fi; \
		else \
			echo "📦 Available backups:"; \
			ls -1 backup/production-*/ 2>/dev/null | sed 's/^/   /' || echo "   No backups found!"; \
			echo ""; \
			read -p "Enter backup directory to restore: " BACKUP_DIR; \
			if [ -d "$$BACKUP_DIR" ]; then \
				echo "📤 Restoring from $$BACKUP_DIR..."; \
				source ./scripts/load-deploy-env.sh && \
				LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; mirror --reverse $$BACKUP_DIR/ .; bye"; \
				echo "✅ Rollback complete!"; \
			else \
				echo "❌ ERROR: Backup directory not found: $$BACKUP_DIR"; \
				exit 1; \
			fi; \
		fi; \
	else \
		echo "📦 Available backups:"; \
		ls -1 backup/production-*/ 2>/dev/null | sed 's/^/   /' || echo "   No backups found!"; \
		echo ""; \
		read -p "Enter backup directory to restore: " BACKUP_DIR; \
		if [ -d "$$BACKUP_DIR" ]; then \
			echo "📤 Restoring from $$BACKUP_DIR..."; \
			source ./scripts/load-deploy-env.sh && \
			LFTP_PASSWORD="$$FTP_PASS" lftp -c "set cmd:fail-exit yes; set net:timeout 30; set net:max-retries 3; set ssl:verify-certificate $${FTP_SSL_VERIFY:-yes}; set ftp:ssl-allow yes; set ftp:ssl-protect-data yes; set ftp:ssl-protect-list yes; open --env-password --user '$$FTP_USER' $$FTP_HOST; cd $${FTP_DIR:-$(FTP_DIR_DEFAULT)}; mirror --reverse $$BACKUP_DIR/ .; bye"; \
			echo "✅ Rollback complete!"; \
		else \
			echo "❌ ERROR: Backup directory not found: $$BACKUP_DIR"; \
			exit 1; \
		fi; \
	fi
	@echo ""

help-env:
	@echo "╔═══════════════════════════════════════════════════════════╗"
	@echo "║      Setting Environment Variables for Deployment         ║"
	@echo "╚═══════════════════════════════════════════════════════════╝"
	@echo ""
	@echo "📋 PREVIEW / DEFAULT:"
	@echo ""
	@echo "  make deploy-pages  → GitHub Pages publish"
	@echo "  make deploy-test   → GitHub Pages Flutter-only publish"
	@echo "  make build-android → Android APK (demo config)"
	@echo "  make build-web     → Web build (demo config)"
	@echo ""
	@echo "  ✅ Firebase works (public key included)"
	@echo "  ⚠️  Spotify/Twitter disabled"
	@echo ""
	@echo "📝 For PRODUCTION (Hugo on FTP, app on Firebase Hosting):"
	@echo ""
	@echo "  cp .env.example .env"
	@echo "  cp .ftp-env.example .ftp-env   # optional override for FTP-only values"
	@echo "  edit placeholders in .env / .ftp-env"
	@echo "  optional: export FTP_SSL_VERIFY=no   # when direct-IP FTPS fallback is required"
	@echo ""
	@echo "  Then: make deploy-stable"
	@echo ""
	@echo "  deploy-stable runs a preflight gate:"
	@echo "    - validates local non-tracked env sources"
	@echo "    - blocks tracked web/config.js"
	@echo "    - blocks staged backup/archive/secret-bearing paths"
	@echo ""
