import 'dart:typed_data';

import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/models/time_signature.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/providers/sequencer_providers.dart';
import 'package:flowgroove/providers/wakelock_provider.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flowgroove/utils/play_mode.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_voice_backend.dart';
import '../helpers/metronome_test_runtime.dart';

/// The Song Map's own calls, in its order, on the real metronome and the
/// real transport, down to what the mixer is given.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (bpm, beats) in [(119.6, 4), (120.0, 4), (97.3, 3)]) {
    test('the click sits on the bars of a $bpm song in $beats', () async {
      final backend = FakeVoiceBackend();
      var micros = 0;
      final driver = SequencerDriver(Sequencer(backend), micros: () => micros);
      final runtime = MetronomeTestRuntime();
      final container = ProviderContainer(
        overrides: [
          metronomeAudioClientProvider.overrideWithValue(runtime.audio),
          metronomeHapticsProvider.overrideWithValue(runtime.haptics),
          wakelockProvider.overrideWithValue(runtime.wakelock),
          sequencerEnabledProvider.overrideWithValue(true),
          sequencerDriverProvider.overrideWithValue(driver),
        ],
      );
      addTearDown(container.dispose);

      final beat = 60 / bpm;
      final bar = beats * beat;
      // What practice_regions_screen.dart's _setSync and _syncLaunch do.
      container.read(metronomeProvider.notifier)
        ..stop()
        ..setBpm(bpm.round())
        ..setTimeSignature(TimeSignature(numerator: beats, denominator: 4));
      final transport = container.read(backingTransportProvider.notifier);
      final rate = await transport.engineSampleRate();
      const spans = [SectionSpan(sectionId: 'song', startBar: 0, bars: 12)];
      final song = Int16List((12 * bar * rate).round());
      await transport.attachSong(song, spans, null, bpm);
      transport
        ..setSpans(spans)
        ..setMode(PlayMode.song);
      await transport.launch('song');

      for (var step = 0; step < 140; step++) {
        micros += 250000;
        backend.now += 0.25;
        driver.poke();
        await Future<void>.delayed(Duration.zero);
      }

      final played = backend.events.whereType<PlayVoice>().toList();
      final clicks = [
        for (final voice in played)
          if (voice.bus == 0) voice.at,
      ]..sort();
      final stems = [
        for (final voice in played)
          if (voice.bus != 0) voice,
      ]..sort((a, b) => a.at.compareTo(b.at));
      expect(clicks.length, greaterThan(12 * beats));
      expect(stems, hasLength(12));

      // Every click is a whole number of the song's beats after the first.
      for (final at in clicks) {
        final inBeats = (at - clicks.first) / beat;
        expect(inBeats, closeTo(inBeats.round(), 1e-6), reason: 'click at $at');
      }
      // Bar k of the song starts on a downbeat and is read at its own place.
      for (final (k, voice) in stems.indexed) {
        expect(voice.at, closeTo(clicks.first + k * bar, 1e-6), reason: '$k');
        expect(voice.offset, closeTo(k * bar, 1e-6), reason: 'bar $k');
      }
    });
  }
}
