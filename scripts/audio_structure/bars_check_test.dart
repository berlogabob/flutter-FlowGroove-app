// Manual check, not part of the suite: the grid and the bars Analyze finds in real songs (ffmpeg on PATH).
// BARS_FILES="a.wav:b.mp3" BARS_OUT=dir flutter test scripts/audio_structure/bars_check_test.dart
// BARS_OUT is optional: it gets one json a song with the grid, to compare with another beat tracker.
// BARS_HINT is optional too: the BPM the song page would give, which picks the tempo's octave.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/audio_analysis.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final files = (Platform.environment['BARS_FILES'] ?? '').split(':').where((f) => f.isNotEmpty);
  final out = Platform.environment['BARS_OUT'];
  final hint = double.tryParse(Platform.environment['BARS_HINT'] ?? '');
  test('bars of real songs', () async {
    for (final f in files) {
      final name = f.split('/').last;
      final r = await Process.run('ffmpeg', ['-v', 'quiet', '-i', f, '-f', 's16le', '-ac', '1', '-ar', '22050', '-'],
          stdoutEncoding: null);
      final bytes = Uint8List.fromList(r.stdout as List<int>);
      final pcm = bytes.buffer.asInt16List(0, bytes.length ~/ 2);
      final found = estimateGrid(pcm, 22050, hintBpm: hint);
      if (found == null) {
        // ignore: avoid_print
        print('NO GRID $name');
        continue;
      }
      final grid = gridOfSong(pcm, found, pcm.length * 1000 ~/ 22050, hint);
      // The bars the song would get if it left the grid, used or not.
      final tracked = grid.bars ?? estimateBars(pcm, 22050, bpm: found.bpm);
      final fit = fitBeats(pcm, 22050, found.firstDownbeatMs / 1000, 60 / found.bpm);
      final lengths = [for (var i = 1; i < (tracked?.length ?? 0); i++) tracked![i] - tracked[i - 1]]..sort();
      // ignore: avoid_print
      print(
        'ONE ${found.bpm} @${found.firstDownbeatMs} ${fit == null ? 'rough' : 'fitted'}  '
        '${grid.bars == null ? 'KEPT' : 'BARS ${grid.bpm} @${grid.offsetMs}'}  '
        '${tracked == null ? 'tracker: nothing' : 'tracker: ${tracked.length} bars ${lengths.first}..${lengths.last} ms'}  $name',
      );
      if (out != null) {
        File('$out/$name.json').writeAsStringSync(
          jsonEncode({'bpm': found.bpm, 'firstDownbeatMs': found.firstDownbeatMs, 'kept': grid.bars == null, 'bars': tracked}),
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 20)));
}
