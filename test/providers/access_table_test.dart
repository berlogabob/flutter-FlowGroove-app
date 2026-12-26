// The app's side of access_table.json: what the app offers a role is exactly
// what the table, and with it the rules, lets that role do.
//
// The rules side runs in functions/test/*-rules-access-table.test.js.

import 'dart:convert';
import 'dart:io';

import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/event_access.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/services/event_share_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/routed_test_harness.dart';

const _bandId = 'bandId';
const _event = (_bandId, 'setlistId');
const _ops = ['read', 'list', 'create', 'change', 'delete'];

final _band = Band(
  id: _bandId,
  name: 'Band',
  createdBy: 'admin',
  createdAt: DateTime(2026),
  memberUids: const ['viewer', 'editor', 'admin', 'demo'],
  editorUids: const ['editor'],
  adminUids: const ['admin', 'demo'],
);

/// The same names as in the "gates" of the table.
final _gates = <String, bool Function(ProviderContainer)>{
  'canEdit': (c) => c.read(canEditProvider),
  'notDemo': (c) => !c.read(isDemoUserProvider),
  'canEditBand': (c) => c.read(canEditBandProvider(_bandId)),
  'isBandAdmin': (c) => c.read(isBandAdminProvider(_bandId)),
  'canEditStage': (c) =>
      canEditArea(c.read(eventPermissionsProvider(_event)).access, 'stage'),
  // The rehearsal screen: a band you can open, and not as demo.
  'canVote': (c) =>
      !c.read(isDemoUserProvider) &&
      c.read(bandsProvider).requireValue.isNotEmpty,
};

/// Every path in a rules file that has an `allow`; personal data twice, as
/// your own and as somebody else's.
List<String> _rulePaths(String rules) {
  final text = rules.replaceAll(RegExp(r'//.*'), '');
  final open = <String?>[];
  final found = <String>{};
  for (final token in RegExp(
    r'\bmatch\s+(/\S+)\s*\{|\{|\}|\ballow\b',
  ).allMatches(text)) {
    if (token[0] == '}') {
      open.removeLast();
    } else if (token[0] == 'allow') {
      found.add(
        open.nonNulls
            .join()
            .replaceFirst('/databases/{database}/documents', '')
            .replaceFirst('/b/{bucket}/o', '')
            .substring(1),
      );
    } else {
      open.add(token[1]);
    }
  }
  return [
    for (final path in found)
      for (final kind in _kinds(path, text))
        if (kind.startsWith('users/{userId}'))
          for (final who in ['{self}', '{other}'])
            kind.replaceFirst('{userId}', who)
        else
          kind,
  ];
}

/// `match /{kind}/{id}` limited by `kind in [...]` is several kinds of data.
List<String> _kinds(String path, String rules) {
  final kind = RegExp(r'/\{(\w+)\}/\{\w+\}$').firstMatch(path)?[1];
  final names = kind == null
      ? null
      : RegExp('\\b$kind in \\[([^\\]]+)\\]').firstMatch(rules)?[1];
  if (names == null) return [path];
  return [
    for (final name in RegExp(r"'(\w+)'").allMatches(names))
      path.replaceFirst('{$kind}', name[1]!),
  ];
}

bool _covers(String row, String want) {
  final have = row.split('/');
  final need = want.split('/');
  if (need.last.endsWith('=**}')) return have.length >= need.length;
  return have.length == need.length &&
      Iterable<int>.generate(need.length).every(
        (i) =>
            need[i] == have[i] ||
            (need[i].startsWith('{') &&
                need[i] != '{self}' &&
                need[i] != '{other}'),
      );
}

void main() {
  final table = jsonDecode(
    File('access_table.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final groups = table['groups'] as Map<String, dynamic>;
  final everyone = (groups['everyone'] as List).cast<String>();
  final rows = [
    for (final store in ['database', 'files'])
      ...(table[store] as List).cast<Map<String, dynamic>>(),
  ];

  Set<String> rolesIn(Map<String, dynamic> row, String op) => {
    for (final name in (row[op] as List).cast<String>())
      ...((groups[name] as List?)?.cast<String>() ?? [name]),
  };

  Future<ProviderContainer> signedInAs(String role) async {
    final c = ProviderContainer(
      overrides: [
        appUserProvider.overrideWith(
          () => TestAppUserNotifier(
            AppUser(
              uid: role,
              accessRole: role == 'demo' ? 'demo' : 'member',
              createdAt: DateTime(2026),
            ),
          ),
        ),
        // The app only ever receives the bands the person is a member of.
        bandsProvider.overrideWith(
          (ref) => Stream.value([if (_band.memberUids.contains(role)) _band]),
        ),
        eventViewProvider.overrideWith(
          (ref, key) async => EventView(
            setlistId: key.$2,
            name: 'Gig',
            access: role == 'guest'
                ? const {EventArea.stage: EventAccessLevel.edit}
                : const {},
            canSuggest: role == 'guest',
          ),
        ),
      ],
    );
    addTearDown(c.dispose);
    c.listen(bandsProvider, (_, _) {});
    c.listen(eventPermissionsProvider(_event), (_, _) {});
    await c.read(bandsProvider.future);
    c.read(eventPermissionsProvider(_event));
    await pumpEventQueue();
    return c;
  }

  test('every row fills every column with known roles', () {
    for (final row in rows) {
      for (final op in _ops) {
        expect(row[op], isA<List<dynamic>>(), reason: '${row['what']}: $op');
        expect(everyone, containsAll(rolesIn(row, op)), reason: '$row');
      }
      final gates = row['gates'] as Map<String, dynamic>? ?? const {};
      expect(_ops, containsAll(gates.keys), reason: '${row['what']}');
      expect(
        _gates.keys,
        containsAll(gates.values.toSet()),
        reason: '${row['what']}',
      );
    }
  });

  for (final role in everyone) {
    test('the app offers $role what the table allows', () async {
      final c = await signedInAs(role);
      final wrong = <String>[
        for (final row in rows)
          for (final MapEntry(key: op, value: gate)
              in (row['gates'] as Map<String, dynamic>? ?? const {}).entries)
            if (_gates[gate]!(c) != rolesIn(row, op).contains(role))
              '${row['what']}: $op ($gate)',
      ];
      expect(wrong, isEmpty);
    });
  }

  test('every kind of data in the code has a row', () {
    final literal = RegExp(
      r'''\.collection(?:Group)?\(\s*['"](\w+)['"]'''
      r'''|(?:COLLECTION|_collectionName) = ['"](\w+)['"]''',
    );
    final file = RegExp(r'''\.ref\(\)\s*\.child\(\s*['"](\w+)''');
    final collections = <String>{};
    final folders = <String>{};
    for (final dir in ['lib', 'functions/src']) {
      for (final source in Directory(dir).listSync(recursive: true)) {
        if (source is! File || !source.path.contains(RegExp(r'\.(dart|js)$'))) {
          continue;
        }
        final code = source.readAsStringSync();
        collections.addAll(literal.allMatches(code).map((m) => m[1] ?? m[2]!));
        if (dir == 'lib') {
          folders.addAll(file.allMatches(code).map((m) => m[1]!));
        }
      }
    }
    // Guards the patterns above: they must keep finding the obvious ones.
    expect(collections, containsAll(['users', 'bands', 'votes']));
    expect(folders, containsAll(['lab_audio', 'profile_pictures']));

    Iterable<List<String>> paths(String store) => [
      for (final row in (table[store] as List).cast<Map<String, dynamic>>())
        for (final path in (row['paths'] as List).cast<String>())
          path.split('/'),
    ];
    expect({
      for (final path in paths('database'))
        for (var i = 0; i < path.length; i += 2) path[i],
    }, containsAll(collections));
    expect({
      for (final path in paths('files')) path.first,
    }, containsAll(folders));
  });

  // The suites in functions/test check this too, before a rules deploy.
  test('every kind of data in the rules has a row', () {
    List<String> missing(String store, String rules) => [
      for (final want in _rulePaths(rules))
        if (!(table[store] as List)
            .cast<Map<String, dynamic>>()
            .expand((row) => (row['paths'] as List).cast<String>())
            .any((path) => _covers(path, want)))
          want,
    ];
    final database = File('firestore.rules').readAsStringSync();
    final files = File('storage.rules').readAsStringSync();
    expect(missing('database', database), isEmpty);
    expect(missing('files', files), isEmpty);

    // And a new kind of data without a row is noticed.
    expect(
      missing(
        'database',
        database.replaceFirst(
          'match /metadata_cache/',
          'match /brand_new/{id} { allow read: if true; }\n'
              '    match /metadata_cache/',
        ),
      ),
      ['brand_new/{id}'],
    );
  });

  test('the table and the bot tests run before a deploy', () {
    final predeploy =
        ((jsonDecode(File('firebase.json').readAsStringSync())
                    as Map)['functions']
                as List)
            .cast<Map<String, dynamic>>()
            .expand((codebase) => codebase['predeploy'] as List)
            .join('\n');
    // The suites that need no emulator; the others run in the make targets.
    for (final suite in ['mcp', 'metadata', 'canonical', 'telegram']) {
      expect(predeploy, contains('run test:$suite"'.replaceAll('"', '')));
    }

    final scripts =
        (jsonDecode(File('functions/package.json').readAsStringSync())
                as Map)['scripts']
            as Map;
    expect(scripts['test:rules:run'], contains('test/firestore-rules-*'));
    expect(scripts['test:storage-rules'], contains('test/storage-rules-*'));

    final makefile = File('Makefile').readAsStringSync();
    String target(String name) =>
        makefile.split('\n$name:').last.split('\n\n').first;
    expect(target('deploy-rules'), contains('functions run test:rules'));
    expect(target('deploy-rules'), contains('run test:storage-rules'));
    expect(makefile, contains('npm --prefix functions test'));
  });
}
