import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const script = 'scripts/check_full_save.sh';

  test('no new place in the app saves a whole stored document', () async {
    final result = await Process.run('bash', [script]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  test('reports each new place at its line', () async {
    const source = '''
await repo.updateSong(song, uid: uid); // expect
await ref.read(songRepositoryProvider).updateBandSong(song, id); // expect
await service.saveBandToGlobal(band); // expect
await service
    .saveBand(band); // expect
await doc.set(song.toJson()); // expect
await doc.set(song.toJson(), SetOptions(merge: true));
await repo.saveSongEdit(song, original: opened);
await service.saveBandEdit(band, original: opened);
await service.saveBandBatch(band);
// await repo.updateSong(song);
''';
    final folder = await Directory.systemTemp.createTemp('full_save_');
    addTearDown(() => folder.delete(recursive: true));
    await File('${folder.path}/bad.dart').writeAsString(source);

    final result = await Process.run('bash', [script, folder.path]);
    final output = result.stdout as String;
    expect(result.exitCode, 1, reason: '$output${result.stderr}');
    expect(
      RegExp(
        r'bad\.dart:(\d+)$',
        multiLine: true,
      ).allMatches(output).map((match) => int.parse(match.group(1)!)),
      [
        for (final (index, line) in source.split('\n').indexed)
          if (line.endsWith('// expect')) index + 1,
      ],
    );
  });
}
