import 'dart:async';

import 'package:flowgroove/repositories/doc_patch.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/two_phones.dart' show FakePhone, FakeServer, deviceNetwork;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what changed', () {
    test('only fields with another content, also a cleared one', () {
      expect(
        changedFields(
          {
            'name': 'A',
            'text': 'old',
            'tags': ['x'],
            'kit': {
              'a': [1],
            },
          },
          {
            'name': 'B',
            'text': null,
            'tags': ['x'],
            'kit': {
              'a': [1],
            },
          },
        ),
        {'name': 'B', 'text': null},
      );
    });
    test('both sides changed it: only when they differ', () {
      expect(bothChanged('a', 'b', 'c'), isTrue);
      expect(bothChanged('a', 'b', 'b'), isFalse);
      expect(bothChanged('a', 'a', 'c'), isFalse);
      expect(bothChanged('a', 'b', 'a'), isFalse);
    });
    test('fields: a cleared one goes, an unknown one stays', () {
      expect(
        mergeFields(
          base: {'a': 1, 'b': 1},
          ours: {'a': 2},
          theirs: {'a': 1, 'b': 1, 'new': 1},
        ),
        {'a': 2, 'new': 1},
      );
    });
  });

  group('joining lists by id', () {
    // 'a1' is the entry with id a and value 1.
    List<Json> list(String entries) => [
      for (final e in entries.split(' '))
        if (e.isNotEmpty) {'id': e[0], 'v': e[1]},
    ];
    String join(
      String base,
      String ours,
      String theirs, {
      void Function(String)? onBothChanged,
      String? Function(Json)? sameAs,
    }) => mergeList(
      base: list(base),
      ours: list(ours),
      theirs: list(theirs),
      idOf: (e) => e['id'] as String,
      sameAs: sameAs,
      onBothChanged: onBothChanged,
    ).map((e) => '${e['id']}${e['v']}').join(' ');

    test('both added: each stays next to the one it followed', () {
      expect(join('a1 b1', 'a1 x1 b1', 'a1 b1 y1'), 'a1 x1 b1 y1');
      expect(join('a1', 'x1 a1', 'a1 y1'), 'x1 a1 y1');
      expect(join('', 'x1', 'y1'), 'y1 x1');
    });
    test('removed by either side is gone, also when the other edited it', () {
      expect(join('a1 b1 c1', 'b1 c1', 'a1 b1'), 'b1');
      expect(join('a1 b1', 'b1', 'a2 b1'), 'b1');
    });
    test('the order is ours if we moved something, else theirs', () {
      expect(join('a1 b1 c1', 'c1 a1 b1', 'a1 b2 c1'), 'c1 a1 b2');
      expect(join('a1 b1 c1', 'a2 b1 c1', 'c1 b1 a1'), 'c1 b1 a2');
    });
    test('the same thing added by both is kept once', () {
      expect(
        join('a1', 'a1 x7', 'a1 y7', sameAs: (e) => e['v'] as String),
        'a1 y7',
      );
    });
    test('the same field of one entry: told, and ours stays', () {
      final told = <String>[];
      expect(join('a1 b1', 'a2 b2', 'a3 b1', onBothChanged: told.add), 'a2 b2');
      expect(told, ['v']);
    });
    test('entries without an id are told apart by their order', () {
      expect(join('-1 -1', '-1 -2', '-3 -1'), '-3 -2');
    });
    test('plain names', () {
      expect(mergeNames(['a', 'b'], ['b', 'c'], ['a', 'b', 'd']), [
        'b',
        'd',
        'c',
      ]);
    });
  });

  group('saving', () {
    const path = 'things/t1';
    late FakeServer server;
    late FakePhone phone;

    setUp(() {
      deviceNetwork('wifi');
      server = FakeServer()..put(path, {'text': 'old', 'place': 'here'});
      phone = FakePhone(server);
    });

    Future<void> save(
      String text, {
      String from = 'old',
      Json? restore,
      FakePhone? on,
    }) => savePatch(
      doc: (on ?? phone).collection('things').doc('t1'),
      account: 'u1',
      changes: (_) => {'text': text},
      ask: AskAboutTexts(
        const {'text': 'text'},
        before: {'text': from},
        after: {'text': text},
      ),
      restore: restore,
    );

    test('a clash writes nothing; the same edit again replaces', () async {
      server.docs[path]!['text'] = 'theirs';
      await expectLater(save('mine'), throwsA(isA<EditClash>()));
      expect(phone.writes, isEmpty);
      await save('mine');
      expect(server.docs[path]!['text'], 'mine');
    });
    test('it asks again when they changed the text once more', () async {
      server.docs[path]!['text'] = 'theirs';
      await expectLater(save('mine'), throwsA(isA<EditClash>()));
      server.docs[path]!['text'] = 'newer';
      await expectLater(save('mine'), throwsA(isA<EditClash>()));
      expect(server.docs[path]!['text'], 'newer');
    });
    test(
      'the number counts from none, and names what it is based on',
      () async {
        await save('one');
        expect(server.docs[path], containsPair('rev', 1));
        expect(server.docs[path], containsPair('revOf', null));
        await save('two', from: 'one');
        expect(server.docs[path], containsPair('rev', 2));
        expect(server.docs[path], containsPair('revOf', 1));
        expect(server.docs[path]!['place'], 'here');
      },
    );
    test('a deleted document: an error, or written again', () async {
      server.docs.clear();
      await expectLater(save('mine'), throwsException);
      await save('mine', restore: {'text': 'mine', 'place': 'here'});
      expect(server.docs[path], {'text': 'mine', 'place': 'here'});
    });
    test('a server that checks the number: a late text is asked about, not '
        'saved over theirs', () async {
      server
        ..checksRevision = true
        ..docs[path]!['rev'] = 1;
      phone
        ..sync()
        ..online = false;
      final late = expectLater(save('mine'), throwsA(isA<EditClash>()));
      await pumpEventQueue();
      await save('theirs', on: FakePhone(server));
      phone.reconnect();
      await late;
      expect(server.docs[path]!['text'], 'theirs');
    });
    test(
      'two late edits: the second is not taken for a "yes, replace"',
      () async {
        server
          ..checksRevision = true
          ..docs[path]!['rev'] = 1;
        phone
          ..sync()
          ..online = false;
        final late = [
          expectLater(save('first'), throwsA(isA<EditClash>())),
          expectLater(save('second'), throwsA(isA<EditClash>())),
        ];
        await pumpEventQueue();
        // One edit, so the number is what the first late one would have made it
        // if it only went up by one.
        await save('theirs', on: FakePhone(server));
        phone.reconnect();
        await Future.wait(late);
        expect(server.docs[path]!['text'], 'theirs');
      },
    );
    test('two late edits are made again in their order', () async {
      server
        ..checksRevision = true
        ..docs[path]!['rev'] = 1;
      phone
        ..sync()
        ..online = false;
      final late = [save('first'), save('second')];
      await pumpEventQueue();
      await savePatch(
        doc: FakePhone(server).collection('things').doc('t1'),
        account: 'u2',
        changes: (_) => {'place': 'there'},
      );
      phone.reconnect();
      await Future.wait(late);
      expect(server.docs[path], containsPair('text', 'second'));
      expect(server.docs[path], containsPair('place', 'there'));
    });
  });
}
