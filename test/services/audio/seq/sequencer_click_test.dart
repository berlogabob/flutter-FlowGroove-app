import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/providers/metronome_runtime_providers.dart';
import 'package:flowgroove/services/audio/seq/click_track.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_voice_backend.dart';

MetronomePlaybackConfig config({
  int beats = 4,
  int perBeat = 1,
  List<List<BeatMode>>? modes,
  int countInBars = 0,
}) => MetronomePlaybackConfig(
  bpm: 120,
  accentBeats: beats,
  regularBeats: perBeat,
  beatModes:
      modes ??
      [
        for (var beat = 0; beat < beats; beat++)
          [
            if (beat == 0) BeatMode.accent else BeatMode.normal,
            for (var sub = 1; sub < perBeat; sub++) BeatMode.normal,
          ],
      ],
  waveType: 'sine',
  volume: 0.5,
  accentEnabled: true,
  accentFrequency: 1600,
  beatFrequency: 800,
  accentBeatFrequency: 2000,
  hapticsEnabled: false,
  countInBars: countInBars,
);

/// A clock that moves one mix buffer between any two readings, as a real
/// mixer's does when a reading falls on a buffer boundary.
class SteppingBackend extends FakeVoiceBackend {
  double _time = 0;

  @override
  double get now => (_time += 0.0116) - 0.0116;

  @override
  set now(double value) => _time = value;
}

void main() {
  late FakeVoiceBackend backend;
  late Sequencer sequencer;
  late ClickTrack click;

  /// Starts a click whose sample id is the tick's pitch in Hz.
  void start(MetronomePlaybackConfig c, {int maxLive = 400}) {
    backend = FakeVoiceBackend();
    sequencer = Sequencer(backend, maxLive: maxLive);
    click = ClickTrack(c, (_, tick) => tick.frequency.round());
    sequencer.tracks.add(click);
    sequencer.start(bpm: c.bpm.toDouble(), beatsPerBar: c.accentBeats);
  }

  /// Lets [seconds] pass, pumping every 30 ms like the real driver.
  void run(double seconds) {
    final until = backend.now + seconds;
    while (backend.now < until) {
      backend.now += 0.03;
      sequencer.pump();
    }
  }

  List<double> played() => [
    for (final event in backend.events.whereType<PlayVoice>()) event.at,
  ];

  List<MetronomePlaybackTick> heard() =>
      sequencer.takeDue(backend.now).cast<MetronomePlaybackTick>();

  test('each click is scheduled once, on the grid, up to the horizon', () {
    start(config());
    // Beat 0 is 50 ms ahead; two seconds of music are kept scheduled.
    expect(backend.startTimes, [0.05, 0.55, 1.05, 1.55]);

    run(10);
    final times = played();
    for (var beat = 0; beat < times.length; beat++) {
      expect(times[beat], closeTo(0.05 + beat * 0.5, 1e-9));
    }
    expect(times.length, greaterThan(20));
    expect(sequencer.lateDropped, 0);
  });

  test('a tick picks its sound; a silent tick plays nothing but reports', () {
    start(
      config(
        modes: const [
          [BeatMode.accent],
          [BeatMode.normal],
          [BeatMode.silent],
          [BeatMode.normal],
        ],
      ),
    );
    final voices = backend.events.whereType<PlayVoice>().toList();
    expect(voices.map((v) => v.sample), [2000, 1600, 1600]);
    expect(voices.map((v) => v.at), [0.05, 0.55, 1.55]);
    backend.now = 1.6;
    expect(heard().map((tick) => tick.index), [0, 1, 2, 3]);
  });

  test('subdivisions divide the beat', () {
    start(config(perBeat: 2));
    expect(backend.startTimes.take(4), [0.05, 0.3, 0.55, 0.8]);
    backend.now = 2;
    expect(heard().map((tick) => tick.index), [0, 1, 2, 3, 4, 5, 6, 7]);
  });

  test('a tempo change is heard at once and keeps the phase', () {
    start(config());
    backend.now = 1;
    sequencer.edit((at, _) => sequencer.transport.setTempo(60, at: at));

    // Beats 0 and 1 are untouched. Beat 2 was 10 ms after the change point
    // (1.04 s) at 120 bpm, so at 60 bpm it is 20 ms after it.
    expect(backend.startTimes, [
      0.05,
      0.55,
      closeTo(1.06, 1e-9),
      closeTo(2.06, 1e-9),
    ]);
    expect(backend.events.whereType<CancelVoice>(), hasLength(2));
  });

  test('a stall past the horizon skips the missed clicks, no burst', () {
    start(config());
    backend.now = 7;
    sequencer.pump();

    // Beats 4..13 fell into the stall; beat 14 is the first one playable.
    expect(sequencer.lateDropped, 10);
    final resumed = played().skip(4).toList();
    expect(resumed.first, closeTo(7.05, 1e-9));
    expect(resumed, everyElement(greaterThanOrEqualTo(7.04)));
  });

  test('the voice budget delays scheduling but never skips a click', () {
    start(config(), maxLive: 2);
    expect(backend.startTimes, [0.05, 0.55]);

    run(10);
    final times = played();
    for (var beat = 0; beat < times.length; beat++) {
      expect(times[beat], closeTo(0.05 + beat * 0.5, 1e-9));
    }
    expect(times.length, greaterThan(18));
    expect(sequencer.lateDropped, 0);
    expect(sequencer.liveVoices, lessThanOrEqualTo(2));
  });

  test('ticks are reported when heard, and count-in bars are flagged', () {
    start(config(countInBars: 1));
    backend.outputLatency = 0.1;

    backend.now = 0.1;
    expect(heard(), isEmpty);
    expect(sequencer.nextDueTime, closeTo(0.15, 1e-9));
    backend.now = 0.16;
    expect(heard().single.isCountIn, isTrue);

    run(2.05); // past 2.2 s: beats 1..4 have been heard
    final ticks = heard();
    expect(ticks.map((tick) => tick.index), [1, 2, 3, 0]);
    expect(ticks.map((tick) => tick.isCountIn), [true, true, true, false]);
  });

  test('a new bar length starts at the next bar line', () {
    start(config());
    backend.now = 0.2;
    sequencer.edit((_, beat) {
      sequencer.transport.setBeatsPerBar(3, fromBeat: beat);
      click.config = config(beats: 3);
    });

    run(5);
    expect(heard().map((tick) => tick.index).take(10), [
      0, 1, 2, 3, // the bar that was sounding plays out
      0, 1, 2,
      0, 1, 2,
    ]);
    // What will sound, without the voices the edit took back.
    final times = backend.startTimes;
    for (var beat = 0; beat < times.length; beat++) {
      expect(times[beat], closeTo(0.05 + beat * 0.5, 1e-9));
    }
  });

  test('a clock that steps between readings costs no click', () {
    backend = SteppingBackend();
    sequencer = Sequencer(backend);
    click = ClickTrack(config(), (_, tick) => tick.frequency.round());
    sequencer.tracks.add(click);
    sequencer.start(bpm: 120, beatsPerBar: 4);
    // The first click is 50 ms after the reading the start was based on.
    expect(backend.startTimes.first, closeTo(0.05, 1e-9));

    backend.now = 1;
    sequencer.edit((at, _) => sequencer.transport.setTempo(60, at: at));
    expect(sequencer.lateDropped, 0);
    // Beat 2 is still there, moved to the new tempo.
    expect(backend.startTimes[2], closeTo(1.06, 1e-9));
  });

  test('a second change in a bar that is playing out keeps its pattern', () {
    start(config());
    backend.now = 0.2;
    sequencer.edit((_, beat) {
      sequencer.transport.setBeatsPerBar(3, fromBeat: beat);
      click.config = config(beats: 3);
    });
    // Still inside the four-beat bar: a tempo nudge, same three beats.
    backend.now = 0.5;
    sequencer.edit((at, _) {
      sequencer.transport.setTempo(121, at: at);
      click.config = config(beats: 3);
    });

    run(5);
    expect(heard().map((tick) => tick.index).take(10), [
      0, 1, 2, 3, // not 0, 1, 2, 0: beat 4 is not a second downbeat
      0, 1, 2,
      0, 1, 2,
    ]);
  });

  test('two tracks on one beat are placed once when voices run out', () {
    backend = FakeVoiceBackend();
    sequencer = Sequencer(backend, maxLive: 3);
    sequencer.tracks
      ..add(ClickTrack(config(), (_, tick) => 1))
      ..add(ClickTrack(config(), (_, tick) => 2));
    sequencer.start(bpm: 120, beatsPerBar: 4);
    run(10);

    final perTime = <double, List<int>>{};
    for (final voice in backend.live.values) {
      perTime.putIfAbsent(voice.at, () => []).add(voice.sample);
    }
    expect(perTime.length, greaterThan(18));
    // One voice of each track on every beat: never a third, never a lone one.
    expect(
      perTime.values.map((samples) => samples..sort()),
      everyElement([1, 2]),
    );
    expect(sequencer.lateDropped, 0);
    // Each beat that has sounded reports its two ticks once.
    final sounded = perTime.keys.where((at) => at <= backend.now).length;
    expect(sequencer.takeDue(backend.now), hasLength(sounded * 2));
  });

  test('the device is held running from start to stop', () {
    start(config());
    expect(backend.holds, [true]);
    sequencer.stop();
    expect(backend.holds, [true, false]);
  });

  test('stop takes back everything that has not played', () {
    start(config());
    sequencer.stop();
    expect(backend.live, isEmpty);
    backend.now = 5;
    sequencer.pump();
    expect(backend.live, isEmpty);
    expect(sequencer.takeDue(5), isEmpty);
  });
}
