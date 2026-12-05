// Sync gate G1: clicks scheduled by the sequencer land on their sample.
//
// Runs on a real target, because SoLoud does not start in the unit-test VM:
//   flutter test integration_test/audio/seq_sync_test.dart -d macos
//
// It records the mixer's own output (digital, no microphone), finds each
// click's first sample and compares it with the time the sequencer asked for.
// The clicks are rendered almost silent; nothing audible should play.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/sequencer_drum_player.dart';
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
  int get sampleRate => inner.sampleRate;
  @override
  Future<int> loadPcm(
    Float32List pcm, {
    required int sampleRate,
    int channels = 1,
  }) => inner.loadPcm(pcm, sampleRate: sampleRate, channels: channels);
  @override
  void unload(int sample) => inner.unload(sample);
  @override
  void keepRunning({required bool on}) => inner.keepRunning(on: on);
  @override
  void setBusGain(int bus, double gain) => inner.setBusGain(bus, gain);
}

MetronomePlaybackConfig _config(
  int bpm, {
  double volume = 0.002,
  bool onlyDownbeat = false,
}) => MetronomePlaybackConfig(
  bpm: bpm,
  accentBeats: 4,
  regularBeats: 2,
  beatModes: [
    const [BeatMode.accent, BeatMode.normal],
    for (var beat = 1; beat < 4; beat++)
      onlyDownbeat
          ? const [BeatMode.silent, BeatMode.silent]
          : const [BeatMode.normal, BeatMode.normal],
  ],
  waveType: 'sine',
  // About -47 dBFS at the peak: found in the capture, not heard in the room.
  volume: volume,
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

/// What one run of the real client produced.
typedef _Result = ({
  int planned,
  int onsets,
  int heard,
  double worstFrames,
  double peak,
  int failedPlays,
  int lateDropped,
});

/// Plays [first] through the real client, sequencer and SoLoud backend, lets
/// [during] change things, and compares every click that was planned with
/// what the mixer put out.
Future<_Result> _play(
  MetronomePlaybackConfig first,
  Future<void> Function(SequencerMetronomeClient client) during,
) => _capture((driver, heard) async {
  final client = SequencerMetronomeClient(driver);
  await client.start(first, onTick: (_) => heard());
  await during(client);
  return client.stop;
});

/// Records the mixer while [body] plays something on a fresh sequencer, then
/// calls the stop function it returned and compares plan and output.
Future<_Result> _capture(
  Future<Future<void> Function()> Function(
    SequencerDriver driver,
    void Function() heard,
  )
  body, {
  void Function(Float32List pcm)? inspect,
}) async {
  final soloud = SoLoudBackend();
  await soloud.ensureReady();
  final captured = BytesBuilder(copy: false);
  final capture = SoLoud.instance
      .startMixerOutputStream(bufferSizeBytes: 32 << 20)
      .listen(captured.add);

  final backend = _Planned(soloud);
  // The host's voice limit is 64 for now; stay well under it.
  final sequencer = Sequencer(backend, maxLive: 48);
  var heard = 0;
  final stop = await body(SequencerDriver(sequencer), () => heard++);

  // Compare only clicks that have surely sounded before the stop.
  final until = backend.now - 0.2;
  final planned = backend.times.values.where((at) => at < until).toList()
    ..sort();
  await Future<void>.delayed(const Duration(milliseconds: 400));
  await stop();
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
  inspect?.call(pcm);

  var worst = 0.0;
  for (var k = 0; k < math.min(planned.length, onsets.length); k++) {
    final wanted = (planned[k] - planned.first) * rate;
    worst = math.max(worst, ((onsets[k] - onsets.first) - wanted).abs());
  }
  final result = (
    planned: planned.length,
    onsets: onsets.length,
    heard: heard,
    worstFrames: worst,
    peak: [for (var i = 0; i < pcm.length; i += 2) pcm[i].abs()]
        .fold<double>(0, math.max),
    failedPlays: soloud.failedPlays,
    lateDropped: sequencer.lateDropped,
  );
  print('SYNC $result');
  return result;
}

/// Every planned click sounded, on its sample.
void _expectOnGrid(_Result run) {
  expect(run.onsets, greaterThanOrEqualTo(run.planned));
  expect(run.failedPlays, 0);
  expect(run.lateDropped, 0);
  // Each start is rounded to a whole frame, so two of them can differ from
  // the plan by one frame; anything more is a scheduling error, and a click
  // that never sounded shifts every later one by a whole tick.
  expect(run.worstFrames, lessThanOrEqualTo(1.5));
}

Future<void> _wait(double seconds) =>
    Future<void>.delayed(Duration(milliseconds: (seconds * 1000).round()));

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const timeout = Timeout(Duration(minutes: 3));

  testWidgets('clicks land on their sample, across a tempo change', (
    tester,
  ) async {
    final run = await _play(_config(121), (client) async {
      await _wait(8);
      await client.update(_config(97));
      await _wait(8);
    });
    // 8 s at 121 bpm and 8 s at 97 bpm, two ticks per beat.
    expect(run.planned, greaterThan(50));
    expect(run.heard, greaterThan(50));
    _expectOnGrid(run);
  }, timeout: timeout);

  testWidgets('a dragged volume slider costs no click', (tester) async {
    final run = await _play(_config(120), (client) async {
      await _wait(1);
      // A new volume every 20 ms for 3 s: each one is a new set of samples,
      // and the ones before must not be freed under a click that still
      // waits to sound.
      for (var step = 0; step < 150; step++) {
        unawaited(
          client.update(_config(120, volume: 0.002 + (step % 10) * 0.0002)),
        );
        await _wait(0.02);
      }
      await _wait(1);
    });
    expect(run.planned, greaterThan(15));
    _expectOnGrid(run);
  }, timeout: timeout);

  testWidgets('voices in a mixing bus land on their sample, at its gain', (
    tester,
  ) async {
    final run = await _capture((driver, heard) async {
      final backend = driver.sequencer.backend;
      await backend.ensureReady();
      backend.keepRunning(on: true);
      // A 10 ms step of 0.004, so the level in the capture shows the gain.
      final burst = Float32List(441)..fillRange(0, 441, 0.004);
      final sample = await backend.loadPcm(burst, sampleRate: 44100);
      // The gain is asked for before the bus exists, and the first voice is
      // as near as a transport start puts it.
      backend.setBusGain(1, 0.5);
      final start = backend.now + 0.05;
      backend.schedule([
        for (var k = 0; k < 40; k++)
          PlayVoice(k + 1, sample, start + k * 0.2503, bus: 1),
      ]);
      await _wait(11);
      return () async {
        backend
          ..keepRunning(on: false)
          ..unload(sample);
      };
    });
    expect(run.planned, 40);
    _expectOnGrid(run);
    // With the transport stopped nothing holds the device: a bus left
    // behind would count as a voice for ever.
    expect(SoLoud.instance.getActiveVoiceCount(), 0);
    // The bus gain, times SoLoud's pan law: a centred mono voice is 0.707 in
    // each channel.
    expect(run.peak, closeTo(0.004 * 0.5 * math.sqrt1_2, 0.0001));
  }, timeout: timeout);

  testWidgets('bars of a stem join on the sample, at their place in the song', (
    tester,
  ) async {
    // A stem whose level says where in it the mixer is reading, at the
    // engine's rate as the app loads them.
    const stemRate = SoLoudHost.sampleRate;
    const base = 0.001;
    const step = 1e-8;
    final stem = Float32List(stemRate * 10);
    for (var i = 0; i < stem.length; i++) {
      stem[i] = base + i * step;
    }
    // Four bars read on from 3 s, then a jump back to 1 s that is cut halfway
    // with a short fade. A bar is 22050.44 frames: no bar line is on a frame.
    const bar = 0.50001;
    double offsetOf(int k) => k < 4 ? 3 + k * bar : 1;
    const cutAt = 2.25;
    const fade = 0.02;
    var pcm = Float32List(0);
    final run = await _capture((driver, heard) async {
      final backend = driver.sequencer.backend;
      await backend.ensureReady();
      backend.keepRunning(on: true);
      final sample = await backend.loadPcm(stem, sampleRate: stemRate);
      final start = backend.now + 0.3;
      backend.schedule([
        for (var k = 0; k < 5; k++)
          PlayVoice(
            k + 1,
            sample,
            start + k * bar,
            bus: 1,
            offset: offsetOf(k),
            duration: bar,
          ),
        StopVoice(5, start + cutAt, fade: fade),
      ]);
      await _wait(3.2);
      return () async {
        backend
          ..keepRunning(on: false)
          ..unload(sample);
      };
    }, inspect: (captured) => pcm = captured);

    const rate = SoLoudHost.sampleRate;
    var first = 0;
    while (first * 2 < pcm.length && pcm[first * 2].abs() <= 1e-6) {
      first++;
    }
    var last = pcm.length ~/ 2 - 1;
    while (last > first && pcm[last * 2].abs() <= 1e-6) {
      last--;
    }
    // Where the mixer read the stem at each output frame, against the plan,
    // in output frames.
    var worst = 0.0;
    var off = 0;
    // A fade is stepped once a mix buffer, so it can begin a buffer early.
    final checked = (cutAt * rate).floor() - 2 * SoLoudHost.bufferSize;
    for (var k = 0; k < checked && (first + k) * 2 < pcm.length; k++) {
      final seconds = k / rate;
      final at = math.min(4, seconds ~/ bar);
      final wanted = offsetOf(at) + seconds - at * bar;
      final read =
          (pcm[(first + k) * 2] / math.sqrt1_2 - base) / step / stemRate;
      final error = ((read - wanted) * rate).abs();
      // Half a frame: the plan is on whole frames, so a right read is within
      // a quarter and a read one frame out is at least three quarters off.
      if (error > 0.5) off++;
      worst = math.max(worst, error);
    }
    final sounded = (last - first + 1) / rate;
    print('STEM (worstFrames: $worst, off: $off, sounded: $sounded, $run)');

    expect(run.failedPlays, 0);
    // One unbroken sound: a gap of 20 ms between two bars would be a second.
    expect(run.onsets, 1);
    // Every frame is the one the plan reads there, to the frame: a seek or
    // a join that is one frame out, a hole or a doubled frame all show.
    expect(off, 0, reason: 'worst $worst frames');
    expect(sounded, closeTo(cutAt + fade, 0.005));
  }, timeout: timeout);

  testWidgets('the recorded drum kit plays on the grid', (tester) async {
    // A quiet kick every two beats at 60 bpm, from the app's own samples.
    final pattern = MidiPattern(
      name: 'kick',
      bars: 1,
      beatsPerBar: 4,
      stepsPerBeat: 4,
      hits: [
        for (final step in [0, 8]) MidiHit(step: step, note: 36, vel: 1),
      ],
    );
    final run = await _capture((driver, heard) async {
      final drums = SequencerDrumPlayer(
        driver,
        clickBpm: () => 60,
        firstBar: () => 0,
        // No click in this run: the drums start the transport themselves.
        startTransport: () {
          driver.sequencer.start(bpm: 60, beatsPerBar: 4);
          driver.start();
        },
      );
      final steps = drums.stepStream.listen((_) => heard());
      await drums.load(pattern, 60);
      await drums.start();
      await _wait(12);
      return () async {
        await steps.cancel();
        await drums.dispose();
        driver.sequencer.stop();
        driver.stop();
      };
    });
    expect(run.planned, greaterThanOrEqualTo(5));
    expect(run.heard, greaterThan(40));
    _expectOnGrid(run);
  }, timeout: timeout);

  testWidgets('a silence longer than the horizon does not stop the clock', (
    tester,
  ) async {
    // At 40 bpm only the downbeat and its off-beat sound: then 5.25 s of
    // silence until the next bar, more than twice the scheduling horizon.
    final run = await _play(_config(40, onlyDownbeat: true), (client) async {
      await _wait(14);
    });
    expect(run.planned, 6);
    _expectOnGrid(run);
  }, timeout: timeout);
}
