import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/data/midi_song_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'backing_transport_test.dart'
    show FakeBackingEngine, FakeMetronome, entry, song;

/// Beats set to 3 on the metronome screen while the time signature stays 4/4.
class ThreeBeatBars extends FakeMetronome {
  @override
  MetronomeState build() => super.build().copyWith(accentBeats: 3);
}

void main() {
  test(
    'backing bars are as long as the click bar, not the time signature',
    () async {
      final engine = FakeBackingEngine();
      final container = ProviderContainer(
        overrides: [
          backingEngineProvider.overrideWithValue(engine),
          metronomeProvider.overrideWith(ThreeBeatBars.new),
          midiSongProvider.overrideWith((ref, entry) async => song),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await engine.dispose();
      });
      final metro = container.read(metronomeProvider);
      expect(metro.timeSignature.numerator, 4);

      await container.read(backingTransportProvider.notifier).attach(entry(), [
        Section(id: 'verse', name: 'Verse', duration: 4),
      ]);

      // The click plays accentBeats x regularBeats ticks per bar; a stem cut to
      // any other bar length skips beats or leaves gaps on every bar.
      expect(engine.loads.single.ticksPerBar, 3 * metro.regularBeats);
    },
  );
}
