// Browser only: flutter test --platform chrome, with CHROME_EXECUTABLE set to
// Chrome started with --autoplay-policy=no-user-gesture-required (audio does
// not resume without a click otherwise). Skipped in the normal run.
@TestOn('browser')
library;

import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/services/audio/midi/drum_player_web.dart';
import 'package:flowgroove/services/audio/midi/drum_samples.dart';
import 'package:flutter_test/flutter_test.dart';

final _pattern = MidiPattern(
  name: 'Beat',
  bars: 1,
  beatsPerBar: 4,
  stepsPerBeat: 4,
  hits: const [MidiHit(step: 0, note: 36, vel: 90)],
);

void main() {
  test('Stop during a reload keeps the loop stopped', () async {
    // No assets in a browser test: the player falls back to its own sounds.
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (_) async => null);
    await preloadDrumSamples();
    // Stop can arrive at any turn of the reload, so try each of them.
    for (var turns = 0; turns < 6; turns++) {
      final player = createDrumPlayer();
      await player.load(_pattern, 120);
      await player.start();
      final reload = player.load(_pattern, 90);
      for (var i = 0; i < turns; i++) {
        await Future<void>.value();
      }
      await player.stop();
      await reload;
      expect(player.playing, isFalse, reason: 'stopped after $turns turns');
      await player.dispose();
    }
  });
}
