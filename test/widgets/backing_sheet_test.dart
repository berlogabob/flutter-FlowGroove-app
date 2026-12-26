import 'package:flowgroove/models/midi_song.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/widgets/metronome/backing_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SongLabEntry _song(int tracks) => SongLabEntry(
  id: '$tracks',
  songId: 'song',
  type: LabEntryType.midi,
  title: 'Song $tracks',
  authorId: 'user',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  midiSong: MidiSongMeta(
    fileUrl: 'https://example.com/song.mid',
    ppq: 480,
    initialBpm: 120,
    tracks: [
      for (var i = 0; i < tracks; i++)
        MidiTrackMeta(
          index: i,
          name: 'Piano',
          channel: 0,
          program: 0,
          noteCount: 1,
          minPitch: 60,
          maxPitch: 60,
          detectedRole: MidiRole.keys,
        ),
    ],
  ),
);

void main() {
  testWidgets('one instrument is not "1 instruments"', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          labEntriesProvider.overrideWith(
            (ref, key) => Stream.value([_song(1), _song(2)]),
          ),
          canEditProvider.overrideWithValue(false),
        ],
        child: const MaterialApp(
          home: Scaffold(body: BackingSheet(songId: 'song')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 instrument'), findsOneWidget);
    expect(find.text('2 instruments'), findsOneWidget);
  });
}
