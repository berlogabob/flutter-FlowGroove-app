import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/midi_pattern.dart';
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
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_voice_backend.dart';
import '../helpers/metronome_test_runtime.dart';

/// The Song Map's own calls, in its order, for a song that holds no one
/// tempo: from the grid with the song's bars down to what the mixer is given.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'click, song and drums stay on the bars of a band that wanders',
    () async {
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

      // The first downbeat half a second in, then bars of 2.0, 1.96, 1.9,
      // 2.04, 2.0 and 1.98 s: about 121 BPM, never exactly.
      const grid = AudioGrid(
        bpm: 121.2,
        offsetMs: 500,
        bars: [500, 2500, 4460, 6360, 8400, 10400, 12380],
      );
      const durationMs = 14000;

      // What practice_regions_screen.dart's _setSync and _syncLaunch do.
      final sync = grid.withPickup();
      container.read(metronomeProvider.notifier)
        ..stop()
        ..setBpm(grid.bpm.round())
        ..setTimeSignature(const TimeSignature(numerator: 4, denominator: 4));
      final transport = container.read(backingTransportProvider.notifier);
      final rate = await transport.engineSampleRate();
      final pcm = Int16List(durationMs * rate ~/ 1000);
      final song = alignToDownbeat(pcm, sync.offsetMs, rate);
      final songBars = sync.barAt(durationMs).ceil();
      final spans = [
        SectionSpan(sectionId: 'song', startBar: 0, bars: songBars),
      ];
      final drums = MidiPattern(
        name: 'Rock',
        bars: 1,
        beatsPerBar: 4,
        stepsPerBeat: 4,
        hits: const [MidiHit(step: 0, note: 36, vel: 100)],
      );
      await transport.attachSong(song, spans, drums, grid.bpm, sync.bars);
      transport
        ..setSpans(spans)
        ..setMode(PlayMode.song);
      await transport.launch('song');

      // Long enough for the eight bars however late the start comes through:
      // it waits on real futures, and those are slow on a busy machine.
      for (var step = 0; step < 240; step++) {
        micros += 250000;
        backend.now += 0.25;
        driver.poke();
        await Future<void>.delayed(Duration.zero);
      }

      final played = backend.events.whereType<PlayVoice>().toList();
      List<PlayVoice> on(int bus) => [
        for (final voice in played)
          if (voice.bus == bus) voice,
      ]..sort((a, b) => a.at.compareTo(b.at));
      final clicks = on(0);
      final songVoices = on(1);
      final drumVoices = on(2);

      // The pickup bar before the first downbeat, then the song's own bars;
      // the last one found gives its length to the bar after it.
      final starts = [
        for (var bar = 0; bar <= songBars; bar++)
          (sync.msOfBar(bar) - sync.offsetMs) / 1000,
      ];
      expect(starts.take(4), [0, 2, 4, 5.96]);
      expect(songBars, 8);
      expect(songVoices, hasLength(songBars));
      expect(drumVoices, hasLength(songBars));
      final first = songVoices.first.at;
      for (var bar = 0; bar < songBars; bar++) {
        final length = starts[bar + 1] - starts[bar];
        for (final voice in [songVoices[bar], drumVoices[bar]]) {
          // Each bar of the song at its own place, as long as it was played,
          // the next one starting on the instant it ends.
          expect(voice.at, closeTo(first + starts[bar], 1e-6), reason: '$bar');
          expect(voice.offset, closeTo(starts[bar], 1e-9), reason: 'bar $bar');
          expect(voice.duration, closeTo(length, 1e-6), reason: 'bar $bar');
        }
        // Four clicks, evenly in that bar.
        for (var beat = 0; beat < 4; beat++) {
          expect(
            clicks[bar * 4 + beat].at,
            closeTo(first + starts[bar] + beat / 4 * length, 1e-6),
            reason: 'bar $bar beat $beat',
          );
        }
      }
    },
  );

  testWidgets('an engine that counts in whole BPM is not given such a song', (
    tester,
  ) async {
    Future<bool> locks(AudioGrid grid, {required bool following}) async {
      late bool answer;
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [sequencerEnabledProvider.overrideWithValue(following)],
          child: Consumer(
            builder: (context, ref, _) {
              answer = songLocks(ref, grid);
              return const SizedBox();
            },
          ),
        ),
      );
      return answer;
    }

    // Its average is a whole 120, and still it holds no one tempo.
    const wandering = AudioGrid(bpm: 120, bars: [0, 2000, 3960]);
    // An engine without the sequencer that does not follow bars (not Android).
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      expect(await locks(wandering, following: true), isTrue);
      expect(await locks(wandering, following: false), isFalse);
      expect(await locks(const AudioGrid(bpm: 120), following: false), isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets("Android's own engine follows such a song", (tester) async {
    late bool answer;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [sequencerEnabledProvider.overrideWithValue(false)],
          child: Consumer(
            builder: (context, ref, _) {
              answer = songLocks(
                ref,
                const AudioGrid(bpm: 120, bars: [0, 2000, 3960]),
              );
              return const SizedBox();
            },
          ),
        ),
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    expect(answer, isTrue);
  });
}
