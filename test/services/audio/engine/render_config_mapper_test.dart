import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/services/audio/engine/render_config_mapper.dart';
import 'package:flutter_test/flutter_test.dart';

MetronomePlaybackConfig _config({
  int bpm = 120,
  int accentBeats = 4,
  int regularBeats = 2,
  bool accentEnabled = true,
  double accentFrequency = 1000,
  double beatFrequency = 800,
  double accentBeatFrequency = 2000,
  double volume = 0.8,
  int countInBars = 1,
  String waveType = 'sine',
  List<List<BeatMode>>? beatModes,
}) {
  return MetronomePlaybackConfig(
    bpm: bpm,
    accentBeats: accentBeats,
    regularBeats: regularBeats,
    beatModes:
        beatModes ??
        List<List<BeatMode>>.generate(
          accentBeats,
          (_) => List<BeatMode>.filled(regularBeats, BeatMode.normal),
        ),
    waveType: waveType,
    volume: volume,
    accentEnabled: accentEnabled,
    accentFrequency: accentFrequency,
    beatFrequency: beatFrequency,
    accentBeatFrequency: accentBeatFrequency,
    hapticsEnabled: false,
    countInBars: countInBars,
  );
}

void main() {
  test('maps playback config fields one-to-one', () {
    final cfg = renderConfigFromPlayback(_config());

    expect(cfg.bpm, 120);
    expect(cfg.beats, 4); // accentBeats -> beats
    expect(cfg.subdivisions, 2); // regularBeats -> subdivisions
    expect(cfg.accentEnabled, isTrue);
    expect(cfg.accentFrequency, 1000);
    expect(cfg.beatFrequency, 800);
    expect(cfg.accentBeatFrequency, 2000);
    expect(cfg.volume, 0.8);
    expect(cfg.countInBars, 1);
    expect(
      renderConfigFromPlayback(_config(waveType: 'square')).waveType,
      'square',
    );
    expect(cfg.beatModes.length, 4);
    expect(cfg.beatModes.first.length, 2);
    expect(cfg.subdivisionGain, 1.4);
  });

  test('a pattern and its limits reach the renderer', () {
    final cfg = renderConfigFromPlayback(
      _config(
        accentBeats: 1,
        beatModes: const [
          [BeatMode.accent, BeatMode.silent],
        ],
      ),
    );
    expect(cfg.beatModes, [
      [BeatMode.accent, BeatMode.silent],
    ]);
    expect(cfg.totalTicks, 2);
  });
}
