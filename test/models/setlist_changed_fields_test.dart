// The setlist edit form writes only changed fields, so a bandmate's change to
// a field this user did not touch survives the save.

import 'package:flowgroove/models/setlist.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final original = Setlist(
    id: 's1',
    bandId: 'b1',
    name: 'Gig',
    eventLocation: 'Old venue',
    items: const [
      SetlistItem(id: 'a', songId: 'x'),
      SetlistItem(id: 'b', songId: 'y'),
    ],
    songIds: const ['x', 'y'],
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );

  test('only the edited field and updatedAt are written', () {
    final edited = original.copyWith(
      eventLocation: 'New venue',
      updatedAt: DateTime(2025),
    );
    final fields = edited.changedFieldsSince(original);
    expect(fields.keys.toSet(), {'eventLocation', 'updatedAt'});
    expect(fields['eventLocation'], 'New venue');
  });

  test('a reorder writes items and songIds', () {
    final edited = original.copyWith(
      items: const [
        SetlistItem(id: 'b', songId: 'y'),
        SetlistItem(id: 'a', songId: 'x'),
      ],
      updatedAt: DateTime(2025),
    );
    final fields = edited.changedFieldsSince(original);
    expect(fields.keys.toSet(), {'items', 'songIds', 'updatedAt'});
    expect(fields['songIds'], ['y', 'x']);
  });

  test('never carries eventKit', () {
    final fields = original
        .copyWith(updatedAt: DateTime(2025))
        .changedFieldsSince(original);
    expect(fields.keys, isNot(contains('eventKit')));
  });

  test('rebasedOn keeps a bandmate change to a field this edit left alone', () {
    // This user fixes the venue; meanwhile a bandmate reordered the songs.
    final edited = original.copyWith(
      eventLocation: 'New venue',
      updatedAt: DateTime(2025),
    );
    final latest = original.copyWith(
      items: const [
        SetlistItem(id: 'b', songId: 'y'),
        SetlistItem(id: 'a', songId: 'x'),
      ],
      songIds: const ['y', 'x'],
      updatedAt: DateTime(2024, 6),
    );

    final toSave = edited.rebasedOn(latest, original: original);

    expect(toSave.eventLocation, 'New venue');
    expect(toSave.items.map((i) => i.id), ['b', 'a']);
    expect(toSave.updatedAt, DateTime(2025));
  });

  group('mergeItems: both editors changed the running order', () {
    const a = SetlistItem(id: 'a', songId: 'x');
    const b = SetlistItem(id: 'b', songId: 'y');
    const c = SetlistItem(id: 'c', songId: 'z');
    const base = [a, b, c];
    List<String> ids(List<SetlistItem> items) => [for (final i in items) i.id];

    test('a song each side added is kept, next to where it was added', () {
      const mine = SetlistItem(id: 'm', songId: 'mine');
      const theirs = SetlistItem(id: 't', songId: 'theirs');
      final merged = Setlist.mergeItems(
        base: base,
        ours: const [a, mine, b, c],
        theirs: const [a, b, c, theirs],
      );
      expect(ids(merged), ['a', 'm', 'b', 'c', 't']);
    });

    test('a removal on either side stays removed', () {
      const added = SetlistItem(id: 'n', songId: 'new');
      final merged = Setlist.mergeItems(
        base: base,
        ours: const [a, c, added],
        theirs: const [a, b],
      );
      expect(ids(merged), ['a', 'n']);
    });

    test('this edit reordered: its order wins, their addition is kept', () {
      const added = SetlistItem(id: 't', songId: 'theirs');
      final merged = Setlist.mergeItems(
        base: base,
        ours: const [c, b, a],
        theirs: const [a, added, b, c],
      );
      expect(ids(merged), ['c', 'b', 'a', 't']);
    });

    test('they reordered: their order wins, this addition is kept', () {
      const added = SetlistItem(id: 'm', songId: 'mine');
      final merged = Setlist.mergeItems(
        base: base,
        ours: const [a, b, added, c],
        theirs: const [c, a, b],
      );
      expect(ids(merged), ['c', 'a', 'b', 'm']);
    });

    test('the same song added on both sides is kept once', () {
      final merged = Setlist.mergeItems(
        base: base,
        ours: const [
          a,
          b,
          c,
          SetlistItem(id: 'm', songId: 'same'),
        ],
        theirs: const [
          a,
          b,
          c,
          SetlistItem(id: 't', songId: 'same'),
        ],
      );
      expect(ids(merged), ['a', 'b', 'c', 't']);
    });

    test('an item edit is kept from whichever side made it', () {
      final merged = Setlist.mergeItems(
        base: base,
        ours: [
          a.copyWith(performerIds: ['p1']),
          b,
          c,
        ],
        theirs: [
          a,
          b.copyWith(performerIds: ['p2']),
          c,
          a.copyWith(id: 'd'),
        ],
      );
      expect(ids(merged), ['a', 'b', 'c', 'd']);
      expect(merged[0].performerIds, ['p1']);
      expect(merged[1].performerIds, ['p2']);
    });

    test('rebasedOn merges the running order and keeps songIds in step', () {
      final edited = original.copyWith(
        items: const [
          SetlistItem(id: 'a', songId: 'x'),
          SetlistItem(id: 'b', songId: 'y'),
          SetlistItem(id: 'm', songId: 'mine'),
        ],
        updatedAt: DateTime(2025),
      );
      final latest = original.copyWith(
        items: const [
          SetlistItem(id: 't', songId: 'theirs'),
          SetlistItem(id: 'a', songId: 'x'),
          SetlistItem(id: 'b', songId: 'y'),
        ],
        updatedAt: DateTime(2024, 6),
      );

      final toSave = edited.rebasedOn(latest, original: original);

      expect(ids(toSave.items), ['t', 'a', 'b', 'm']);
      expect(toSave.songIds, ['theirs', 'x', 'y', 'mine']);
      expect(toSave.toJsonForSave()['songIds'], ['theirs', 'x', 'y', 'mine']);
    });
  });
}
