// UX audit P1-4: a setlist entry can play its song in another key and tempo
// for one gig, without changing the song.
import 'package:flowgroove/models/gig_override.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final song = Song(
    id: 's1',
    title: 'Wonderwall',
    artist: 'Oasis',
    ourKey: 'F#m',
    ourBPM: 87,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
  Setlist setlist() => Setlist(
    id: 'set1',
    bandId: '',
    name: 'Friday',
    songIds: const ['s1'],
    items: const [SetlistItem(id: 'i1', songId: 's1')],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  test('an entry without an override plays the song as stored', () {
    const item = SetlistItem(id: 'i1', songId: 's1');
    expect(item.hasGigOverride, isFalse);
    expect(identical(item.applyGigOverride(song), song), isTrue);
  });

  test('key and BPM overrides apply separately', () {
    const keyOnly = SetlistItem(id: 'i1', songId: 's1', keyOverride: 'Em');
    expect(keyOnly.applyGigOverride(song).ourKey, 'Em');
    expect(keyOnly.applyGigOverride(song).ourBPM, 87);

    const bpmOnly = SetlistItem(id: 'i1', songId: 's1', bpmOverride: 92);
    expect(bpmOnly.applyGigOverride(song).ourKey, 'F#m');
    expect(bpmOnly.applyGigOverride(song).ourBPM, 92);
  });

  test('overrides round-trip through JSON and are left out when unset', () {
    const item = SetlistItem(
      id: 'i1',
      songId: 's1',
      keyOverride: 'Em',
      bpmOverride: 92,
    );
    final back = SetlistItem.fromJson(item.toJson());
    expect(back.keyOverride, 'Em');
    expect(back.bpmOverride, 92);
    expect(
      const SetlistItem(id: 'i1', songId: 's1').toJson().keys,
      isNot(contains('keyOverride')),
    );
  });

  test('withItemGigOverride sets and clears one entry', () {
    final set = setlist().withItemGigOverride('i1', key: 'Em', bpm: 92);
    expect(set.items.single.keyOverride, 'Em');
    expect(set.items.single.bpmOverride, 92);
    // Song ids are unchanged: an override is not a different song.
    expect(set.toJson()['songIds'], ['s1']);

    final cleared = set.withItemGigOverride('i1');
    expect(cleared.items.single.hasGigOverride, isFalse);
  });

  test('other item edits keep the override', () {
    final set = setlist().withItemGigOverride('i1', bpm: 92);
    final tuned = set.withItemTuningPreset('i1', 'dropD');
    expect(tuned.items.single.bpmOverride, 92);
  });
}
