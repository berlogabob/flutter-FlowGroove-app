#!/usr/bin/env bash
# Exit 1 if a check result file holds a failed check, or no check at all.
# The checks record a failure and pass the test, so flutter drive exits 0.
# Self-check: scripts/check_failed.sh --self-test
set -uo pipefail
if [ "${1:-}" = --self-test ]; then
  t="$(mktemp)"; trap 'rm -f "$t"' EXIT
  for case in '0 [{"id":"A","status":"pass"},{"id":"B","status":"skip"}]' '1 [{"id":"A","status":"fail"}]' '1 []'; do
    printf '%s' "${case#* }" >"$t"
    "$0" "$t" >/dev/null 2>&1; got=$?
    [ "$got" = "${case%% *}" ] || { echo "self-test failed: $case gave $got"; exit 1; }
  done
  echo "check_failed: ok"; exit 0
fi
uv run python - "$1" <<'PY'
import json, sys
rows = json.load(open(sys.argv[1]))
failed = [row["id"] for row in rows if row["status"] == "fail"]
if failed or not rows:
    sys.exit(f"checks failed: {', '.join(failed) or 'none ran'}")
PY
