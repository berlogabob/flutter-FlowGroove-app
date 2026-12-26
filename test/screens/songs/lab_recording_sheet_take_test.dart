// The platform interfaces come with their packages; only the fakes need them.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flowgroove/models/user.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/screens/songs/components/lab_recording_sheet.dart';
import 'package:flowgroove/services/audio/unsent_takes.dart';
import 'package:flowgroove/services/idea_recorder.dart';
import 'package:flowgroove/widgets/custom_button.dart';
import 'package:flutter/foundation.dart';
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

/// One ADTS frame, the smallest take that counts as audio.
final _frame = Uint8List.fromList([0xFF, 0xF1, 0x50, 0x80, 0, 0xFF, 0xFC]);

class _Mic extends RecordPlatform {
  late StreamController<Uint8List> audio;
  late final state = StreamController<RecordState>(onCancel: () async {});
  int failStops = 0;
  bool failStart = false;
  int starts = 0;
  int stops = 0;
  bool open = false;
  Completer<void>? startGate;
  Completer<void>? stopGate;

  @override
  Future<void> create(String recorderId) async {}
  @override
  Future<Stream<Uint8List>> startStream(
    String recorderId,
    RecordConfig config,
  ) async {
    await startGate?.future;
    if (failStart) throw PlatformException(code: 'record', message: 'busy');
    starts++;
    open = true;
    audio = StreamController<Uint8List>(onCancel: () async {});
    return audio.stream;
  }

  @override
  Stream<RecordState> onStateChanged(String recorderId) => state.stream;
  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: -20, max: -20);
  @override
  Future<bool> isRecording(String recorderId) async => open;
  @override
  Future<String?> stop(String recorderId) async {
    stops++;
    await stopGate?.future;
    if (failStops > 0) {
      failStops--;
      throw PlatformException(code: 'record', message: 'stop failed');
    }
    open = false;
    return null;
  }

  @override
  Future<void> dispose(String recorderId) async => open = false;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Picker extends FilePickerPlatform {
  Uint8List? bytes = _frame;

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
  }) async => FilePickerResult([
    // No bytes and no path: a file that cannot be read.
    PlatformFile(name: 'other.aac', size: 7, bytes: bytes),
  ]);
}

Future<void> _open(WidgetTester tester, {UnsentTakes? store}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appUserProvider.overrideWith(_Identity.new),
        unsentTakesProvider.overrideWithValue(
          store ?? UnsentTakes(directory: () async => null),
        ),
      ],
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

/// A 21 minute WAV, kept small by its rate: loud, but for 10 s of silence
/// after ten minutes.
Uint8List _longTake() {
  const rate = 100;
  const seconds = 21 * 60;
  final data = ByteData(44 + seconds * rate * 2);
  void tag(int offset, String text) {
    for (var i = 0; i < 4; i++) {
      data.setUint8(offset + i, text.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  data.setUint32(4, data.lengthInBytes - 8, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, seconds * rate * 2, Endian.little);
  for (var i = 0; i < seconds * rate; i++) {
    final quiet = i >= 600 * rate && i < 610 * rate;
    data.setInt16(44 + i * 2, quiet ? 0 : 9000, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// The system's codec as the app calls it: the copy has as many frames as the
/// WAV is long, and reading it back gives the sound of that WAV.
class _Codec {
  Int16List _pcm = Int16List(0);
  int _rate = 1;

  Future<Object?> call(MethodCall call) async {
    final args = call.arguments as Map<Object?, Object?>;
    if (call.method == 'toAac') {
      final wav = File(args['in']! as String).readAsBytesSync();
      final header = ByteData.sublistView(wav);
      final channels = header.getUint16(22, Endian.little);
      _rate = header.getUint32(24, Endian.little);
      _pcm = Int16List.fromList([
        for (var i = 44; i < wav.length; i += 2 * channels)
          header.getInt16(i, Endian.little),
      ]);
      final frames = (_pcm.length * 44100 / _rate / 1024).ceil();
      File(args['out']! as String)
          .writeAsBytesSync([for (var i = 0; i < frames; i++) ..._frame]);
      return null;
    }
    final rate = args['sampleRate']! as int;
    return Int16List.fromList([
      for (var i = 0; i < _pcm.length * rate ~/ _rate; i++)
        _pcm[i * _rate ~/ rate],
    ]).buffer.asUint8List();
  }
}

/// Not pumpAndSettle: the running timer never settles. Cancelling a stream
/// answers outside fake time, hence the step in real time.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(CustomButton, label).last);
  await _settle(tester);
}

/// A running take has timers, which must be gone before a test ends.
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _settle(tester);
}

bool _canSave(WidgetTester tester) =>
    tester
        .widget<CustomButton>(find.widgetWithText(CustomButton, 'Save'))
        .onPressed !=
    null;

void main() {
  late _Mic mic;
  late _Picker picker;
  late RecordPlatform previousMic;
  late FilePickerPlatform previousPicker;
  const permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUp(() {
    previousMic = RecordPlatform.instance;
    previousPicker = FilePickerPlatform.instance;
    RecordPlatform.instance = mic = _Mic();
    FilePickerPlatform.instance = picker = _Picker();
    messenger.setMockMethodCallHandler(permissions, (_) async => 1); // granted
  });
  tearDown(() {
    RecordPlatform.instance = previousMic;
    FilePickerPlatform.instance = previousPicker;
    messenger.setMockMethodCallHandler(permissions, null);
  });

  Future<void> record(WidgetTester tester) async {
    await _tap(tester, 'Record');
    expect(find.textContaining('Recording… '), findsOneWidget);
    mic.audio.add(_frame);
    await _settle(tester);
  }

  testWidgets('leaving the app stops the take and offers Save', (tester) async {
    await _open(tester);
    await record(tester);

    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    for (final state in [
      ...away,
      ...away.reversed.skip(1),
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      if (state == AppLifecycleState.paused) await _settle(tester);
    }
    await _settle(tester);

    expect(find.textContaining('Recording… '), findsNothing);
    expect(mic.open, isFalse);
    expect(_canSave(tester), isTrue);
  });

  testWidgets('a call that takes the microphone stops and keeps the take', (
    tester,
  ) async {
    await _open(tester);
    await record(tester);

    mic.state.add(RecordState.pause);
    await _settle(tester);

    expect(find.textContaining('stopped early'), findsOneWidget);
    expect(_canSave(tester), isTrue);
  });

  testWidgets('leaving the app keeps the take even if the mic will not stop', (
    tester,
  ) async {
    await _open(tester);
    await record(tester);
    mic.failStops = 1;

    mic.state.add(RecordState.pause);
    await _settle(tester);

    expect(_canSave(tester), isTrue);
  });

  testWidgets('a Stop that fails says so and works again', (tester) async {
    await _open(tester);
    await record(tester);
    mic.failStops = 1;

    await _tap(tester, 'Stop');
    expect(tester.takeException(), isNull);
    expect(find.textContaining("Couldn't stop"), findsOneWidget);

    // Still running, so this belongs to the take as well.
    mic.audio.add(_frame);
    await _settle(tester);
    await _tap(tester, 'Stop');
    expect(find.textContaining('Recording ready'), findsOneWidget);
    expect(_canSave(tester), isTrue);
  });

  testWidgets('closing the sheet while Stop is working is quiet', (
    tester,
  ) async {
    await _open(tester);
    await record(tester);
    mic.stopGate = Completer();
    await _tap(tester, 'Stop');

    await tester.pumpWidget(const SizedBox());
    mic.stopGate!.complete();
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(mic.open, isFalse);
  });

  testWidgets('closing the sheet while Record is starting leaves no mic open', (
    tester,
  ) async {
    await _open(tester);
    mic.startGate = Completer();
    await _tap(tester, 'Record');

    await tester.pumpWidget(const SizedBox());
    mic.startGate!.complete();
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(mic.open, isFalse);
  });

  testWidgets('two quick taps on Record start one take', (tester) async {
    await _open(tester);
    mic.startGate = Completer();
    await _tap(tester, 'Record');
    await _tap(tester, 'Record');
    mic.startGate!.complete();
    await _settle(tester);

    expect(mic.starts, 1);
    await _close(tester);
  });

  testWidgets('Record asks before it replaces a take', (tester) async {
    await _open(tester);
    await record(tester);
    await _tap(tester, 'Stop');

    await _tap(tester, 'Record');
    expect(find.text('Discard recording?'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await _settle(tester);
    expect(mic.starts, 1);
    expect(_canSave(tester), isTrue);

    await _tap(tester, 'Record');
    await _tap(tester, 'Discard');
    expect(mic.starts, 2);
    // Nothing came in: the first take is still there.
    await _tap(tester, 'Stop');
    expect(_canSave(tester), isTrue);
  });

  testWidgets('a file that cannot be read does not cost the take', (
    tester,
  ) async {
    await _open(tester);
    await record(tester);
    await _tap(tester, 'Stop');
    picker.bytes = null;

    await _tap(tester, 'Attach file');
    expect(find.text('Discard recording?'), findsOneWidget);
    await _tap(tester, 'Discard');

    expect(find.textContaining("Couldn't prepare"), findsOneWidget);
    expect(find.textContaining('Recording ready'), findsOneWidget);
    expect(_canSave(tester), isTrue);

    picker.bytes = _frame;
    await _tap(tester, 'Attach file');
    await _tap(tester, 'Discard');
    expect(find.textContaining('other.aac · '), findsOneWidget);
  });

  testWidgets('a long file is offered in parts, on every device', (
    tester,
  ) async {
    const codec = MethodChannel('com.flowgroove/audio');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final dir = Directory.systemTemp.createTempSync('long_take');
    messenger
      ..setMockMethodCallHandler(codec, _Codec().call)
      ..setMockMethodCallHandler(paths, (_) async => dir.path);
    addTearDown(() {
      messenger
        ..setMockMethodCallHandler(codec, null)
        ..setMockMethodCallHandler(paths, null);
      dir.deleteSync(recursive: true);
    });
    picker.bytes = _longTake();
    // One test and no variants: the app's copier lives as long as the run,
    // and would leave a second test waiting on the clock of the first.
    try {
      for (final platform in [
        TargetPlatform.android,
        TargetPlatform.iOS,
        TargetPlatform.macOS,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        await _open(tester);

        await _tap(tester, 'Attach file');
        final review = find.text('Long recording');
        for (var i = 0; i < 200 && review.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
        }

        expect(review, findsOneWidget, reason: '$platform');
        expect(find.textContaining('Part 1 '), findsOneWidget);
        expect(find.textContaining('Part 2 '), findsOneWidget);
        expect(find.byType(Checkbox), findsNWidgets(2));
        await _close(tester);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a busy microphone gives a message', (tester) async {
    await _open(tester);
    mic.failStart = true;
    await _tap(tester, 'Record');

    expect(tester.takeException(), isNull);
    expect(find.textContaining("Couldn't start"), findsOneWidget);

    mic.failStart = false;
    await record(tester);
    await _close(tester);
  });

  group('on a disk', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('takes'));
    tearDown(() => root.deleteSync(recursive: true));

    UnsentTakes store() => UnsentTakes(directory: () async => root);

    /// Real files need real time, and more of it on a busy machine.
    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await _settle(tester);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      expect(done(), isTrue);
    }

    bool has(String ext, {int bytes = 1}) => root.listSync().any(
      (f) => f.path.endsWith(ext) && f.statSync().size >= bytes,
    );

    testWidgets('a take cut off by a crash is there at the next start', (
      tester,
    ) async {
      final running = store();
      await _open(tester, store: running);
      await record(tester);
      mic.audio.add(_frame);
      await until(
        tester,
        () => has('.json') && has('.aac', bytes: 2 * _frame.length),
      );

      await tester.runAsync(() async {
        // Not offered while the sheet still holds it.
        expect(await running.of('u1'), isEmpty);
        // The next start of the app reads the same folder.
        final next = store();
        final take = (await next.of('u1')).single;
        expect(take.songId, ideaInboxSongId);
        expect(await next.bytesOf(take), [..._frame, ..._frame]);
      });
      await _close(tester);
    });

    testWidgets('a discarded take leaves nothing behind', (tester) async {
      await _open(tester, store: store());
      await record(tester);
      await until(tester, () => has('.json'));

      await tester.tap(find.text('Cancel'));
      await _settle(tester);
      await _tap(tester, 'Discard');

      expect(find.byType(LabRecordingSheet), findsNothing);
      await until(tester, () => root.listSync().isEmpty);
    });
  });
}
