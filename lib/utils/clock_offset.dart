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
}

/// Returns the clock offset derived from the sample with the smallest rttMs.
///
/// Add the result to the local wall-clock ms to get the server ms.
int pickOffset(List<ClockSample> samples) {
  if (samples.isEmpty) throw ArgumentError('Clock samples must not be empty');
  final best = samples.reduce((a, b) => b.rttMs < a.rttMs ? b : a);
  return best.serverMs - (best.sentMs + best.receivedMs) ~/ 2;
}
