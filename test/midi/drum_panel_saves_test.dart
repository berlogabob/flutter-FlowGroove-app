import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flowgroove/models/midi_pattern.dart';
import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/data/drum_practice_provider.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/screens/songs/components/drum_grid_editor.dart';
import 'package:flowgroove/services/audio/midi/drum_map.dart';
import 'package:flowgroove/services/audio/midi/drum_player.dart';
import 'package:flowgroove/services/storage_service.dart';
import 'package:flowgroove/utils/snackbar.dart' show rootScaffoldMessengerKey;
import 'package:flowgroove/widgets/metronome/drum_practice_panel.dart';
import 'package:flowgroove/widgets/midi/midi_import_flow.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../helpers/metronome_test_runtime.dart';
import '../helpers/mocks.mocks.dart';

class _Player implements DrumPlayer {
  @override
  bool playing = false;
  @override
  Stream<int> get stepStream => const Stream.empty();
  @override
  Future<void> load(MidiPattern p, double bpm) async {}
  @override
  Future<void> start() async => playing = true;
  @override
  Future<void> stop() async => playing = false;
  @override
  void setLaneGain(DrumLane lane, double gain) {}
  @override
  Future<void> dispose() async {}
}

class _Repository extends FirestoreLabRepository {
  _Repository()
    : super(firestore: MockFirebaseFirestore(), auth: MockFirebaseAuth());

  final entries = <SongLabEntry>[];
  Completer<void>? answer;

  @override
  Stream<List<SongLabEntry>> watchEntries(String songId, {String? bandId}) =>
      Stream.value(entries);

  /// [answer] set: like Firestore offline, no answer until it comes.
  @override
  Future<void> saveEntry(SongLabEntry entry, {String? bandId}) =>
      answer?.future ?? Future.value();
}

class _Storage extends Fake implements StorageService {
  @override
  Future<String> uploadLabAudio(
    Uint8List bytes, {
    required String? bandId,
    required String songId,
    required String entryId,
    String? objectSuffix,
    String ext = 'm4a',
    String contentType = 'audio/mp4',
  }) async => 'https://example.com/song.mid';
}

class _Picker extends FilePickerPlatform {
  _Picker(this.bytes);

  final List<int> bytes;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
    AndroidSAFOptions? androidSafOptions,
  }) async => FilePickerResult([
    PlatformFile(
      name: 'beat.mid',
      size: bytes.length,
      bytes: Uint8List.fromList(bytes),
    ),
  ]);
}

List<int> _smf(List<int> track) => [
  0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 1, 0xE0, //
  0x4D, 0x54, 0x72, 0x6B, 0, 0, 0, track.length, ...track,
];

// A kick at tick 0 and a snare in bar 6.
final _long = _smf([0, 0x99, 36, 100, 0xCB, 0, 0x99, 38, 100, 0, 0xFF, 47, 0]);
final _noDrums = _smf([0, 0x90, 60, 100, 0, 0xFF, 47, 0]);

SongLabEntry _entry(String id, {bool pattern = true}) => SongLabEntry(
  id: id,
  songId: 'song',
  type: LabEntryType.midi,
  title: '$id title',
  authorId: 'author',
  createdAt: DateTime(2024),
  updatedAt: DateTime(2024),
  midi: pattern
      ? MidiPattern(
          name: 'Beat',
          bars: 1,
          beatsPerBar: 4,
          stepsPerBeat: 4,
          hits: const [MidiHit(step: 0, note: 36, vel: 90)],
        ).toJson()
      : null,
);

void main() {
  late MetronomeTestRuntime runtime;
  late ProviderContainer container;
  late _Repository repo;
  late FilePickerPlatform previous;

  setUp(() {
    previous = FilePickerPlatform.instance;
    runtime = MetronomeTestRuntime();
    repo = _Repository();
    final auth = MockFirebaseAuth();
    final user = MockUser();
    when(auth.currentUser).thenReturn(user);
    when(user.uid).thenReturn('author');
    container = ProviderContainer(
      overrides: [
        ...runtime.overrides,
        firebaseAuthProvider.overrideWithValue(auth),
        firebaseFirestoreProvider.overrideWithValue(MockFirebaseFirestore()),
        drumPlayerProvider.overrideWithValue(_Player()),
        labRepositoryProvider.overrideWithValue(repo),
        storageServiceProvider.overrideWithValue(_Storage()),
        canEditProvider.overrideWith((ref) => true),
      ],
    );
  });

  tearDown(() async {
    FilePickerPlatform.instance = previous;
    container.dispose();
    await runtime.dispose();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1100, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          home: const Scaffold(body: DrumPracticePanel(songId: 'song')),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> import(WidgetTester tester, List<int> bytes) async {
    FilePickerPlatform.instance = _Picker(bytes);
    await open(tester);
    await tester.tap(find.text('Import .mid'));
    await tester.pumpAndSettle();
  }

  testWidgets('a long import says it was cut', (tester) async {
    await import(tester, _long);
    expect(find.text('Only the first 4 bars are used'), findsOneWidget);
    expect(find.text('Save to Song Lab'), findsOneWidget);
  });

  testWidgets('a file without drums is not offered for saving', (tester) async {
    await import(tester, _noDrums);
    expect(find.text('No drum notes found in this file'), findsOneWidget);
    expect(find.text('Save to Song Lab'), findsNothing);
  });

  testWidgets('a broken file is explained in plain words', (tester) async {
    await import(tester, [1, 2, 3, 4, 5]);
    expect(find.text('Not a valid MIDI file'), findsOneWidget);
  });

  testWidgets('an imported pattern save with no answer says where it is', (
    tester,
  ) async {
    repo.answer = Completer<void>();
    await import(tester, _long);
    await tester.tap(find.text('Save to Song Lab'));
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('Save to Song Lab'), findsNothing);
    expect(find.textContaining('saved on this phone'), findsOneWidget);
    // A refusal that arrives later is still told.
    repo.answer!.completeError(StateError('refused'));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('is not saved'), findsOneWidget);
  });

  testWidgets('a MIDI import save with no answer closes and says so', (
    tester,
  ) async {
    repo.answer = Completer<void>();
    FilePickerPlatform.instance = _Picker(_long);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () =>
                    pickAndImportMidi(context, ref, songId: 'song'),
                child: const Text('Add MIDI'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Add MIDI'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.text('Add MIDI'), findsOneWidget);
    expect(find.textContaining('saved on this phone'), findsOneWidget);
  });

  testWidgets('the editor closes when the save gets no answer', (tester) async {
    repo.answer = Completer<void>();
    await open(tester);
    await tester.tap(find.text('New pattern'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drum-cell-kick-0')));
    await tester.tap(find.text('Save'));
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(find.byType(DrumGridEditor), findsNothing);
    expect(find.textContaining('saved on this phone'), findsOneWidget);
  });

  testWidgets('Back after a changed hit asks first', (tester) async {
    await open(tester);
    await tester.tap(find.text('New pattern'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('drum-cell-kick-0')));
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byType(DrumGridEditor), findsOneWidget);
  });

  testWidgets('entries without a drum track are not listed', (tester) async {
    repo.entries.add(_entry('song', pattern: false));
    await open(tester);
    expect(find.text('song title'), findsNothing);
    expect(find.text('No MIDI patterns yet'), findsOneWidget);
  });
}
