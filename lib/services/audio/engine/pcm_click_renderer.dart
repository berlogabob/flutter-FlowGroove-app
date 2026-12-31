import 'dart:math';
import 'dart:typed_data';

import '../../../models/beat_mode.dart';
import 'render_config.dart';

class PcmClickRenderer {
  PcmClickRenderer({required this.sampleRate})
    : voiceFrames = (sampleRate * 0.04).round();

  final int sampleRate;
  final int voiceFrames; // 40ms, one click

  /// Output gain applied before clamping so a full-scale click is perceptibly
  /// loud at volume 1.0 (a bare decaying sine peaks at 1.0 only momentarily and
  /// sounds quiet). Short clicks tolerate the mild saturation this introduces.
  static const double _outputGain = 2.2;

  /// Not rounded: a rounded gap adds its error at every tick.
  double framesPerTick(RenderConfig c) =>
      60.0 / c.bpm.clamp(1, 600) / c.safeSubdivisions * sampleRate;

  /// [epoch] is the frame of tick 0, not rounded.
  int frameForTick(RenderConfig c, int tickIndex, {double epoch = 0}) =>
      (epoch + tickIndex * framesPerTick(c)).round();

  /// Oscillator sample at [phase] radians for the given [waveType].
  double _oscillator(String waveType, double phase) {
    switch (waveType) {
      case 'square':
        return sin(phase) >= 0 ? 1.0 : -1.0;
      case 'triangle':
        return 2.0 / pi * asin(sin(phase));
      case 'sawtooth':
        final cycles = phase / (2 * pi);
        return 2.0 * (cycles - (cycles + 0.5).floorToDouble());
      case 'sine':
      default:
        return sin(phase);
    }
  }

  // One 40ms exp-decayed click at [frequency] using [waveType], amplitude [volume].
  void _mixVoice(
    Float32List out,
    int at,
    double frequency,
    double volume,
    String waveType,
  ) {
    final start = max(0, at);
    final skip = start - at; // when click began before this chunk
    final count = min(voiceFrames - skip, out.length - start);
    if (count <= 0) return;
    for (var i = 0; i < count; i++) {
      final k = i + skip;
      final env = k < 44
          ? k / 44.0
          : exp(-4.0 * (k - 44) / max(1, voiceFrames - 44));
      final phase = 2 * pi * frequency * k / sampleRate;
      final v = _oscillator(waveType, phase) * env * volume * _outputGain;
      final s = out[start + i] + v;
      out[start + i] = s.clamp(-1.0, 1.0);
    }
  }

  /// One click on its own: the same waveform [renderChunk] mixes for a tick,
  /// volume and clipping included, for engines that play clicks as samples.
  Float32List renderClick({
    required double frequency,
    required double volume,
    required String waveType,
  }) {
    final out = Float32List(voiceFrames);
    _mixVoice(out, 0, frequency, volume, waveType);
    return out;
  }

  BeatMode _modeFor(RenderConfig c, int beat, int sub) {
    if (beat < c.beatModes.length && sub < c.beatModes[beat].length) {
      return c.beatModes[beat][sub];
    }
    return BeatMode.normal;
  }

  /// Ticks from [firstTick] up to [endTick] on a grid whose tick 0 is at
  /// [epoch]. With [into], the clicks are added to that chunk.
  Float32List renderChunk({
    required RenderConfig config,
    required int startFrame,
    required int frameCount,
    double epoch = 0,
    int firstTick = 0,
    int? endTick,
    Float32List? into,
  }) {
    final out = into ?? Float32List(frameCount);
    final tickFrames = framesPerTick(config);

    // Range of absolute tick indices whose mix position can land in this chunk.
    final from = ((startFrame - epoch - voiceFrames) / tickFrames).floor();
    final to = ((startFrame - epoch + frameCount) / tickFrames).ceil();
    for (var n = max(firstTick, from); n <= to; n++) {
      if (endTick != null && n >= endTick) break;
      final beat = (n ~/ config.safeSubdivisions) % config.safeBeats;
      final sub = n % config.safeSubdivisions;
      final mode = _modeFor(config, beat, sub);
      if (mode == BeatMode.silent) continue;
      final freq = resolveClickFrequency(
        mode: mode,
        isMainBeat: sub == 0,
        accentEnabled: config.accentEnabled,
        primaryFrequency: config.accentFrequency,
        subdivisionFrequency: config.beatFrequency,
        accentFrequency: config.accentBeatFrequency,
      );
      final gain = resolveClickGain(
        mode: mode,
        isMainBeat: sub == 0,
        accentEnabled: config.accentEnabled,
        subdivisionGain: config.subdivisionGain,
      );
      final mixAt = frameForTick(config, n, epoch: epoch) - startFrame;
      if (mixAt > frameCount) continue;
      _mixVoice(
        out,
        mixAt,
        freq,
        (config.volume * gain).clamp(0.0, 1.0),
        config.waveType,
      );
    }
    return out;
  }
}
