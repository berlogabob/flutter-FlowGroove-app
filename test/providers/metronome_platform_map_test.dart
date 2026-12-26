import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MetronomePlaybackConfig.toPlatformMap', () {
    test('uses the exact song grid tempo', () {
      const config = MetronomePlaybackConfig(
        bpm: 120,
        exactBpm: 120.05,
        accentBeats: 4,
        regularBeats: 1,
        beatModes: [],
        waveType: 'sine',
        volume: 0.5,
        accentEnabled: true,
        accentFrequency: 1000,
        beatFrequency: 800,
        accentBeatFrequency: 1200,
        hapticsEnabled: false,
      );
      expect(config.interval.inMicroseconds, (60000000 / 120.05).round());
      expect(config.toPlatformMap(initialTick: 0)['bpm'], 120.05);
    });
    test('a slow tempo is not played faster than shown', () {
      for (final (bpm, micros) in [
        (39, 1538462),
        (30, 2000000),
        (1, 60000000),
      ]) {
        final config = MetronomePlaybackConfig(
          bpm: bpm,
          accentBeats: 4,
          regularBeats: 1,
          beatModes: const [],
          waveType: 'sine',
          volume: 0.5,
          accentEnabled: true,
          accentFrequency: 1000,
          beatFrequency: 800,
          accentBeatFrequency: 1200,
          hapticsEnabled: false,
        );
        expect(config.interval.inMicroseconds, micros);
        expect(config.toPlatformMap(initialTick: 0)['intervalMicros'], micros);
      }
    });
    test('encodes the core playback parameters', () {
      const config = MetronomePlaybackConfig(
        bpm: 97,
        accentBeats: 4,
        regularBeats: 2,
        beatModes: [],
        waveType: 'sine',
        volume: 0.5,
        accentEnabled: true,
        accentFrequency: 1000,
        beatFrequency: 800,
        accentBeatFrequency: 1200,
        hapticsEnabled: false,
      );
      final map = config.toPlatformMap(initialTick: 0);

      expect(map['bpm'], 97.0);
      expect(map['ticksPerBar'], 8);
      expect(map['intervalMicros'], config.interval.inMicroseconds);
      expect(map['initialTick'], 0);
    });
  });
}
