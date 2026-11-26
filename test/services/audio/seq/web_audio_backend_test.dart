// Runs in a browser only:
//   flutter test --platform chrome test/services/audio/seq/web_audio_backend_test.dart
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flowgroove/services/audio/seq/web_audio_backend.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

const rate = 44100;

/// What [plan] schedules, mixed by the browser's own engine off line: no
/// device, and every frame the same on every run. One list per channel.
///
/// A browser may scale audio rendered off line by a factor of its own, new
/// in every session, so that a page cannot use it as a fingerprint. A burst
/// of 1.0 in the first [_reference] frames measures the factor; the result
/// is divided by it and those frames are blanked. Plans start after them.
Future<List<Float32List>> render(
  double seconds,
  Future<void> Function(WebAudioBackend backend) plan, {
  int channels = 1,
}) async {
  final context = web.OfflineAudioContext(
    channels.toJS,
    (seconds * rate).round(),
    rate,
  );
  context.createBufferSource()
    ..buffer = (context.createBuffer(1, _reference, rate)
      ..copyToChannel(level(_reference, 1).toJS, 0))
    ..connect(context.destination)
    ..start();
  final backend = WebAudioBackend(() => context);
  await backend.ensureReady();
  await plan(backend);
  final buffer = await context.startRendering().toDart;
  return [
    for (var channel = 0; channel < channels; channel++)
      _calibrated(buffer.getChannelData(channel).toDart),
  ];
}

const _reference = 16;

Float32List _calibrated(Float32List out) {
  final factor = out[_reference ~/ 2];
  expect(factor, closeTo(1, 0.01), reason: 'the reference burst');
  for (var frame = 0; frame < out.length; frame++) {
    out[frame] = frame < _reference ? 0 : out[frame] / factor;
  }
  return out;
}

Float32List level(int frames, double value) =>
    Float32List(frames)..fillRange(0, frames, value);

void main() {
  test('a voice starts on its frame, at its gain times its bus gain', () async {
    final out = (await render(0.5, (backend) async {
      final burst = await backend.loadPcm(level(10, 0.5), sampleRate: rate);
      backend
        ..setBusGain(1, 0.5)
        ..schedule([
          PlayVoice(1, burst, 0.1, gain: 0.5, bus: 1),
          // 8820.498 frames: the frame it is nearest to.
          PlayVoice(2, burst, 0.2000113),
        ]);
    })).single;

    for (var frame = 0; frame < out.length; frame++) {
      final wanted = frame >= 4410 && frame < 4420
          ? 0.125
          : frame >= 8820 && frame < 8830
          ? 0.5
          : 0.0;
      expect(out[frame], closeTo(wanted, 1e-6), reason: 'frame $frame');
    }
  });

  test('bars of a stem join on the frame and read straight on', () async {
    // A stem whose level says where in it the mixer is reading.
    final stem = Float32List(rate * 10);
    for (var i = 0; i < stem.length; i++) {
      stem[i] = 0.001 + i * 1e-8;
    }
    // Four bars read on from 3 s, then a jump back to 1 s. A bar is 22050.44
    // frames: no bar line is on a frame.
    const bar = 0.50001;
    final voices = [
      for (var k = 0; k < 5; k++)
        PlayVoice(
          k + 1,
          1,
          0.3 + k * bar,
          offset: k < 4 ? 3 + k * bar : 1,
          duration: bar,
        ),
    ];
    final out = (await render(3.2, (backend) async {
      expect(await backend.loadPcm(stem, sampleRate: rate), 1);
      backend.schedule(voices);
    })).single;

    final frames = [
      for (final voice in voices)
        voiceFrames(voice, engineRate: rate, sampleRate: rate),
    ];
    for (var k = 0; k < 4; k++) {
      expect(frames[k].stop, frames[k + 1].start, reason: 'bar $k');
    }
    var k = 0;
    for (var frame = 0; frame < out.length; frame++) {
      while (k < 4 && frame >= frames[k + 1].start) {
        k++;
      }
      final sounding = frame >= frames.first.start && frame < frames.last.stop!;
      final wanted = sounding
          ? stem[frames[k].seek + frame - frames[k].start]
          : 0.0;
      // Half the step between two frames of the stem.
      expect(out[frame], closeTo(wanted, 5e-9), reason: 'frame $frame');
    }
    // The four bars read on without a slip; the fifth jumps.
    expect(frames[3].seek - frames[0].seek, frames[3].start - frames[0].start);
    expect(frames[4].seek, rate);
  });

  test(
    'a cancelled voice never sounds; a stopped one fades and ends',
    () async {
      final out = (await render(0.5, (backend) async {
        final tone = await backend.loadPcm(level(rate, 0.5), sampleRate: rate);
        backend
          ..schedule([PlayVoice(1, tone, 0.1), PlayVoice(2, tone, 0.1, bus: 1)])
          ..schedule([
            const CancelVoice(1),
            const StopVoice(2, 0.2, fade: 0.02),
          ]);
      })).single;

      expect(out[4409], 0);
      // Only the second voice is left.
      expect(out[4410], closeTo(0.5, 1e-6));
      expect(out[8819], closeTo(0.5, 1e-6));
      // Half way down the fade.
      expect(out[9261], closeTo(0.25, 0.01));
      for (var frame = 9704; frame < out.length; frame++) {
        expect(out[frame], 0, reason: 'frame $frame');
      }
    },
  );

  test('a sample freed while its voice waits still plays', () async {
    final out = (await render(0.3, (backend) async {
      final burst = await backend.loadPcm(level(10, 0.5), sampleRate: rate);
      backend
        ..schedule([PlayVoice(1, burst, 0.1)])
        ..unload(burst)
        ..schedule([PlayVoice(2, burst, 0.2)]);
      expect(backend.failedPlays, 1);
    })).single;

    expect(out[4410], closeTo(0.5, 1e-6));
    expect(out[8820], 0);
  });

  test('a sample at half the rate is read at its own frames', () async {
    // 0.25 for its first second, 0.5 after: the step shows where it reads.
    final half = Float32List(22050 * 2)
      ..fillRange(0, 22050, 0.25)
      ..fillRange(22050, 44100, 0.5);
    final out = (await render(0.4, (backend) async {
      final sample = await backend.loadPcm(half, sampleRate: 22050);
      backend.schedule([PlayVoice(1, sample, 0.1, offset: 0.9, duration: 0.2)]);
    })).single;

    expect(out[4409], 0);
    expect(out[4410 + 10], closeTo(0.25, 1e-6));
    // 0.1 s in, the sample passes its first second.
    expect(out[4410 + 4410 - 10], closeTo(0.25, 1e-6));
    expect(out[4410 + 4410 + 10], closeTo(0.5, 1e-6));
    expect(out[4410 + 8820 + 2], 0);
  });

  test('a stereo sample keeps its channels', () async {
    final pair = Float32List(20);
    for (var frame = 0; frame < 10; frame++) {
      pair[frame * 2] = 0.25;
      pair[frame * 2 + 1] = 0.5;
    }
    final out = await render(0.2, (backend) async {
      final sample = await backend.loadPcm(pair, sampleRate: rate, channels: 2);
      backend.schedule([PlayVoice(1, sample, 0.1)]);
    }, channels: 2);

    expect(out[0][4415], closeTo(0.25, 1e-6));
    expect(out[1][4415], closeTo(0.5, 1e-6));
  });

  test('bus 0 is the output itself and has no gain', () async {
    final context = web.OfflineAudioContext(1.toJS, rate, rate);
    final backend = WebAudioBackend(() => context);
    expect(() => backend.setBusGain(0, 0.5), throwsArgumentError);
    expect(backend.now, 0);
    expect(backend.outputLatency, 0);
  });
}
