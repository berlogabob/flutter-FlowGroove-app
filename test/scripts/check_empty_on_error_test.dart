import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const script = 'scripts/check_empty_on_error.sh';

  test('no new place in the app shows a failed list as empty', () async {
    final result = await Process.run('bash', [script]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  test('reports each new place at its line', () async {
    const source = '''
final a = ref.watch(songsProvider).value ?? []; // expect
final b = ref.watch(songsProvider).asData?.value ?? const <Song>[]; // expect
final c = ref.read(songsProvider).value ?? // expect
    const [];
final d = await ref.read(p.future).onError((_, _) => []); // expect
final e = account.when(
  data: load,
  error: (error, stack) => Stream.value([]), // expect
);
// final f = ref.watch(songsProvider).value ?? [];
final g = song.tags ?? [];
final h = ref.watch(songsProvider).value ?? other;
''';
    final folder = await Directory.systemTemp.createTemp('empty_on_error_');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/bad.dart');
    await file.writeAsString(source);

    final result = await Process.run('bash', [script, folder.path]);
    final output = result.stdout as String;
    expect(result.exitCode, 1, reason: '$output${result.stderr}');
    final lines = source.split('\n');
    expect(
      RegExp(
        r'bad\.dart:(\d+)$',
        multiLine: true,
      ).allMatches(output).map((match) => int.parse(match.group(1)!)),
      [
        for (final (index, line) in lines.indexed)
          if (line.endsWith('// expect')) index + 1,
      ],
    );
  });
}
