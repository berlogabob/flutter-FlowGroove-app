// record_platform_interface comes with record; only this fake needs it.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/screens/songs/components/lab_recording_sheet.dart';
import 'package:flowgroove/services/idea_recorder.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record_platform_interface/record_platform_interface.dart';

class _Identity extends AppUserNotifier {
  @override
  AsyncValue<AppUser?> build() =>
      AsyncData(AppUser(uid: 'u1', createdAt: DateTime(2026)));
}

class _Picker extends FilePickerPlatform {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
    AndroidSAFOptions? androidSafOptions,
  }) async {
    // One ADTS frame: already the app's own copy format, so no conversion.
    final bytes = Uint8List.fromList([0xFF, 0xF1, 0x50, 0x80, 0, 0xFF, 0xFC]);
    return FilePickerResult([
      PlatformFile(name: 'take.aac', size: bytes.length, bytes: bytes),
    ]);
  }
}

class _Mic extends RecordPlatform {
  // A cancel future made in the test's own zone, so fake time can finish it.
  final stream = StreamController<Uint8List>(onCancel: () async {});

  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async => stream.stream;
  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();
  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: -20, max: -20);
  @override
  Future<bool> isRecording(String recorderId) async => true;
  @override
  Future<String?> stop(String recorderId) async => null;

  @override
  Future<void> dispose(String recorderId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

const _question = 'Discard recording?';

Future<void> _open(WidgetTester tester) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appUserProvider.overrideWith(_Identity.new)],
      child: MaterialApp(
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: TextButton(
              onPressed: () => captureIdea(context, ref),
              child: const Text('Capture'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Capture'));
  await tester.pumpAndSettle();
}

Future<void> _attach(WidgetTester tester) async {
  await tester.tap(find.text('Attach file'));
  await tester.pumpAndSettle();
  expect(find.textContaining('take.aac · '), findsOneWidget);
}

final _leave = <String, Future<void> Function(WidgetTester)>{
  'a tap outside': (tester) => tester.tapAt(const Offset(10, 10)),
  'system Back': (tester) => tester.binding.handlePopRoute(),
  'Cancel': (tester) => tester.tap(find.text('Cancel')),
};

void main() {
  late FilePickerPlatform picker;
  setUp(() {
    picker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker();
  });
  tearDown(() => FilePickerPlatform.instance = picker);

  for (final MapEntry(key: name, value: leave) in _leave.entries) {
    testWidgets('$name asks before a finished take is thrown away', (
      tester,
    ) async {
      await _open(tester);
      await _attach(tester);

      await leave(tester);
      await tester.pumpAndSettle();
      expect(find.text(_question), findsOneWidget);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
      expect(find.textContaining('take.aac · '), findsOneWidget);

      await leave(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.byType(LabRecordingSheet), findsNothing);
    });
  }

  testWidgets('a swipe down does not close a sheet holding a take', (
    tester,
  ) async {
    await _open(tester);
    await _attach(tester);
    final sheet = tester.getRect(find.byType(BottomSheet));

    // From the drag handle and from the body.
    await tester.flingFrom(
      sheet.topCenter + const Offset(0, 20),
      const Offset(0, 500),
      2000,
    );
    await tester.pumpAndSettle();
    await tester.fling(find.text('Audio idea'), const Offset(0, 500), 2000);
    await tester.pumpAndSettle();

    expect(find.byType(LabRecordingSheet), findsOneWidget);
    expect(tester.getRect(find.byType(BottomSheet)), sheet);
  });

  testWidgets('an empty sheet still closes on a swipe or a tap outside', (
    tester,
  ) async {
    await _open(tester);
    final sheet = tester.getRect(find.byType(BottomSheet));
    await tester.flingFrom(
      sheet.topCenter + const Offset(0, 20),
      const Offset(0, 500),
      2000,
    );
    await tester.pumpAndSettle();
    expect(find.byType(LabRecordingSheet), findsNothing);

    await tester.tap(find.text('Capture'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byType(LabRecordingSheet), findsNothing);
    expect(find.text(_question), findsNothing);
  });

  testWidgets('a take still recording is not stopped by a tap outside', (
    tester,
  ) async {
    final previous = RecordPlatform.instance;
    final mic = _Mic();
    RecordPlatform.instance = mic;
    const permissions = MethodChannel(
      'flutter.baseflow.com/permissions/methods',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      permissions,
      (_) async => 1, // granted
    );
    addTearDown(() {
      RecordPlatform.instance = previous;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        permissions,
        null,
      );
    });

    await _open(tester);
    await tester.tap(find.text('Record'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Recording…'), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text(_question), findsOneWidget);
    expect(mic.stream.hasListener, isTrue); // still capturing

    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(LabRecordingSheet), findsNothing);
  });
}
