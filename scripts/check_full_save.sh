#!/usr/bin/env bash
# Fails when lib/ gets a new place that saves a stored song or band as a whole:
#   repository.updateSong(song) / updateBandSong / saveBand / saveBandToGlobal
#   doc.set(song.toJson()) without a merge
# Such a save puts back every field as this phone knew it and erases what
# someone else changed meanwhile. Use saveSongEdit, saveBandEdit,
# saveSetlistEdit, saveRehearsalEdit or savePatch
# (lib/repositories/doc_patch.dart): they save the changed fields only.
#
# shortcut: saveSong, saveSetlist and saveRehearsal also create new documents,
# so their calls are not looked at; upgrade when creating has its own method.
#
# Usage: scripts/check_full_save.sh [folder, default lib]
set -euo pipefail
cd "$(dirname "$0")/.."
folder="${1:-lib}"

# Today's places, "count file". This list may only shrink: never add to it or
# raise a number.
baseline='
1 lib/providers/auth/auth_provider.dart
2 lib/providers/song_form_provider.dart
2 lib/screens/metronome_screen.dart
5 lib/services/firestore_service.dart
'

found=$(find "$folder" -name '*.dart' ! -name '*.g.dart' ! -name '*.freezed.dart' -print0 |
  sort -z | xargs -0 perl -0777 -ne '
    s{//[^\n]*}{}g; # comments, keeping the line numbers
    while (/\.(?:updateSong|updateBandSong|saveBand|saveBandToGlobal)\s*\(
           |\.set\(\s*[\w.!]+\.toJson\w*\(\)\s*,?\s*\)/gx) {
      my $line = 1 + (substr($_, 0, $-[0]) =~ tr/\n//);
      print "$ARGV:$line\n";
    }')

fail=0
while read -r count file; do
  [ -n "$file" ] || continue
  allowed=$(awk -v f="$file" '$2 == f { print $1 }' <<<"$baseline")
  if [ "$count" -gt "${allowed:-0}" ]; then
    echo "$file: $count places save a whole document, ${allowed:-0} allowed:"
    grep -F "$file:" <<<"$found" | sed 's/^/  /'
    echo '  Save the changed fields only, see lib/repositories/doc_patch.dart.'
    fail=1
  fi
done < <(cut -d: -f1 <<<"$found" | uniq -c)

# A fixed place leaves the list, so that it cannot come back unseen.
if [ "$folder" = lib ]; then
  while read -r allowed file; do
    [ -n "$file" ] || continue
    count=$(grep -cF "$file:" <<<"$found" || true)
    if [ "$count" -lt "$allowed" ]; then
      echo "$file: only $count left, good. Lower its number in scripts/check_full_save.sh from $allowed to $count (remove the line at 0)."
      fail=1
    fi
  done <<<"$baseline"
fi

exit $fail
