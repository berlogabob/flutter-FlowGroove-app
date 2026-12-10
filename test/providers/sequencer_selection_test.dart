import 'dart:typed_data';

import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/drum_practice_provider.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/providers/sequencer_providers.dart';
import 'package:flowgroove/services/audio/backing_engine.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_backing_engine.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/sequencer_drum_player.dart';
import 'package:flowgroove/services/audio/seq/sequencer_metronome_client.dart';
import 'package:flowgroove/services/audio/seq/stem_track.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_voice_backend.dart';

void main() {
  test('only a build made for it uses the sequencer; never on Android', () {
    for (final platform in TargetPlatform.values) {
      final apple =
          platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;
      expect(
        useSequencer(built: true, isWeb: false, platform: platform),
        apple,
        reason: '$platform',
      );
      // A browser has its own backend, whatever it runs on.
      expect(
        useSequencer(built: true, isWeb: true, platform: platform),
        isTrue,
        reason: 'web on $platform',
      );
      for (final web in [true, false]) {
        expect(
          useSequencer(built: false, isWeb: web, platform: platform),
          isFalse,
        );
      }
    }
  });

  test('switched on, click, drums and backing share one sequencer', () async {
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
    final backing = container.read(backingEngineProvider);
    expect(backing, isA<SequencerBackingEngine>());
    // Its stems go on the driver the click runs, not on one of its own.
    await backing.load(
      BackingStems(
        stems: [Int16List(100)],
        names: const ['Song'],
        sampleRate: 100,
        renderBpm: 120,
        ticksPerBar: 4,
        intervalMicros: 500000,
      ),
    );
    expect(driver.sequencer.tracks.whereType<StemTrack>(), hasLength(1));
  });

  test('an ordinary build has it switched off', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(container.read(sequencerEnabledProvider), isFalse);
  });
}
