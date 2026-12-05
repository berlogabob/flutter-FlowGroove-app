#!/usr/bin/env bash
# Where is a plan run? Usage: scripts/plan_status.sh [plan dir] [worktree]
P="${1:-/Users/berloga/Documents/GitHub/flutter_repsync_app/docs/plans/live-session}"
WT="${2:-/Users/berloga/Documents/GitHub/flutter_repsync_live}"
pgrep -fl 'plan_run' >/dev/null && echo "RUNNER: alive ($(pgrep -fl 'pi-run|codex exec' | head -1 | cut -c1-80))" || echo "RUNNER: not running"
[ -f "$P/STATUS.md" ] && { grep -cE '\| done \|' "$P/STATUS.md" | sed 's/^/done: /'; grep -cE '\| (stuck|failed) \|' "$P/STATUS.md" | sed 's/^/stuck+failed: /'; grep -cE '\| pending \|' "$P/STATUS.md" | sed 's/^/pending: /'; cat "$P/STATUS.md"; }
echo "--- last ledger lines"; tail -n 5 "$P/ledger.jsonl" 2>/dev/null | cut -c1-260
echo "--- last commits"; git -C "$WT" log --oneline -n 5
