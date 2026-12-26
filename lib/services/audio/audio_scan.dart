import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../models/audio_region.dart';
import 'audio_analysis.dart';
import 'song_structure.dart' show SongStructure, analyseStructureSteps;

typedef TempoScan = ({
  ({double bpm, int firstDownbeatMs})? tempo,
  List<double> envelope,
});

/// The scans of a whole recording (22.05 kHz), each made once and off the
/// screen's thread. [audioScan] is the one the app uses.
class AudioScan {
  /// Goes with the recording: it is kept as long as its samples are.
  final _done = Expando<Map<Object, Future<Object?>>>('scans');

  /// The tempo, and the onset envelope for [onsetsIn].
  Future<TempoScan> tempo(Int16List pcm, {double? hintBpm}) =>
      _once(pcm, ('tempo', hintBpm), _tempoSteps, (pcm, hintBpm));

  Future<List<({int ms, double strength})>> sections(
    Int16List pcm, {
    AudioGrid? grid,
  }) => _once(pcm, ('sections', _key(grid)), _sectionSteps, (pcm, grid));

  Future<SongStructure?> structure(Int16List pcm, AudioGrid grid) =>
      _once(pcm, ('structure', _key(grid)), structureSteps, (pcm, grid));

  Future<R> _once<M, R>(
    Int16List pcm,
    Object key,
    Iterable<R?> Function(M) steps,
    M message,
  ) async {
    final done = _done[pcm] ??= {};
    final scan = done[key] ??= run(steps, message);
    try {
      return await scan as R;
    } catch (_) {
      if (identical(done[key], scan)) done.remove(key)?.ignore();
      rethrow;
    }
  }

  /// The last of [steps].
  @protected
  Future<R> run<M, R>(Iterable<R?> Function(M) steps, M message) => kIsWeb
      ? runInPauses(steps(message))
      : compute(_last<M, R>, (steps, message));

  static String _key(AudioGrid? grid) => '${grid?.toJson()}';
}

/// Replaced by tests.
AudioScan audioScan = AudioScan();

/// A browser has one thread: works for 8 ms at a time (half a frame) and lets
/// the page draw and answer in between.
@visibleForTesting
Future<R> runInPauses<R>(Iterable<R?> steps) async {
  R? last;
  final worked = Stopwatch()..start();
  for (final step in steps) {
    last = step;
    if (worked.elapsedMilliseconds < 8) continue;
    await Future<void>.delayed(Duration.zero);
    worked.reset();
  }
  return last as R;
}

R _last<M, R>((Iterable<R?> Function(M), M) request) =>
    request.$1(request.$2).last as R;

Iterable<TempoScan?> _tempoSteps((Int16List, double?) request) sync* {
  final (pcm, hintBpm) = request;
  List<double>? envelope;
  for (envelope in onsetEnvelopeSteps(pcm)) {
    yield null;
  }
  ({double bpm, int firstDownbeatMs})? tempo;
  for (tempo in estimateGridSteps(
    pcm,
    22050,
    hintBpm: hintBpm,
    envelope: envelope,
  )) {
    yield null;
  }
  yield (tempo: tempo, envelope: envelope!);
}

Iterable<List<({int ms, double strength})>?> _sectionSteps(
  (Int16List, AudioGrid?) request,
) => sectionCutSteps(request.$1, 22050, grid: request.$2);

/// The Song Map's structure of the samples on the grid, its phrases counted
/// from where the band comes in after an opening in free time.
Iterable<SongStructure?> structureSteps((Int16List, AudioGrid) request) sync* {
  final (pcm, grid) = request;
  int? entryMs;
  for (entryMs in freeTimeEntrySteps(pcm, 22050, grid)) {
    yield null;
  }
  yield* analyseStructureSteps(pcm, 22050, grid, entryMs: entryMs);
}
