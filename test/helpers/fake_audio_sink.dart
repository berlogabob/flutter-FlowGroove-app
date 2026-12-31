import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/engine/audio_sink.dart';

class FakeAudioSink implements AudioSink {
  final List<Float32List> pushed = [];
  int openCount = 0;
  int recoverCount = 0;
  int? lastRecoverFrame;

  /// Frames pushed / played, so [framesQueued] models a real draining buffer
  /// instead of growing forever.
  int pushedFrames = 0;
  int consumedFrames = 0;

  /// Frames played by a clock, in place of [consumedFrames].
  int Function()? played;

  @override
  bool isOpen = true;

  /// Held open inside [open], as the first start of the sound engine is.
  Completer<void>? openGate;

  /// Event emitted at the end of [recover] — the seam that reproduces a sink
  /// whose recovery success re-triggers recovery (#151 RC2).
  SinkEvent? recoverEmits;

  /// Held open inside [recover] so a test can assert nothing pumps meanwhile.
  Completer<void>? recoverGate;

  /// Proves diagnostics can never break playback.
  bool framesQueuedThrows = false;

  final _events = StreamController<SinkEvent>.broadcast();

  void emit(SinkEvent e) => _events.add(e);

  /// Simulate the device playing [frames] worth of audio.
  void drain(int frames) => consumedFrames += frames;

  @override
  Future<void> open({required int sampleRate, required int channels}) async {
    openCount++;
    await openGate?.future;
  }

  @override
  void pushFrames(Float32List pcm) {
    pushed.add(pcm);
    pushedFrames += pcm.length;
  }

  @override
  void replaceQueued(Float32List pcm) {
    final now = framesQueued;
    var drop = now;
    while (drop > 0) {
      final last = pushed.removeLast();
      if (last.length > drop) {
        pushed.add(Float32List.sublistView(last, 0, last.length - drop));
      }
      drop -= min(drop, last.length);
    }
    pushedFrames -= now;
    pushFrames(Float32List.sublistView(pcm, max(0, pcm.length - now)));
  }

  @override
  int get framesQueued {
    if (framesQueuedThrows) throw StateError('framesQueued exploded');
    final q = pushedFrames - (played?.call() ?? consumedFrames);
    return q > 0 ? q : 0;
  }

  @override
  Stream<SinkEvent> get events => _events.stream;

  @override
  Future<void> recover({required int atFrame}) async {
    recoverCount++;
    lastRecoverFrame = atFrame;
    if (recoverGate != null) await recoverGate!.future;
    if (recoverEmits case final e?) _events.add(e);
  }

  @override
  Future<void> close() async => _events.close();
}
