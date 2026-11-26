import 'package:flowgroove/providers/data/drum_practice_provider.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/providers/sequencer_providers.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/sequencer_drum_player.dart';
import 'package:flowgroove/services/audio/seq/sequencer_metronome_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_voice_backend.dart';

void main() {
  test('only a build made for it, on iOS or macOS, uses the sequencer', () {
    for (final platform in TargetPlatform.values) {
      final apple =
          platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
      expect(
        useSequencer(built: true, isWeb: false, platform: platform),
        apple,
        reason: '$platform',
      );
      expect(
        useSequencer(built: false, isWeb: false, platform: platform),
        isFalse,
      );
      expect(
        useSequencer(built: true, isWeb: true, platform: platform),
        isFalse,
      );
    }
  });

  test('switched on, the click and the drums share one sequencer', () {
    final driver = SequencerDriver(Sequencer(FakeVoiceBackend()));
    final container = ProviderContainer(
      overrides: [
        sequencerEnabledProvider.overrideWithValue(true),
        sequencerDriverProvider.overrideWithValue(driver),
      ],
    );
    addTearDown(container.dispose);

    expect(
      container.read(metronomePlaybackClientProvider),
      isA<SequencerMetronomeClient>(),
    );
    expect(container.read(drumPlayerProvider), isA<SequencerDrumPlayer>());
  });

  test('an ordinary build has it switched off', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(sequencerEnabledProvider), isFalse);
  });
}
