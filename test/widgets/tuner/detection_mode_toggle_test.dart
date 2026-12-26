import 'dart:async';
import 'dart:typed_data';

import 'package:flowgroove/models/instrument.dart';
import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/screens/tuner_screen.dart';
import 'package:flowgroove/services/audio/pitch_analysis.dart';
import 'package:flowgroove/services/audio/pitch_detector.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/app_filter_chip.dart';
import 'package:flowgroove/widgets/tuner/detection_mode_toggle.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Auto and Manual are full touch targets', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const Scaffold(body: Center(child: DetectionModeToggle())),
        ),
      ),
    );
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    semantics.dispose();
  });

  testWidgets('a screen reader hears which pill is chosen', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const Scaffold(body: Center(child: DetectionModeToggle())),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.text('Auto')),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(find.text('Manual')),
      isSemantics(isButton: true, isSelected: false, hasTapAction: true),
    );
    semantics.dispose();
  });

  testWidgets('Manual listens for the chosen string only', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final detector = PitchDetector(audioInput: _Microphone());
    final tuner = _Tuner(detector);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [tunerProvider.overrideWith(() => tuner)],
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const TunerScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppFilterChip), findsNothing);

    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    expect(tuner.state.manualTargetNote, 'E2');
    expect(find.byType(AppFilterChip), findsNWidgets(3));
    expect(tester.takeException(), isNull);

    await tuner.startListening();
    await tester.pumpAndSettle();
    expect(find.text('Play E2'), findsOneWidget);

    void hear(double frequency, {int times = 1}) {
      for (var i = 0; i < times; i++) {
        detector.onSample!(
          PitchSample(
            signalState: TunerSignalState.detected,
            frequencyHz: frequency,
            confidence: 1,
            rmsDb: -20,
          ),
        );
      }
    }

    hear(82.41, times: 8);
    expect(tuner.state.isInTune, isTrue);

    await tester.tap(find.widgetWithText(AppFilterChip, 'A2'));
    await tester.pumpAndSettle();
    expect(tuner.state.manualTargetNote, 'A2');
    expect(tuner.state.isInTune, isFalse, reason: 'A2 was not played yet');
    hear(108);
    expect((tuner.state.note, tuner.state.cents), ('A2', -32));

    tuner.selectTuning(
      const Tuning(id: 'drop', name: 'Drop', notes: ['D2', 'A2']),
    );
    await tester.pumpAndSettle();
    expect(tuner.state.manualTargetNote, 'D2');

    tuner.selectTuning(const Tuning(id: 'any', name: 'Any', notes: []));
    await tester.pumpAndSettle();
    expect(find.byType(AppFilterChip), findsNothing);
    expect(find.text('This tuning has no strings to pick'), findsOneWidget);

    await tester.tap(find.text('Auto'));
    await tester.pumpAndSettle();
    expect(tuner.state.manualTargetNote, isNull);
    await tester.runAsync(tuner.stopAll);
  });
}

class _Tuner extends TunerNotifier {
  _Tuner(PitchDetector detector) : super(pitchDetector: detector);

  @override
  TunerState build() {
    super.build();
    return const TunerState(
      selectedTuning: Tuning(
        id: 'standard',
        name: 'Standard',
        notes: ['E2', 'A2', 'D3'],
      ),
    );
  }

  @override
  TunerState get state => super.state;
}

class _Microphone implements AudioInput {
  @override
  bool isRecording = false;
  @override
  int get sampleRate => 44100;
  @override
  Future<TunerPermissionState> permissionStatus() async =>
      TunerPermissionState.granted;
  @override
  Future<TunerPermissionState> requestPermission() => permissionStatus();
  @override
  Future<Stream<Uint8List>> start() async {
    isRecording = true;
    return StreamController<Uint8List>().stream;
  }

  @override
  Future<void> stop() async => isRecording = false;
  @override
  Future<void> dispose() => stop();
}
