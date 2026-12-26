#!/usr/bin/env bash
# Post-deployment health check for flowgroove.app.
#
# Keep this logic outside the Makefile: GNU Make executes recipe lines that
# contain $(MAKE) even during `make -n`, which can turn CI dry-runs into real
# production health checks or rollbacks.

set -euo pipefail

BACKUP_INFO_FILE="${BACKUP_INFO_FILE:-/tmp/flowgroove-latest-backup.txt}"

rollback() {
  echo "🚨 Auto-rollback initiated..."
  make auto-rollback
}

echo ""
echo "╔═══════════════════════════════════════════════════════════╗"
echo "║         Running Post-Deployment Health Check              ║"
echo "╚═══════════════════════════════════════════════════════════╝"
echo ""
echo "🔍 Checking production site..."
sleep 5  # Wait for CDN propagation.

# Bounded: a server that stops answering must not hold the deploy before a rollback.
fetch() { curl -f -s --connect-timeout 10 --max-time 30 "$@"; }

echo "📊 Checking Hugo landing page..."
if fetch https://flowgroove.app/ > /dev/null; then
  echo "✅ Hugo landing page is accessible"
else
  echo "❌ ERROR: Hugo landing page is not accessible!"
  rollback
  exit 1
fi

echo "📊 Checking Flutter app..."
if fetch https://flowgroove.app/app/ > /dev/null; then
  echo "✅ Flutter app is accessible"
else
  echo "❌ ERROR: Flutter app is not accessible!"
  rollback
  exit 1
fi

echo "📊 Checking config.js..."
# The app lives on app.flowgroove.app; flowgroove.app/app/ is only a redirect page.
if fetch https://app.flowgroove.app/config.js | grep -q "FIREBASE_API_KEY"; then
  echo "✅ config.js is present and valid"
else
  echo "❌ ERROR: config.js missing or invalid!"
  # The app is on Firebase Hosting; auto-rollback restores only the FTP site.
  echo "🚨 The app was NOT rolled back. Do it by hand: Firebase console > Hosting > release history > Rollback."
  exit 1
fi

echo "📊 Checking sensitive files..."
if fetch https://flowgroove.app/.env > /dev/null; then
  echo "❌ ERROR: Sensitive .env is publicly accessible!"
  rollback
  exit 1
else
  echo "✅ Sensitive .env is not publicly accessible"
fi

echo "✅ Health check passed"
echo ""
BACKUP_DIR="$(cat "$BACKUP_INFO_FILE" 2>/dev/null || echo 'N/A')"
echo "💾 Backup retained at: $BACKUP_DIR"
echo "   (for manual rollback if issues discovered later)"
echo ""
