import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/midi_song.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/data/backing_transport_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/metronome_provider.dart';
import 'package:flowgroove/providers/data/midi_song_provider.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/widgets/app_sheet.dart';
import 'package:flowgroove/widgets/midi/arrangement_sheet.dart';
import 'package:flowgroove/widgets/practice/launchpad_view.dart';
import 'package:flowgroove/widgets/practice/note_editor_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_lab_firestore.dart';
import '../helpers/mocks.mocks.dart';
import '../helpers/two_phones.dart' show deviceNetwork;

class _Metronome extends MetronomeNotifier {
  @override
  MetronomeState build() => MetronomeState.initial().copyWith(bpm: 124);
}

class _Transport extends BackingTransportNotifier {
  @override
  BackingTransportState build() => const BackingTransportState();
  @override
  Future<void> attach(SongLabEntry entry, List<Section> sections) async {}
  @override
  void muteStem(String role, {bool mute = true}) {}
}

const _midi = MidiSongData(
  ppq: 480,
  tempos: [],
  timeSigs: [],
  tracks: [
    MidiTrackData(
      index: 0,
      name: 'Bass',
      channel: 0,
      program: 33,
      notes: [MidiNote(tick: 0, dur: 480 * 16, pitch: 40, vel: 100)],
    ),
    MidiTrackData(
      index: 1,
      name: 'Drums',
      channel: 9,
      program: 0,
      notes: [MidiNote(tick: 0, dur: 480, pitch: 36, vel: 100)],
    ),
  ],
);

MidiTrackMeta _bass({List<int>? notes}) => MidiTrackMeta(
  index: 0,
  name: 'Bass',
  channel: 0,
  program: 33,
  detectedRole: MidiRole.bass,
  noteCount: 1,
  minPitch: 40,
  maxPitch: 40,
  editedNotes: notes,
);

MidiTrackMeta _drums({bool mute = false}) => MidiTrackMeta(
  index: 1,
  name: 'Drums',
  channel: 9,
  program: 0,
  detectedRole: MidiRole.drums,
  noteCount: 1,
  minPitch: 36,
  maxPitch: 36,
  mute: mute,
);

SongLabEntry _entry(List<MidiTrackMeta> tracks) => SongLabEntry(
  id: 'midi',
  songId: 'song',
  type: LabEntryType.midi,
  title: 'Backing',
  authorId: 'user',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  midiSong: MidiSongMeta(
    fileUrl: 'test.mid',
    ppq: 480,
    initialBpm: 124,
    tracks: tracks,
  ),
);

/// What another device saves while this one still shows the old entry.
SongLabEntry _elsewhere() => _entry([
  _bass(notes: [0, 240, 45, 90]),
  _drums(mute: true),
]).copyWith(title: 'New name', notes: [(ms: 1, text: 'louder')]);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    deviceNetwork('wifi');
  });

  Future<void> pump(
    WidgetTester tester,
    FakeLabFirestore db,
    Widget child,
  ) async {
    await tester.binding.setSurfaceSize(const Size(500, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('user');
    final song = Song(
      id: 'song',
      title: 'Song',
      artist: 'Artist',
      sections: [Section(id: 'intro', name: 'Intro')],
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          songsProvider.overrideWith((ref) => Stream.value([song])),
          labRepositoryProvider.overrideWithValue(
            FirestoreLabRepository(firestore: db, auth: auth),
          ),
          canEditProvider.overrideWithValue(true),
          metronomeProvider.overrideWith(_Metronome.new),
          backingTransportProvider.overrideWith(_Transport.new),
          midiSongProvider.overrideWith((ref, entry) async => _midi),
        ],
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapMute(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Mute Bass'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  }

  testWidgets('saving the arrangement keeps what another device changed', (
    tester,
  ) async {
    final entry = _entry([_bass(), _drums()]);
    final db = FakeLabFirestore(entry);
    await pump(tester, db, ArrangementSheet(entry: entry));
    db.saveElsewhere(_elsewhere());

    await tester.tap(find.byTooltip('Increase File starts at bar 0'));
    await tester.pump();
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final stored = db.stored;
    expect(stored.midiSong!.startBar, 1);
    expect(stored.title, 'New name');
    expect(stored.notes, [(ms: 1, text: 'louder')]);
    expect(stored.midiSong!.tracks[0].editedNotes, [0, 240, 45, 90]);
    expect(stored.midiSong!.tracks[1].mute, isTrue);
  });

  for (final tracks in [
    <MidiTrackMeta>[],
    [_bass(), _drums()],
  ]) {
    testWidgets('muting a track keeps what another device changed '
        '(${tracks.length} tracks known)', (tester) async {
      final entry = _entry(tracks);
      final db = FakeLabFirestore(entry);
      await pump(tester, db, LaunchpadView(entry: entry, sections: const []));
      db.saveElsewhere(_elsewhere());

      await tapMute(tester);

      final stored = db.stored;
      expect(stored.title, 'New name');
      expect(stored.notes, [(ms: 1, text: 'louder')]);
      expect(stored.midiSong!.tracks[0].mute, isTrue);
      expect(stored.midiSong!.tracks[0].editedNotes, [0, 240, 45, 90]);
      expect(stored.midiSong!.tracks[1].mute, isTrue);
    });
  }

  testWidgets('a mixer change right after a note edit keeps the new notes', (
    tester,
  ) async {
    final entry = _entry([
      _bass(notes: [0, 480, 40, 100]),
      _drums(),
    ]);
    final db = FakeLabFirestore(entry);
    await pump(tester, db, LaunchpadView(entry: entry, sections: const []));
    await tester.tap(find.byTooltip('Edit notes of Bass'));
    await tester.pumpAndSettle();
    final sheet = find.byType(NoteEditorSheet);
    // One note out, another in: as many values as before.
    tester.widget<NoteEditorSheet>(sheet).onApply([480, 480, 43, 100]);
    Navigator.of(tester.element(sheet)).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(db.stored.midiSong!.tracks[0].editedNotes, [480, 480, 43, 100]);

    await tapMute(tester);
    expect(db.stored.midiSong!.tracks[0].mute, isTrue);
    expect(db.stored.midiSong!.tracks[0].editedNotes, [480, 480, 43, 100]);
  });

  testWidgets('a mute taken back at once is saved both times', (tester) async {
    final entry = _entry([_bass(), _drums()]);
    final db = FakeLabFirestore(entry);
    await pump(tester, db, LaunchpadView(entry: entry, sections: const []));
    await tapMute(tester);
    expect(db.stored.midiSong!.tracks[0].mute, isTrue);
    await tapMute(tester);
    expect(db.stored.midiSong!.tracks[0].mute, isFalse);
  });

  testWidgets('the mixer shows and keeps what arrives from another device', (
    tester,
  ) async {
    final entry = _entry([_bass(), _drums()]);
    final db = FakeLabFirestore(entry);
    final shown = ValueNotifier(entry);
    addTearDown(shown.dispose);
    await pump(
      tester,
      db,
      ValueListenableBuilder(
        valueListenable: shown,
        builder: (_, entry, _) =>
            LaunchpadView(entry: entry, sections: const []),
      ),
    );
    await tester.tap(find.byTooltip('Mute Bass'));
    await tester.pump();
    // Arrives before the mute above is saved.
    db.saveElsewhere(_elsewhere());
    shown.value = db.stored;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    bool muted(String track) =>
        tester
            .widget<IconButton>(
              find.ancestor(
                of: find.byTooltip('Mute $track'),
                matching: find.byType(IconButton),
              ),
            )
            .isSelected ??
        false;
    expect(muted('Bass'), isTrue);
    expect(muted('Drums'), isTrue);
    final tracks = db.stored.midiSong!.tracks;
    expect(tracks.map((t) => t.mute), [true, true]);
    expect(tracks[0].editedNotes, [0, 240, 45, 90]);
  });

  Future<ValueNotifier<bool>> pumpLeavable(
    WidgetTester tester,
    FakeLabFirestore db,
    SongLabEntry entry,
  ) async {
    final open = ValueNotifier(true);
    addTearDown(open.dispose);
    await pump(
      tester,
      db,
      ValueListenableBuilder(
        valueListenable: open,
        builder: (_, open, _) => open
            ? LaunchpadView(entry: entry, sections: const [])
            : const SizedBox(),
      ),
    );
    return open;
  }

  testWidgets('a mixer change is saved when the launchpad is left at once', (
    tester,
  ) async {
    final entry = _entry([_bass(), _drums()]);
    final db = FakeLabFirestore(entry);
    final open = await pumpLeavable(tester, db, entry);
    await tester.tap(find.byTooltip('Mute Bass'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(db.writes, isEmpty);
    open.value = false;
    await tester.pumpAndSettle();
    expect(db.writes, hasLength(1));
    expect(db.stored.midiSong!.tracks[0].mute, isTrue);
  });

  testWidgets('swiping the note editor away asks before it drops a change', (
    tester,
  ) async {
    final entry = _entry([
      _bass(notes: [0, 480, 40, 100]),
      _drums(),
    ]);
    final db = FakeLabFirestore(entry);
    await pump(tester, db, LaunchpadView(entry: entry, sections: const []));
    await tester.tap(find.byTooltip('Edit notes of Bass'));
    await tester.pumpAndSettle();
    final sheet = find.byType(NoteEditorSheet);
    await tester.tap(find.bySemanticsLabel('E2 step 6'));
    await tester.pump();

    await tester.fling(find.byType(SheetHandle), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(sheet, findsOneWidget);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(sheet, findsNothing);
    expect(db.writes, isEmpty);
  });
}
