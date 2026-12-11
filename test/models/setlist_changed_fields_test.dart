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
}
