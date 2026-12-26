import 'dart:async';
import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/sequencer_providers.dart';
import 'package:flowgroove/services/audio/backing_engine.dart';
import 'package:flowgroove/services/audio/midi/drum_samples.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/stem_track.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_voice_backend.dart';
import 'backing_transport_test.dart' show FakeBackingEngine, FakeMetronome;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeBackingEngine engine;
  late ProviderContainer container;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    engine = FakeBackingEngine();
    container = ProviderContainer(
      overrides: [
        backingEngineProvider.overrideWithValue(engine),
        metronomeProvider.overrideWith(FakeMetronome.new),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await engine.dispose();
    debugDefaultTargetPlatformOverride = null;
  });

  test('song audio loads as a stem with drums tiled under it', () async {
    final transport = container.read(backingTransportProvider.notifier);
    final audio = Int16List(40000)..fillRange(0, 40000, 1000);
    const spans = [SectionSpan(sectionId: 'verse', startBar: 0, bars: 4)];
    await transport.attachAudio(
      audio: audio,
      spans: spans,
      drums: MidiPattern(
        name: 'Rock',
        bars: 1,
        beatsPerBar: 4,
        stepsPerBeat: 4,
        hits: const [MidiHit(step: 0, note: 36, vel: 100)],
      ),
    );
    final stems = engine.loads.single;
    expect(stems.names, ['Song', 'Drums']);
    expect(stems.stems.first, same(audio));
    expect(stems.stems.last, hasLength(audio.length));
    expect(container.read(backingTransportProvider).spans, spans);

    await transport.launch('verse');
    final launch = engine.commands.single;
    expect(launch.kind, BackingKind.launch);
    expect((launch.fromBar, launch.bars, launch.loop), (0, 4, true));

    transport.setSpans(const [
      SectionSpan(sectionId: 'run', startBar: 0, bars: 8),
    ]);
    expect(container.read(backingTransportProvider).spans.single.bars, 8);
  });

  for (final bars in [
    null,
    [for (var bar = 0; bar <= 600; bar++) bar * 2000],
  ]) {
    test('the screen gets turns while the drums of a long song are made '
        '(${bars == null ? 'steady' : 'own bars'})', () async {
      await preloadDrumSamples();
      var turns = 0;
      final screen = Timer.periodic(Duration.zero, (_) => turns++);
      addTearDown(screen.cancel);
      await container
          .read(backingTransportProvider.notifier)
          .attachAudio(
            audio: Int16List(20 * 60 * 8000),
            spans: const [],
            drums: defaultDrumPattern(),
            bpm: 120,
            bars: bars,
          );
      expect(engine.loads.single.names, ['Song', 'Drums']);
      expect(turns, greaterThan(1));
    });
  }

  test(
    'hands a stereo song and fractional grid to the backing engine',
    () async {
      final audio = Int16List(4000);
      pcmChannels[audio] = 2;
      await container
          .read(backingTransportProvider.notifier)
          .attachAudio(audio: audio, spans: const [], bpm: 120.05);
      final loaded = engine.loads.single;
      expect(loaded.stems.single, same(audio));
      expect(loaded.channels, [2]);
      expect(loaded.renderBpm, 120.05);
      expect(loaded.intervalMicros, (60000000 / 120.05).round());
    },
  );

  test("Android's engine gets the bars of a song that drifts", () async {
    final transport = container.read(backingTransportProvider.notifier);
    await transport.attachAudio(
      audio: Int16List(4000),
      spans: const [],
      bpm: 120,
      bars: const [500, 2500, 4400, 6600],
    );
    // Seconds from bar 0, which is frame 0 of the song's audio.
    expect(engine.loads.single.barStarts, [0, 2, 3.9, 6.1]);
  });

  test('the platform engine receives a stereo song', () async {
    final transport = container.read(backingTransportProvider.notifier);
    final audio = Int16List(4000);
    pcmChannels[audio] = 2;
    await transport.attachAudio(audio: audio, spans: const []);
    expect(engine.loads.single.stems.single, same(audio));
    expect(engine.loads.single.channels, [2]);
  });

  test(
    'where the engine is mono the song goes through the mono decoder',
    () async {
      final asked = <int>[];
      final pcm = await songForClick(
        (bytes, {required sampleRate, required durationMs}) async {
          asked.add(sampleRate);
          return Int16List(8);
        },
        Uint8List(4),
        22050,
        1000,
      );
      expect(asked, [22050]);
      expect(pcm, hasLength(8));
      expect(pcmChannels[pcm!], isNull);
    },
  );

  test('the platform engine follows the fractional song tempo', () async {
    final transport = container.read(backingTransportProvider.notifier);
    await transport.attachAudio(
      audio: Int16List(4000),
      spans: const [],
      bpm: 119.6,
    );
    expect(engine.loads.single.renderBpm, 119.6);
    expect(engine.loads.single.intervalMicros, (60000000 / 119.6).round());
  });

  group('where the click follows the song', () {
    late SequencerDriver driver;
    late ProviderContainer following;

    setUp(() {
      driver = SequencerDriver(Sequencer(FakeVoiceBackend()));
      following = ProviderContainer(
        overrides: [
          sequencerEnabledProvider.overrideWithValue(true),
          sequencerDriverProvider.overrideWithValue(driver),
          metronomeProvider.overrideWith(FakeMetronome.new),
        ],
      );
    });

    tearDown(() => following.dispose());

    test(
      'a song at 119.6 is loaded at 119.6 and holds the transport there',
      () async {
        final transport = following.read(backingTransportProvider.notifier);
        await transport.attachSong(Int16List(4000), const [], null, 119.6);

        final track = driver.sequencer.tracks.whereType<StemTrack>().single;
        expect(track.renderBpm, 119.6);
        expect(track.barSeconds, closeTo(240 / 119.6, 1e-12));
        expect(driver.sequencer.transport.lockedBpm, 119.6);
      },
    );

    test(
      'a stereo song is loaded in stereo, with mono drums under it',
      () async {
        final transport = following.read(backingTransportProvider.notifier);
        // One second of stereo at the fake mixer's 44.1 kHz.
        final audio = Int16List(88200);
        pcmChannels[audio] = 2;
        await transport.attachAudio(
          audio: audio,
          spans: const [],
          drums: MidiPattern(
            name: 'Rock',
            bars: 1,
            beatsPerBar: 4,
            stepsPerBeat: 4,
            hits: const [MidiHit(step: 0, note: 36, vel: 100)],
          ),
        );
        final backend = driver.sequencer.backend as FakeVoiceBackend;
        expect(backend.loaded.values.map((sample) => sample.channels), [2, 1]);
        // The drums are as long as the song in frames, not in samples.
        expect(backend.loaded.values.map((sample) => sample.frames), [
          44100,
          44100,
        ]);
      },
    );

    testWidgets('any steady tempo locks on either engine', (tester) async {
      Future<bool> locks(List<Object?> overrides, AudioGrid? grid) async {
        late bool answer;
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: overrides.cast(),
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

      final sequencer = [
        sequencerEnabledProvider.overrideWithValue(true),
        sequencerDriverProvider.overrideWithValue(driver),
      ];
      final wholeBpm = <Object?>[];
      const odd = AudioGrid(bpm: 98.5);
      expect(await locks(sequencer, odd), isTrue);
      expect(await locks(wholeBpm, odd), isTrue);
      expect(await locks(wholeBpm, const AudioGrid(bpm: 98)), isTrue);
      // A nearly whole tempo also locks without rounding.
      expect(await locks(wholeBpm, const AudioGrid(bpm: 119.96)), isTrue);
      expect(await locks(sequencer, null), isFalse);
      // The file's setUp sets it; a widget test must leave it unset.
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
