// An edit of a stored setlist writes the changed fields and nothing else.

import 'dart:async';

// Comes with flutter_test.
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/repositories/firestore_setlist_repository.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/two_phones.dart';

const _path = 'bands/band-1/setlists/sl1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final opened = Setlist(
    id: 'sl1',
    bandId: 'band-1',
    name: 'Club gig',
    items: const [
      SetlistItem(id: 'a', songId: 's1'),
      SetlistItem(id: 'b', songId: 's2'),
    ],
    songIds: const ['s1', 's2'],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  late FakeServer server;
  late FakePhone phone;
  late FirestoreSetlistRepository repository;

  setUp(() {
    deviceNetwork('wifi');
    server = FakeServer()..put(_path, opened.toJsonForSave());
    phone = FakePhone(server);
    repository = FirestoreSetlistRepository(firestore: phone, auth: signedIn());
  });

  Setlist stored() => Setlist.fromJson(server.docs[_path]!);
  Setlist withSong(Setlist base, String id) => base.copyWith(
    items: [
      ...base.items,
      SetlistItem(id: id, songId: 'song-$id'),
    ],
  );

  test('the write holds only the changed fields', () async {
    await repository.saveSetlistEdit(
      opened.copyWith(description: 'Notes'),
      original: opened,
    );
    expect(phone.writes.single.keys, {
      'description',
      'updatedAt',
      'rev',
      'revOf',
    });
  });

  test('a new date brings its clock, another edit leaves the clock', () async {
    final date = DateTime(2026, 7, 18, 19);
    server.docs[_path]!['eventUtcOffset'] = 1;
    await repository.saveSetlistEdit(
      opened.copyWith(description: 'Notes'),
      original: opened,
    );
    expect(server.docs[_path]!['eventUtcOffset'], 1);

    final dated = stored();
    await repository.saveSetlistEdit(
      dated.copyWith(eventDateTime: date),
      original: dated,
    );
    expect(
      server.docs[_path]!['eventUtcOffset'],
      date.timeZoneOffset.inMinutes,
    );
  });

  test('a field this version does not know stays', () async {
    server.docs[_path]!['fromNewerApp'] = 'kept';
    await repository.saveSetlistEdit(
      opened.copyWith(name: 'New'),
      original: opened,
    );
    expect(server.docs[_path]!['fromNewerApp'], 'kept');
    expect(stored().name, 'New');
  });

  test('a setlist stored without its id and band gets both', () async {
    server.docs[_path]!
      ..remove('id')
      ..remove('bandId');
    await repository.saveSetlistEdit(
      opened.copyWith(name: 'New'),
      original: opened,
    );
    expect(server.docs[_path]!['id'], 'sl1');
    expect(server.docs[_path]!['bandId'], 'band-1');
  });

  test('an old setlist with song ids only is merged too', () async {
    final old = Setlist(
      id: 'sl1',
      bandId: 'band-1',
      name: 'Old',
      songIds: const ['s1', 's2'],
      createdAt: DateTime(2024),
      updatedAt: DateTime(2024),
    );
    server.put(_path, {...old.toJsonForSave(), 'items': <Object>[]});
    final loaded = stored();
    server.docs[_path]!['eventLocation'] = 'Their venue';
    await repository.saveSetlistEdit(
      loaded.copyWith(items: loaded.effectiveItems.reversed.toList()),
      original: loaded,
    );
    expect(stored().songIds, ['s2', 's1']);
    expect(stored().eventLocation, 'Their venue');
  });

  test('in flight mode the edit is queued at once', () async {
    deviceNetwork('none');
    phone.online = false;
    unawaited(
      repository.saveSetlistEdit(
        opened.copyWith(description: 'Notes'),
        original: opened,
      ),
    );
    await pumpEventQueue();
    expect(phone.writes.single.keys, {
      'description',
      'updatedAt',
      'rev',
      'revOf',
    });
    phone.reconnect();
    expect(stored().description, 'Notes');
  });

  test('two quick offline edits of the song list are both kept', () async {
    phone.online = false;
    for (final id in ['c', 'd']) {
      unawaited(
        repository.saveSetlistEdit(withSong(opened, id), original: opened),
      );
    }
    await pumpEventQueue();
    phone.reconnect();
    expect(stored().items.map((i) => i.id).toSet(), {'a', 'b', 'c', 'd'});
  });

  test('one phone reorders offline, another adds a song: both stay', () async {
    server
      ..put(_path, {...opened.toJsonForSave(), 'rev': 1})
      ..checksRevision = true;
    phone
      ..sync()
      ..online = false;
    final other = FirestoreSetlistRepository(
      firestore: FakePhone(server),
      auth: signedIn('u2'),
    );
    final reorder = repository.saveSetlistEdit(
      opened.copyWith(items: opened.items.reversed.toList()),
      original: opened,
    );
    await pumpEventQueue();
    await other.saveSetlistEdit(withSong(opened, 'c'), original: opened);
    phone.reconnect();
    await reorder;
    expect(stored().items.map((i) => i.id).toSet(), {'a', 'b', 'c'});
    expect(stored().items.map((i) => i.id).where((id) => id != 'c'), [
      'b',
      'a',
    ]);
  });

  test('no answer from the server: queued after a few seconds', () {
    fakeAsync((async) {
      phone
        ..serverSilent = true
        ..online = false;
      unawaited(
        repository.saveSetlistEdit(
          opened.copyWith(description: 'Notes'),
          original: opened,
        ),
      );
      // Before the UI says "queued" at 10 s.
      async.elapse(const Duration(seconds: 8));
      expect(phone.writes, hasLength(1));
      phone.reconnect();
      async.flushMicrotasks();
      expect(stored().description, 'Notes');
    });
  });
}
