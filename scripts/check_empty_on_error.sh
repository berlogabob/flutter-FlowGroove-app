#!/usr/bin/env bash
# Fails when lib/ gets a new place that shows a failed or loading list as empty:
#   ref.watch(songsProvider).value ?? []
#   ref.read(bandsProvider.future).onError((_, _) => [])
#   userAsync.when(..., error: (_, _) => Stream.value([]))
# Use AsyncList (lib/widgets/async_list.dart), or look at `hasFailed` first.
#
# Usage: scripts/check_empty_on_error.sh [folder, default lib]
set -euo pipefail
cd "$(dirname "$0")/.."
folder="${1:-lib}"

# Today's places, "count file". This list may only shrink: never add to it or
# raise a number.
baseline='
1 lib/screens/bands/band_setlists_screen.dart
1 lib/screens/bands/band_songs_screen.dart
2 lib/screens/bands/rehearsals/rehearsal_detail_screen.dart
1 lib/screens/bands/rehearsals/rehearsal_edit_screen.dart
1 lib/screens/practice_screen.dart
4 lib/screens/recorder_screen.dart
1 lib/screens/setlists/create_setlist_screen.dart
1 lib/screens/setlists/event_kit_editor_screen.dart
5 lib/screens/setlists/setlists_list_screen.dart
2 lib/screens/songs/song_lab_screen.dart
1 lib/screens/songs/song_page_screen.dart
4 lib/screens/songs/songs_list_screen.dart
3 lib/widgets/event_suggestions_inbox.dart
1 lib/widgets/live/live_now_card.dart
1 lib/widgets/live/live_roster.dart
1 lib/widgets/metronome/backing_sheet.dart
2 lib/widgets/metronome/song_library_block.dart
1 lib/widgets/unified_item/song_card_actions.dart
'

found=$(find "$folder" -name '*.dart' ! -name '*.g.dart' ! -name '*.freezed.dart' -print0 |
  sort -z | xargs -0 perl -0777 -ne '
    s{//[^\n]*}{}g; # comments, keeping the line numbers
    my $empty = qr/(?:const\s*)?(?:<[^;(){}]*>\s*)?\[\s*\]/;
    while (/\.(?:value|valueOrNull)\s*\?\?\s*$empty
           |\b(?:onError|catchError)\(\s*\([^()]*\)\s*=>\s*$empty
           |\berror:\s*\([^()]*\)\s*=>\s*(?:(?:const\s*)?Stream(?:<[^;(){}]*>)?\.value\(\s*)?$empty/gx) {
      my $line = 1 + (substr($_, 0, $-[0]) =~ tr/\n//);
      print "$ARGV:$line\n";
    }')

fail=0
while read -r count file; do
  [ -n "$file" ] || continue
  allowed=$(awk -v f="$file" '$2 == f { print $1 }' <<<"$baseline")
  if [ "$count" -gt "${allowed:-0}" ]; then
    echo "$file: $count places show a failed list as empty, ${allowed:-0} allowed:"
    grep -F "$file:" <<<"$found" | sed 's/^/  /'
    echo '  Use AsyncList (lib/widgets/async_list.dart) or check hasFailed.'
    fail=1
  fi
done < <(cut -d: -f1 <<<"$found" | uniq -c)

# A fixed place leaves the list, so that it cannot come back unseen.
if [ "$folder" = lib ]; then
  while read -r allowed file; do
    [ -n "$file" ] || continue
    count=$(grep -cF "$file:" <<<"$found" || true)
    if [ "$count" -lt "$allowed" ]; then
      echo "$file: only $count left, good. Lower its number in scripts/check_empty_on_error.sh from $allowed to $count (remove the line at 0)."
      fail=1
    fi
  done <<<"$baseline"
fi

exit $fail
