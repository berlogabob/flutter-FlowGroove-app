import 'pitch_analysis.dart';

/// The browser has no isolates: the analysis runs on the page's own thread.
class PitchWorker {
  bool _closed = false;

  Future<Map<String, Object?>?> analyse(Map<String, Object?> request) async {
    final clock = Stopwatch();
    final result = await Future(() {
      clock.start();
      return analysePitchFrame(request);
    });
    // shortcut: rests as long as it worked, so the screen gets half the
    // thread; move to a JavaScript worker if the browser still stutters.
    await Future<void>.delayed(clock.elapsed);
    return _closed ? null : result;
  }

  void close() => _closed = true;
}
