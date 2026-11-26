// Sync gate G1: clicks scheduled by the sequencer land on their sample.
//
// Runs on a real target, because SoLoud does not start in the unit-test VM:
//   flutter test integration_test/audio/seq_sync_test.dart -d macos
//
// It records the mixer's own output (digital, no microphone), finds each
// click's first sample and compares it with the time the sequencer asked for.
// The clicks are rendered almost silent; nothing audible should play.
// ignore_for_file: avoid_print
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/sequencer_metronome_client.dart';
import 'package:flowgroove/services/audio/seq/soloud_backend.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flowgroove/services/audio/soloud_host.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// Remembers when each voice that was not taken back should start.
class _Planned implements VoiceBackend {
  _Planned(this.inner);

  final VoiceBackend inner;
  final times = <int, double>{};

  @override
  void schedule(List<VoiceEvent> batch) {
    for (final event in batch) {
      if (event is PlayVoice) times[event.voice] = event.at;
      if (event is CancelVoice) times.remove(event.voice);
    }
    inner.schedule(batch);
  }

  @override
  Future<void> ensureReady() => inner.ensureReady();
  @override
  double get now => inner.now;
  @override
  double get outputLatency => inner.outputLatency;
  @override
  Future<int> loadPcm(
    Float32List pcm, {
    required int sampleRate,
    int channels = 1,
  }) => inner.loadPcm(pcm, sampleRate: sampleRate, channels: channels);
  @override
  void unload(int sample) => inner.unload(sample);
  @override
  void setBusGain(int bus, double gain) => inner.setBusGain(bus, gain);
}

MetronomePlaybackConfig _config(int bpm) => MetronomePlaybackConfig(
  bpm: bpm,
  accentBeats: 4,
  regularBeats: 2,
  beatModes: const [
    [BeatMode.accent, BeatMode.normal],
    [BeatMode.normal, BeatMode.normal],
    [BeatMode.normal, BeatMode.normal],
    [BeatMode.normal, BeatMode.normal],
  ],
  waveType: 'sine',
  // About -47 dBFS at the peak: found in the capture, not heard in the room.
  volume: 0.002,
  accentEnabled: true,
  accentFrequency: 1600,
  beatFrequency: 800,
  accentBeatFrequency: 2000,
  hapticsEnabled: false,
);

/// First frame of each click in interleaved float PCM: a frame above the
/// floor after at least 20 ms below it.
List<int> _onsets(Float32List pcm, int channels, int sampleRate) {
  const floor = 1e-6;
  final gap = sampleRate ~/ 50;
  final onsets = <int>[];
  var quiet = gap;
  for (var frame = 0; frame * channels < pcm.length; frame++) {
    if (pcm[frame * channels].abs() > floor) {
      if (quiet >= gap) onsets.add(frame);
      quiet = 0;
    } else {
      quiet++;
    }
  }
  return onsets;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'clicks land on the sample the sequencer asked for, across a tempo change',
    (tester) async {
      final soloud = SoLoudBackend();
      await soloud.ensureReady();
      final captured = BytesBuilder(copy: false);
      final capture = SoLoud.instance
          .startMixerOutputStream(bufferSizeBytes: 32 << 20)
          .listen(captured.add);

      final backend = _Planned(soloud);
      // The host's voice limit is 64 for now; stay well under it.
      final sequencer = Sequencer(backend, maxLive: 48);
      final client = SequencerMetronomeClient(SequencerDriver(sequencer));
      var heard = 0;

      await client.start(_config(121), onTick: (_) => heard++);
      await Future<void>.delayed(const Duration(seconds: 8));
      await client.update(_config(97));
      await Future<void>.delayed(const Duration(seconds: 8));

      // Compare only clicks that have surely sounded before the stop.
      final until = backend.now - 0.2;
      final planned = backend.times.values.where((at) => at < until).toList()
        ..sort();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await client.stop();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      SoLoud.instance.stopMixerOutputStream();
      await capture.cancel();

      final bytes = captured.takeBytes();
      final pcm = Float32List.sublistView(
        bytes,
        0,
        bytes.length - bytes.length % 4,
      );
      const rate = SoLoudHost.sampleRate;
      final onsets = _onsets(pcm, 2, rate);

      var worst = 0.0;
      var sum = 0.0;
      final count = math.min(planned.length, onsets.length);
      for (var k = 0; k < count; k++) {
        final wanted = (planned[k] - planned.first) * rate;
        final error = (onsets[k] - onsets.first) - wanted;
        worst = math.max(worst, error.abs());
        sum += error;
      }
      print(
        'SYNC planned=${planned.length} onsets=${onsets.length} heard=$heard '
        'frames=${pcm.length ~/ 2} worstErrorFrames=${worst.toStringAsFixed(2)} '
        'meanErrorFrames=${(sum / math.max(1, count)).toStringAsFixed(3)} '
        'failedPlays=${soloud.failedPlays} lateDropped=${sequencer.lateDropped}',
      );

      // 8 s at 121 bpm and 8 s at 97 bpm, two ticks per beat.
      expect(planned.length, greaterThan(50));
      expect(onsets.length, greaterThanOrEqualTo(planned.length));
      expect(soloud.failedPlays, 0);
      expect(sequencer.lateDropped, 0);
      // Each start is rounded to a whole frame, so two of them can differ
      // from the plan by one frame; anything more is a scheduling error.
      expect(worst, lessThanOrEqualTo(1.5));
      expect(heard, greaterThan(50));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
