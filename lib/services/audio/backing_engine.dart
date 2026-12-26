import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show MethodCall;

/// Whether this platform can play backing tracks. The others (iPhone, iPad,
/// Mac) have no engine for them, so the launchpad pads are not shown there.
bool get playsBacking =>
    kIsWeb || defaultTargetPlatform == TargetPlatform.android;

class BackingStems {
  const BackingStems({
    required this.stems,
    required this.names,
    required this.sampleRate,
    required this.renderBpm,
    required this.ticksPerBar,
    required this.intervalMicros,
    this.channels,
    this.barStarts,
  });

  /// One buffer per stem; a stem with more than one channel is interleaved.
  final List<Int16List> stems;
  final List<String> names;
  final int sampleRate;
  final double renderBpm;
  final int ticksPerBar;
  final int intervalMicros;

  /// Channels of each stem, or null when every stem is mono. Only an engine
  /// that says it plays stereo is given anything else.
  final List<int>? channels;

  /// Where bar 0, 1, 2 ... starts in the stems, in seconds, when the bars are
  /// not all one length (a song recorded without a click); null when they
  /// are. Only an engine whose click follows the song is given this.
  final List<double>? barStarts;
}

/// cancel drops a still-queued command; its token is in BackingCommand.fromBar.
enum BackingKind { launch, stop, cancel }

class BackingCommand {
  const BackingCommand({
    required this.token,
    required this.kind,
    required this.atBar,
    this.fromBar = 0,
    this.bars = 0,
    this.loop = true,
  });

  final int token;
  final BackingKind kind;
  final int fromBar;
  final int bars;
  final bool loop;
  final int atBar;
}

enum BackingStateKind { queued, playing, stopped }

class BackingState {
  const BackingState(this.token, this.kind, this.bar);

  final int token;
  final BackingStateKind kind;
  final int bar;
}

/// Set by the Android engine; the click client forwards native backing calls here.
Future<void> Function(MethodCall call)? backingNativeSink;

/// What the web backing engine needs from the click engine: its AudioContext
/// (an Object so this file stays platform-free), the transport bar time and bpm.
typedef BackingWebHooks = ({
  Object? context,
  double Function(int) barTimeSeconds,
  double Function() bpm,
});

abstract class BackingEngine {
  Future<int> engineSampleRate();
  Future<void> load(BackingStems stems);
  Future<void> command(BackingCommand c);
  void setGain(int stem, double gain);
  Future<void> clear();
  Stream<BackingState> get states;
  Stream<int> get bars;
  Future<void> dispose();
}
