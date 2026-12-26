#!/usr/bin/env bash
# Fails when a file of the recording page has 900 lines or more. Move a part
# of it to a file of its own in lib/screens/practice_regions/.
#
# Usage: scripts/check_recording_page_size.sh [folder, default lib/screens]
set -euo pipefail
cd "$(dirname "$0")/.."
folder="${1:-lib/screens}"

fail=0
while IFS= read -r -d '' file; do
  lines=$(wc -l <"$file")
  if [ "$lines" -ge 900 ]; then
    echo "$file: $((lines)) lines, the limit is 899."
    fail=1
  fi
done < <(find "$folder"/practice_regions* -name '*.dart' -print0)
exit $fail
