#!/bin/bash
set -euo pipefail
# launchd gives a bare PATH (system python 3.9, no dart); take the user's login-shell PATH.
PATH="$(/bin/zsh -lc 'printf %s "$PATH"' 2>/dev/null || printf %s "$PATH")"
export PATH

root="$(cd "$(dirname "$0")/.." && pwd)"
doc="$root/design/flowgroove-screens.figcraft"
builder="$root/design/figcraft/build.py"
report="$root/design/render/docdrift.json"
readable="$root/design/render/docdrift.md"

cd "$root"
python3 "$builder" pull --file "$doc"
if python3 "$builder" docdrift --file "$doc"; then
  exit 0
fi

python3 - "$report" "$readable" <<'PY'
import json, pathlib, sys

source, target = map(pathlib.Path, sys.argv[1:])
data = json.loads(source.read_text())
lines = ["# FigCraft document drift", "", "Port these document changes to code or the screen spec:", ""]
lines.extend(f"- {item}" for item in data.get("differences", []))
if not data.get("differences"):
    lines.append("- Review the token differences reported in docdrift.json.")
target.parent.mkdir(parents=True, exist_ok=True)
target.write_text("\n".join(lines) + "\n")
PY

osascript -e 'display notification "FigCraft changes need porting to code; see design/render/docdrift.md" with title "FlowGroove design sync"' || true
exit 0
