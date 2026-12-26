/// A clock sample pairing the local timestamps with the server timestamp.
class ClockSample {
  const ClockSample({
    required this.sentMs,
    required this.serverMs,
    required this.receivedMs,
  });

  /// Local ms when the sample was sent.
  final int sentMs;

  /// Server ms for the sample.
  final int serverMs;

  /// Local ms when the sample was received.
  final int receivedMs;

  /// Round-trip time: the local receive minus the local send.
  int get rttMs => receivedMs - sentMs;

  /// Add this to the local ms to get the server ms.
  int get offsetMs => serverMs - (sentMs + receivedMs) ~/ 2;
}

/// The sample with the smallest rttMs: its offset is the most exact one.
ClockSample pickSample(List<ClockSample> samples) {
  if (samples.isEmpty) throw ArgumentError('Clock samples must not be empty');
  return samples.reduce((a, b) => b.rttMs < a.rttMs ? b : a);
}

/// The offset of [pickSample].
int pickOffset(List<ClockSample> samples) => pickSample(samples).offsetMs;

/// A clock in ms that starts at the wall clock and from then on only counts:
/// when the phone corrects its time or the user changes it, it does not jump.
int Function() steadyClock({DateTime Function() wall = DateTime.now}) {
  final startMs = wall().millisecondsSinceEpoch;
  final watch = Stopwatch()..start();
  return () => startMs + watch.elapsedMilliseconds;
}
