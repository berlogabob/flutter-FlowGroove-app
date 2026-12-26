import 'dart:typed_data';

import 'package:flowgroove/models/song_lab.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/firestore_lab_repository.dart';
import 'package:flowgroove/screens/recorder_screen.dart';
import 'package:flowgroove/screens/songs/components/lab_recording_sheet.dart';
import 'package:flowgroove/services/audio/audio_file_cache.dart';
import 'package:flowgroove/services/storage_service.dart';
import 'package:flowgroove/widgets/custom_button.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';

import '../helpers/mocks.mocks.dart';
import '../helpers/no_disk.dart';

class _Identity extends AppUserNotifier {
  @override
  AsyncValue<AppUser?> build() =>
      AsyncData(AppUser(uid: 'u1', createdAt: DateTime(2026)));
  AsyncValue<AppUser?> get identity => state;
  set identity(AsyncValue<AppUser?> value) => state = value;
}

class _Storage extends StorageService {
  bool offline = false;
  final sent = <({String entryId, List<int> bytes})>[];

  @override
  Future<String> uploadLabAudio(
    Uint8List bytes, {
    required String? bandId,
    required String songId,
    required String entryId,
    String? objectSuffix,
    String ext = 'm4a',
    String contentType = 'audio/mp4',
  }) async {
    sent.add((entryId: entryId, bytes: List.of(bytes)));
    if (offline) throw StateError('offline');
    return 'https://example.test/$entryId.$ext';
  }
}

class _Repo extends FirestoreLabRepository {
  _Repo() : super(firestore: MockFirebaseFirestore(), auth: MockFirebaseAuth());
  final saved = <SongLabEntry>[];

  @override
  Stream<List<SongLabEntry>> watchEntries(String songId, {String? bandId}) =>
      Stream.value(const []);

  @override
  Future<SongLabEntry?> readEntryFromServer(
    String songId,
    String entryId, {
    String? bandId,
  }) async => saved.where((e) => e.id == entryId).firstOrNull;

  @override
  Future<void> saveEntry(SongLabEntry entry, {String? bandId}) async =>
      saved.add(entry);
}

Future<({_Storage storage, _Repo repo, _Identity identity})> _recorder(
  WidgetTester tester,
) async {
  final storage = _Storage();
  final repo = _Repo();
  final identity = _Identity();
  final auth = MockFirebaseAuth();
  final user = MockUser();
  when(user.uid).thenReturn('u1');
  when(auth.currentUser).thenReturn(user);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        firebaseAuthProvider.overrideWith((ref) => auth),
        appUserProvider.overrideWith(() => identity),
        labRepositoryProvider.overrideWithValue(repo),
        storageServiceProvider.overrideWithValue(storage),
        songsProvider.overrideWith((ref) => Stream.value(const [])),
      ],
      child: const MaterialApp(home: RecorderScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return (storage: storage, repo: repo, identity: identity);
}

/// A button on the unsent take's card, not the snackbar's.
Finder _onCard(String label) => find.descendant(
  of: find.byType(Card),
  matching: find.widgetWithText(TextButton, label),
);

/// Records nothing real: the sheet hands back a finished take.
Future<void> _finishTake(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(LabRecordingSheet))).pop(
    LabRecordingResult(
      bytes: Uint8List.fromList([7, 8, 9]),
      ext: 'aac',
      title: 'Bridge riff',
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _record(WidgetTester tester) async {
  await tester.tap(find.text('Record').first);
  await tester.pumpAndSettle();
}

void main() {
  withoutDisk();
  final defaultAudioFileCache = audioFileCache;
  setUp(() => audioFileCache = (_, _) async => null);
  tearDown(() => audioFileCache = defaultAudioFileCache);

  testWidgets('a failed upload keeps the take and Retry sends it', (
    tester,
  ) async {
    final (:storage, :repo, identity: _) = await _recorder(tester);
    storage.offline = true;
    await _record(tester);
    await _finishTake(tester);

    expect(find.text('Bridge riff'), findsOneWidget);
    expect(find.text('Not uploaded yet'), findsOneWidget);

    storage.offline = false;
    await tester.tap(_onCard('Retry'));
    await tester.pumpAndSettle();

    expect(storage.sent.last.bytes, [7, 8, 9]);
    expect(storage.sent.last.entryId, storage.sent.first.entryId);
    expect(repo.saved.single.title, 'Bridge riff');
    expect(find.text('Not uploaded yet'), findsNothing);
  });

  testWidgets('the upload failure message offers Retry too', (tester) async {
    final (:storage, :repo, identity: _) = await _recorder(tester);
    storage.offline = true;
    await _record(tester);
    await _finishTake(tester);

    storage.offline = false;
    await tester.tap(find.widgetWithText(SnackBarAction, 'Retry'));
    await tester.pumpAndSettle();

    expect(repo.saved.single.title, 'Bridge riff');
    expect(find.text('Not uploaded yet'), findsNothing);
  });

  testWidgets('a take finished while access is being checked is kept', (
    tester,
  ) async {
    final (:storage, :repo, :identity) = await _recorder(tester);
    await _record(tester);
    final signedIn = identity.identity;
    identity.identity = const AsyncLoading();
    await _finishTake(tester);
    expect(storage.sent, isEmpty);

    identity.identity = signedIn;
    await tester.pumpAndSettle();
    expect(find.text('Bridge riff'), findsOneWidget);
    await tester.tap(_onCard('Retry'));
    await tester.pumpAndSettle();
    expect(repo.saved.single.title, 'Bridge riff');
  });

  testWidgets('Discard asks, then drops an unsent take', (tester) async {
    final (:storage, :repo, identity: _) = await _recorder(tester);
    storage.offline = true;
    await _record(tester);
    await _finishTake(tester);

    await tester.tap(_onCard('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Discard recording?'), findsOneWidget);
    await tester.tap(find.widgetWithText(CustomButton, 'Discard'));
    await tester.pumpAndSettle();

    expect(find.text('Not uploaded yet'), findsNothing);
    expect(repo.saved, isEmpty);
  });
}
