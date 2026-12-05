import 'package:flowgroove/models/midi_song.dart';
import 'package:flowgroove/services/audio/midi/backing_stem_builder.dart';
import 'package:flowgroove/services/audio/midi/midi_song_meta_builder.dart';
import 'package:flowgroove/services/audio/midi/midi_track_renderer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a note longer than a second lands in its stem as one render', () async {
    const ppq = 480;
    const rate = 8000;
    MidiSongData songWith(MidiNote note) => MidiSongData(
      ppq: ppq,
      tempos: const [TempoChange(tick: 0, microsPerQuarter: 500000)],
      timeSigs: const [],
      tracks: [
        MidiTrackData(
          index: 0,
          name: 'Pad',
          channel: 0,
          program: 89,
          notes: [note],
        ),
      ],
    );
    // Starts at 0.5 s and sounds for 3 s at 120 bpm: it crosses the builder's
    // one-second mixing chunks twice.
    final song = songWith(
      const MidiNote(tick: ppq, dur: 6 * ppq, pitch: 60, vel: 100),
    );

    final stem = (await buildBackingStems(
      song: song,
      renderBpm: 120,
      sampleRate: rate,
      perTrack: true,
      yieldHook: () {},
    )).values.single;

    final alone = songWith(
      const MidiNote(tick: 0, dur: 6 * ppq, pitch: 60, vel: 100),
    );
    final setting = buildMidiSongMeta(song).tracks.single;
    final whole = renderMidiTrack(
      song: alone,
      track: alone.tracks.single,
      role: setting.effectiveRole,
      program: setting.effectiveProgram,
      sampleRate: rate,
    );
    const start = rate ~/ 2;
    expect(whole.length, greaterThan(3 * rate));
    expect(stem.sublist(start, start + whole.length), whole);
    expect(stem.sublist(0, start), everyElement(0));
  });
}
