import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const script = 'scripts/check_recording_page_size.sh';

  test('every file of the recording page is under 900 lines', () async {
    final result = await Process.run('bash', [script]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  test('reports a file of 900 lines, in subfolders too', () async {
    final folder = await Directory.systemTemp.createTemp('page_size_');
    addTearDown(() => folder.delete(recursive: true));
    Future<void> write(String name, int lines) async {
      final file = File('${folder.path}/$name');
      await file.create(recursive: true);
      await file.writeAsString('//\n' * lines);
    }

    await write('practice_regions_screen.dart', 899);
    await write('practice_regions/song_map/long.dart', 900);
    await write('other_screen.dart', 2000);
    final result = await Process.run('bash', [script, folder.path]);
    final output = result.stdout as String;
    expect(result.exitCode, 1, reason: '$output${result.stderr}');
    expect(output.trim().split('\n'), hasLength(1));
    expect(output, contains('long.dart: 900 lines'));
  });
}
