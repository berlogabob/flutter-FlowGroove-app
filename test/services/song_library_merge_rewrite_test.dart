// Song merge rewrites setlists that pointed at the duplicate. Breaks carry no
// song id, so a "dedupe every song id" pass used to delete every break after
// the first one.

import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/services/song_library_merge_service.dart';
import 'package:flutter_test/flutter_test.dart';

Setlist _setlist(List<SetlistItem> items) => Setlist(
  id: 's1',
  bandId: '',
  name: 'Gig',
  items: items,
  songIds: [
    for (final item in items)
      if (!item.isBreak) item.songId,
  ],
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
);

void main() {
  test('keeps every break divider', () {
    final rewritten = SongLibraryMergeService.rewriteSetlistForMerge(
      _setlist([
        const SetlistItem(id: 'a', songId: 'dup'),
        SetlistItem.breakItem(id: 'b1', breakType: 'break'),
        const SetlistItem(id: 'c', songId: 'other'),
        SetlistItem.breakItem(id: 'b2', breakType: 'encore'),
        const SetlistItem(id: 'd', songId: 'third'),
      ]),
      duplicateIds: {'dup'},
      keeperId: 'keeper',
    );

    expect(rewritten.items.map((i) => i.id), ['a', 'b1', 'c', 'b2', 'd']);
    expect(rewritten.items.first.songId, 'keeper');
  });

  test('collapses only the merged song, not a deliberate repeat', () {
    final rewritten = SongLibraryMergeService.rewriteSetlistForMerge(
      _setlist(const [
        SetlistItem(id: 'a', songId: 'keeper'),
        SetlistItem(id: 'b', songId: 'reprise'),
        SetlistItem(id: 'c', songId: 'dup'),
        SetlistItem(id: 'd', songId: 'reprise'),
      ]),
      duplicateIds: {'dup'},
      keeperId: 'keeper',
    );

    expect(rewritten.items.map((i) => i.id), ['a', 'b', 'd']);
    expect(rewritten.songIds, ['keeper', 'reprise', 'reprise']);
  });
}
