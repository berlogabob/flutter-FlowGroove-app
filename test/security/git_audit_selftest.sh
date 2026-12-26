#!/bin/bash
# Proves that git_audit_test.sh fails on a planted secret. Run by hand:
#   bash test/security/git_audit_selftest.sh
set -e
AUDIT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/git_audit_test.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fake() { printf "%$1s" '' | tr ' ' 'a'; }
# expect <exit code> <file> <line>
expect() {
    rm -rf "$TMP/repo"
    mkdir -p "$TMP/repo/test/security" "$TMP/repo/web" "$TMP/repo/$(dirname "$2")"
    cp "$AUDIT" "$TMP/repo/test/security/"
    printf '.env\nweb/config.js\nenv.json\n' > "$TMP/repo/.gitignore"
    echo 'FTP_HOST=REPLACE_ME_FTP_HOST' > "$TMP/repo/.env.example"
    touch "$TMP/repo/web/config.template.js"
    printf '%s\n' "$3" > "$TMP/repo/$2"
    git -C "$TMP/repo" init -q
    git -C "$TMP/repo" add -A
    local got=0
    bash "$TMP/repo/test/security/git_audit_test.sh" > "$TMP/out" 2>&1 || got=$?
    if [ "$got" != "$1" ]; then
        echo "FAIL: $2 gave exit $got, wanted $1"; cat "$TMP/out"; exit 1
    fi
}

expect 0 lib/a.dart 'const a = 1;'
expect 1 lib/a.dart "const t = 'ghp_$(fake 36)';"
expect 1 test/a.dart "const t = 'sk-$(fake 48)';"
expect 1 docs/notes.md "key AIza""Sy$(fake 33)"
expect 0 lib/firebase_options.dart "const k = 'AIza""Sy$(fake 33)';"
expect 1 .env.local.example 'FTP_HOST=ftp.example.com'
expect 1 test/HOWTO.md '  FTP_USER=somebody'
expect 0 test/HOWTO.md '  FTP_PASS=<your_password>'
echo "git_audit_selftest: ok"
