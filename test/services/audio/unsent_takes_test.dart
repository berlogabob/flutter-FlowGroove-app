import 'dart:io';
import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/services/audio/unsent_takes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  setUp(() async => root = await Directory.systemTemp.createTemp('unsent'));
  tearDown(() => root.delete(recursive: true));

  UnsentTake take({String id = 'a', String uid = 'u1'}) => UnsentTake(
    id: id,
    uid: uid,
    songId: '_inbox',
    ext: 'aac',
    createdAt: DateTime(2026, 7, 16),
    title: 'Bridge riff',
    notes: '00:01 go',
    peaks: const [1, 2],
    peaksRms: true,
    regions: const [
      AudioRegion(id: 'r', name: 'Intro', startMs: 0, endMs: 900),
    ],
  );

  UnsentTakes open() => UnsentTakes(directory: () async => root);

  test('a kept take and its audio are there after a restart', () async {
    await open().keep(take(), Uint8List.fromList([1, 2, 3]));

    final again = open();
    final found = (await again.of('u1')).single;
    expect(found.toJson(), take().toJson());
    expect(await again.bytesOf(found), [1, 2, 3]);
    expect(await again.of('someone else'), isEmpty);
  });

  test('the upload is remembered, and a removed take leaves no file', () async {
    final store = open();
    await store.keep(take(), Uint8List.fromList([1]));
    await store.keep(take(id: 'b'), Uint8List.fromList([2]));
    await store.update(take().uploadedTo('https://example.test/a'));

    final restarted = open();
    expect(
      (await restarted.of('u1')).firstWhere((t) => t.id == 'a').url,
      'https://example.test/a',
    );
    await restarted.remove('a');
    expect((await open().of('u1')).single.id, 'b');
    expect(
      root.listSync().map((f) => f.uri.pathSegments.last),
      unorderedEquals(['b.aac', 'b.json']),
    );
  });

  test('without a disk the take is held in memory', () async {
    final store = UnsentTakes(directory: () async => null);
    await store.keep(take(), Uint8List.fromList([4]));
    expect((await store.of('u1')).single.id, 'a');
    expect(await store.bytesOf(take()), [4]);
    await store.remove('a');
    expect(await store.of('u1'), isEmpty);
  });

  test('a take cannot be claimed twice', () {
    final store = open();
    expect(store.claim(['a', 'b']), isTrue);
    expect(store.claim(['b']), isFalse);
    store.release(['a', 'b']);
    expect(store.claim(['b']), isTrue);
  });
}
