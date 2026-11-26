import 'dart:typed_data';

import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/sequencer_providers.dart';
import 'package:flowgroove/services/audio/backing_engine.dart';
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

  test(
    'a whole-BPM engine keeps the click tempo for a song of its own',
    () async {
      final transport = container.read(backingTransportProvider.notifier);
      await transport.attachAudio(
        audio: Int16List(4000),
        spans: const [],
        bpm: 119.6,
      );
      // The metronome is at 120: this engine cannot follow a song.
      expect(engine.loads.single.renderBpm, 120);
      expect(engine.loads.single.intervalMicros, 500000);
    },
  );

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

    testWidgets('any steady tempo locks; elsewhere only a whole one', (
      tester,
    ) async {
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
      expect(await locks(wholeBpm, odd), isFalse);
      expect(await locks(wholeBpm, const AudioGrid(bpm: 98)), isTrue);
      expect(await locks(sequencer, null), isFalse);
      // The file's setUp sets it; a widget test must leave it unset.
      debugDefaultTargetPlatformOverride = null;
    });
  });
}
