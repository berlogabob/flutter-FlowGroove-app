import 'dart:async';

/// The pause a long render awaits after each small piece of work. It gives
/// way to the screen ([yieldHook]) only once 8 ms of work have gone by: a
/// browser makes every such wait last about 4 ms, too long for every note.
Future<void> Function() pacedPause(FutureOr<void> Function()? yieldHook) {
  final giveWay = yieldHook ?? () => Future<void>.delayed(Duration.zero);
  final work = Stopwatch()..start();
  return () async {
    if (work.elapsedMilliseconds < 8) return;
    await giveWay();
    work.reset();
  };
}
