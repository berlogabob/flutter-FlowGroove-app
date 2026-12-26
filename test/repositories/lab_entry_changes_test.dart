import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/audio_region.dart';
import 'package:flowgroove/models/midi_song.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/repositories/firestore_timeout.dart';
import 'package:flowgroove/repositories/lab_entry_changes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_lab_firestore.dart';
import '../helpers/mocks.mocks.dart';

AudioRegion _region(String id, int start, int end, {bool skip = false}) =>
    AudioRegion(id: id, name: id, startMs: start, endMs: end, skip: skip);

final _a = _region('a', 0, 10000);
final _b = _region('b', 10000, 20000);

SongLabEntry _recording({
  List<AudioRegion>? regions,
  List<AudioMarker> notes = const [],
  String? body,
  String url = 'take.wav',
}) => SongLabEntry(
  id: 'entry',
  songId: 'song',
  bandId: 'band',
  type: LabEntryType.recording,
  title: 'Take',
  body: body,
  authorId: 'user',
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
  attachmentIds: [url],
  regions: regions ?? [_a, _b],
  notes: notes,
);

List<(String, int, int)> _shape(SongLabEntry entry) => [
  for (final r in entry.regions) (r.id, r.startMs, r.endMs),
];

/// Never answers transactions, like a connection that is there in name only.
class _SlowFirestore extends FakeLabFirestore {
  _SlowFirestore(super.entry);
  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) => Completer<T>().future;
}

FirestoreLabRepository _repository(FakeLabFirestore db) {
  final auth = MockFirebaseAuth();
  final user = MockUser();
  when(auth.currentUser).thenReturn(user);
  when(user.uid).thenReturn('user');
  return FirestoreLabRepository(firestore: db, auth: auth);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('merging two edits', () {
    SongLabEntry merge(
      SongLabEntry base,
      SongLabEntry mine,
      SongLabEntry theirs,
    ) => mergeLabEntry(base, mine, theirs);

    test('nothing changed writes nothing', () {
      final entry = _recording();
      expect(labEntryUpdate(entry, entry.copyWith()), isEmpty);
    });

    test('a title is written alone', () {
      final entry = _recording();
      expect(
        labEntryUpdate(entry, entry.copyWith(title: 'New')).keys,
        unorderedEquals(['title', 'updatedAt']),
      );
    });

    test('a moved edge and a cut in the same part both stay', () {
      final base = _recording();
      final mine = _recording(regions: moveBoundary(base.regions, 0, 12000));
      final theirs = _recording(
        regions: [_region('a', 0, 5000), _region('new', 5000, 10000), _b],
      );
      expect(_shape(merge(base, mine, theirs)), [
        ('a', 0, 5000),
        ('new', 5000, 12000),
        ('b', 12000, 20000),
      ]);
    });

    test('a removed part stays removed, without a hole', () {
      final base = _recording();
      final mine = _recording(regions: moveBoundary(base.regions, 0, 12000));
      final theirs = _recording(regions: mergeRegion(base.regions, 1));
      expect(_shape(merge(base, mine, theirs)), [('a', 0, 20000)]);
      expect(_shape(merge(base, theirs, mine)), [('a', 0, 20000)]);
    });

    test('two first cuts make one map', () {
      final base = _recording(regions: []);
      final mine = _recording(
        regions: [_region('m1', 0, 5000), _region('m2', 5000, 20000)],
      );
      final theirs = _recording(
        regions: [_region('t1', 0, 12000), _region('t2', 12000, 20000)],
      );
      expect(_shape(merge(base, mine, theirs)), [
        ('m1', 0, 5000),
        ('m2', 5000, 12000),
        ('t2', 12000, 20000),
      ]);
    });

    test('a whole new map replaces the old one', () {
      final base = _recording();
      final mine = _recording(regions: [_region('new', 0, 20000)]);
      final theirs = _recording(
        regions: [
          _a.copyWith(name: 'X'),
          _b,
        ],
      );
      expect(_shape(merge(base, mine, theirs)), [('new', 0, 20000)]);
    });

    test('a part shown again loses its skip mark', () {
      final base = _recording(
        regions: [_region('a', 0, 10000, skip: true), _b],
      );
      final mine = _recording(regions: [_a, _b]);
      final theirs = _recording(
        regions: [
          _region('a', 0, 10000, skip: true),
          _b.copyWith(name: 'X'),
        ],
      );
      final merged = merge(base, mine, theirs);
      expect(merged.regions.map((r) => r.skip), [false, false]);
      expect(merged.regions.last.name, 'X');
    });

    test('an old map with a hole in it is not reshaped by a rename', () {
      final gap = _region('b', 11000, 20000);
      final base = _recording(regions: [_a, gap]);
      final mine = _recording(
        regions: [
          _a.copyWith(name: 'X'),
          gap,
        ],
      );
      final theirs = _recording(
        regions: [
          _a,
          gap.copyWith(name: 'Y'),
        ],
      );
      final merged = merge(base, mine, theirs);
      expect(merged.regions.map((r) => r.name), ['X', 'Y']);
      expect(merged.regions.map((r) => r.startMs), [0, 11000]);
    });

    test('notes from both stay, in time order; a removed one is gone', () {
      const old = (ms: 5000, text: 'old');
      final base = _recording(notes: [old]);
      final mine = _recording(notes: [(ms: 9000, text: 'mine')]);
      final theirs = _recording(notes: [(ms: 1000, text: 'theirs'), old]);
      expect(merge(base, mine, theirs).notes, [
        (ms: 1000, text: 'theirs'),
        (ms: 9000, text: 'mine'),
      ]);
    });

    test('notes kept as text lines move over, other text is not touched', () {
      final base = _recording(body: 'Room mic\n00:05 old');
      final mine = base.copyWith(
        notes: [(ms: 5000, text: 'old'), (ms: 9000, text: 'mine')],
        body: 'Room mic',
      );
      final theirs = _recording(body: 'Room mic, take two\n00:05 old');
      final merged = merge(base, mine, theirs);
      expect(merged.body, 'Room mic, take two');
      expect(merged.notes, [(ms: 5000, text: 'old'), (ms: 9000, text: 'mine')]);
    });

    test('a grid taken away is removed', () {
      final base = _recording().copyWith(grid: const AudioGrid(bpm: 120));
      final update = labEntryUpdate(base, base.copyWith(clearGrid: true));
      expect(update.containsKey('grid'), isTrue);
      expect(update['grid'], isNull);
    });

    test('fields this version does not know stay on a track', () {
      const track = MidiTrackMeta(
        index: 0,
        name: 'Bass',
        channel: 0,
        program: 33,
        detectedRole: MidiRole.bass,
        noteCount: 1,
        minPitch: 40,
        maxPitch: 40,
        programOverride: 34,
      );
      SongLabEntry entry(MidiTrackMeta track) => SongLabEntry(
        id: 'midi',
        songId: 'song',
        type: LabEntryType.midi,
        authorId: 'user',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        midiSong: MidiSongMeta(ppq: 480, initialBpm: 120, tracks: [track]),
      );
      final base = entry(track);
      final update = labEntryUpdate(
        base,
        entry(track.copyWith(mute: true, programOverride: null)),
        stored: {
          ...base.toJson(),
          'midiSong': {
            ...base.midiSong!.toJson(),
            'tracks': [
              {...track.toJson(), 'pan': 0.5},
            ],
          },
        },
      );
      expect(update.keys, unorderedEquals(['midiSong.tracks', 'updatedAt']));
      final saved =
          (update['midiSong.tracks']! as List).single as Map<String, dynamic>;
      expect(saved['pan'], 0.5);
      expect(saved['mute'], isTrue);
      expect(saved.containsKey('programOverride'), isFalse);
    });
  });

  group('saving', () {
    final entry = _recording();
    final renamed = _recording(
      regions: [
        _a.copyWith(name: 'Verse'),
        _b,
      ],
    );

    test('offline edits queue and land together after reconnecting', () async {
      final db = FakeLabFirestore(entry)..offline = true;
      final repo = _repository(db);
      final edits = LabEntryEdits(entry);
      final second = _recording(
        regions: [
          renamed.regions.first,
          _b.copyWith(name: 'Chorus'),
        ],
      );
      final saves = Future.wait([
        edits.save(repo, renamed, bandId: 'band'),
        edits.save(repo, second, bandId: 'band'),
        edits.save(repo, second.copyWith(title: 'Best'), bandId: 'band'),
      ]);
      await pumpEventQueue();
      expect(db.queued, hasLength(3));
      expect(db.stored.regions.first.name, 'a');

      db.reconnect();
      await saves;
      expect(db.stored.regions.map((r) => r.name), ['Verse', 'Chorus']);
      expect(db.stored.title, 'Best');
    });

    test('an edit joins the writes this device still has queued', () async {
      final db = FakeLabFirestore(entry)..offline = true;
      final repo = _repository(db);
      final first = repo.saveChanges(entry, renamed, bandId: 'band');
      await pumpEventQueue();
      db.offline = false; // Back online, the queue not sent yet.
      final transactions = db.transactions;
      await repo.saveChanges(
        renamed,
        _recording(
          regions: [
            renamed.regions.first,
            _b.copyWith(name: 'Chorus'),
          ],
        ),
        bandId: 'band',
      );
      db.reconnect();
      await first;
      expect(db.transactions, transactions);
      expect(db.writes.last['regions'].toString(), contains('Verse'));
      expect(db.writes.last['regions'].toString(), contains('Chorus'));
    });

    testWidgets('a connection too slow to answer queues the edit', (
      tester,
    ) async {
      final db = _SlowFirestore(entry);
      final save = _repository(db).saveChanges(entry, renamed, bandId: 'band');
      await tester.pump(const Duration(seconds: 6));
      await save;
      expect(db.stored.regions.first.name, 'Verse');
    });

    test('an edit of a deleted entry fails and does not bring it back', () {
      final db = FakeLabFirestore(entry)..server = null;
      return expectLater(
        _repository(db).saveChanges(entry, renamed, bandId: 'band'),
        throwsA(
          isA<ApiError>().having((e) => e.type, 'type', ErrorType.notFound),
        ),
      ).then((_) => expect(db.writes, isEmpty));
    });

    test('times for a file that was trimmed elsewhere are refused', () async {
      final db = FakeLabFirestore(entry);
      final repo = _repository(db);
      db.saveElsewhere(_recording(url: 'trimmed.wav'));
      await expectLater(
        repo.saveChanges(entry, renamed, bandId: 'band'),
        throwsA(isA<ApiError>()),
      );
      // A waveform drawn from the old file is of no use, but no error either.
      await repo.saveChanges(
        entry,
        entry.copyWith(peaks: [1, 2, 3], peaksRms: true),
        bandId: 'band',
      );
      expect(db.writes, isEmpty);
      // The title has nothing to do with the file.
      await repo.saveChanges(
        entry,
        entry.copyWith(title: 'New'),
        bandId: 'band',
      );
      expect(db.stored.title, 'New');
      expect(db.stored.attachmentIds, ['trimmed.wav']);
    });

    test('a failed edit is sent again with the next one', () async {
      final db = FakeLabFirestore(entry);
      final repo = _repository(db);
      final edits = LabEntryEdits(entry);
      db.server = null;
      await expectLater(
        edits.save(repo, renamed, bandId: 'band'),
        throwsA(isA<ApiError>()),
      );
      db.saveElsewhere(entry);
      await edits.save(
        repo,
        renamed.copyWith(notes: [(ms: 1, text: 'n')]),
        bandId: 'band',
      );
      expect(db.stored.regions.first.name, 'Verse');
      expect(db.stored.notes, [(ms: 1, text: 'n')]);
    });

    testWidgets('an edit refused after a long wait is sent again too', (
      tester,
    ) async {
      final db = FakeLabFirestore(entry)..offline = true;
      final repo = _repository(db);
      final edits = LabEntryEdits(entry);
      final given = expectLater(
        edits.save(repo, renamed, bandId: 'band'),
        throwsA(isA<WriteStillWaiting>()),
      );
      await tester.pump(const Duration(seconds: 31));
      await given;
      db
        ..writesRefused = true
        ..reconnect();
      await tester.pump();
      db.writesRefused = false;
      final again = edits.save(repo, renamed, bandId: 'band');
      await tester.pump(const Duration(seconds: 6));
      await again;
      expect(db.stored.regions.first.name, 'Verse');
    });
  });
}
