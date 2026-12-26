import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every website upload command stops at its first failed step', () {
    final uploads = File(
      'Makefile',
    ).readAsLinesSync().where((line) => line.contains('lftp -c')).toList();

    expect(uploads, isNotEmpty);
    for (final line in uploads) {
      expect(line, contains('lftp -c "set cmd:fail-exit yes;'));
    }
  });
}
