import 'dart:async';
import 'dart:typed_data';

import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/services/audio/midi/drum_map.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/sequencer_drum_player.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_voice_backend.dart';
import 'pattern_track_test.dart' show kick, rock;

void main() {
  late FakeVoiceBackend backend;
  late Sequencer sequencer;
  late SequencerDriver driver;
  late SequencerDrumPlayer player;
  late int kickId;
  late int hatId;
  var micros = 0;
  var clickBpm = 120.0;
  var transportStarts = 0;

  /// What the click does when it starts: beat 0 is 50 ms ahead.
  void startClick() {
    transportStarts++;
    sequencer.start(bpm: clickBpm, beatsPerBar: 4);
    driver.start();
  }

  setUp(() async {
    micros = 0;
    clickBpm = 120;
    transportStarts = 0;
    backend = FakeVoiceBackend();
    sequencer = Sequencer(backend);
    driver = SequencerDriver(sequencer, micros: () => micros);
    player = SequencerDrumPlayer(
      driver,
      clickBpm: () => clickBpm,
      firstBar: () => 0,
      startTransport: startClick,
      loadKit: () async => {
        DrumLane.kick: Float32List(4410),
        DrumLane.snare: Float32List(4410),
        DrumLane.hatClosed: Float32List(2205),
      },
    );
  });

  Future<void> run(WidgetTester tester, double seconds) async {
    for (var step = 0; step < (seconds * 100).round(); step++) {
      backend.now += 0.01;
      micros += 10000;
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// Loads the rock pattern at the click's tempo and notes the sample ids.
  Future<void> loadRock() async {
    await player.load(rock(), clickBpm);
    kickId = 1;
    hatId = 3;
    expect(backend.loaded.keys, [1, 2, 3]);
  }

  List<double> timesOf(int sample) =>
      (backend.live.values
          .where((voice) => voice.sample == sample)
          .map((voice) => voice.at)
          .toList()
        ..sort());

  Future<void> end() async {
    await player.dispose();
    sequencer.stop();
    driver.stop();
  }

  testWidgets('started alone it starts the click and plays from bar 0', (
    tester,
  ) async {
    await loadRock();
    await player.start();
    expect(transportStarts, 1);
    expect(player.playing, isTrue);
    // Kick on beats 1 and 3 at 120 bpm, beat 0 at 50 ms.
    expect(timesOf(kickId).take(2), [0.05, 1.05]);
    await end();
  });

  testWidgets('added while the click runs it starts on the next bar line', (
    tester,
  ) async {
    startClick();
    await run(tester, 0.3);
    await loadRock();
    await player.start();
    expect(transportStarts, 1, reason: 'the click was already running');

    await run(tester, 3);
    // Bar 1 starts two seconds after beat 0.
    expect(timesOf(kickId).first, closeTo(2.05, 1e-9));
    await end();
  });

  testWidgets('a mute is heard at once and loads nothing', (tester) async {
    await loadRock();
    await player.start();
    await run(tester, 0.3);
    player.setLaneGain(DrumLane.hatClosed, 0);
    await run(tester, 2);

    // Hats are 250 ms apart; none starts later than the 40 ms lead after
    // the mute at 0.30 s.
    expect(timesOf(hatId).last, lessThan(0.35));
    expect(timesOf(kickId).last, greaterThan(2));
    expect(backend.loadCount, 3);

    player.setLaneGain(DrumLane.hatClosed, 1);
    await run(tester, 0.5);
    expect(timesOf(hatId).last, greaterThan(2.3));
    await end();
  });

  testWidgets('a new pattern replaces the old one while playing', (
    tester,
  ) async {
    await loadRock();
    await player.start();
    await run(tester, 0.3);
    await player.load(
      MidiPattern(
        name: 'four on the floor',
        bars: 1,
        beatsPerBar: 4,
        stepsPerBeat: 4,
        hits: [
          for (var step = 0; step < 16; step += 4)
            MidiHit(step: step, note: kick, vel: 127),
        ],
      ),
      clickBpm,
    );
    await run(tester, 2);

    final kicks = timesOf(kickId);
    // Every beat now: 0.55, 1.05, 1.55 ... instead of every second beat.
    expect(kicks, containsAll([closeTo(0.55, 1e-9), closeTo(1.55, 1e-9)]));
    expect(timesOf(hatId).last, lessThan(0.35));
    expect(backend.loadCount, 3);
    await end();
  });

  testWidgets('drums follow a tempo change of the click with no reload', (
    tester,
  ) async {
    await loadRock();
    await player.start();
    await run(tester, 1);
    sequencer.edit((at, _) => sequencer.transport.setTempo(60, at: at));
    clickBpm = 60;
    // The notifier reloads on a tempo change; for this player that is free.
    await player.load(rock(), clickBpm);
    await run(tester, 4);

    final kicks = timesOf(kickId).where((at) => at > 1.1).toList();
    // Two beats apart at 60 bpm.
    expect(kicks[1] - kicks[0], closeTo(2, 1e-9));
    expect(backend.loadCount, 3);
    await end();
  });

  testWidgets('steps are reported as they are heard', (tester) async {
    final steps = <int>[];
    final listening = player.stepStream.listen(steps.add);
    await loadRock();
    await player.start();
    await run(tester, 0.6); // 16th notes are 125 ms apart
    expect(steps, [0, 1, 2, 3, 4]);
    // Not awaited: under the test's fake clock that future never completes.
    unawaited(listening.cancel());
    await end();
  });

  testWidgets('stop takes the drums back and leaves the transport running', (
    tester,
  ) async {
    await loadRock();
    await player.start();
    await run(tester, 0.3);
    await player.stop();
    await run(tester, 1);

    expect(player.playing, isFalse);
    expect(sequencer.running, isTrue);
    expect(
      backend.live.values.map((voice) => voice.at),
      everyElement(lessThan(0.35)),
    );
    expect(backend.events.whereType<CancelVoice>(), isNotEmpty);
    await end();
  });

  testWidgets('a tempo that cannot be played is rejected', (tester) async {
    expect(() => player.load(rock(), 0), throwsArgumentError);
    expect(player.start, throwsStateError);
    await end();
  });
}
