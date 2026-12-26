import 'dart:async';

import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/services/audio/pitch_analysis.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/app_sheet.dart';
import 'package:flowgroove/widgets/tuner/stage_mode_overlay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Tuner extends TunerNotifier {
  _Tuner(this.initial);

  final TunerState initial;

  @override
  TunerState build() => initial;

  @override
  TunerState get state => super.state;

  void change(TunerState value) => state = value;
}

const _stage = TunerState(
  isListening: true,
  stageModeEnabled: true,
  stageModeActive: true,
  signalState: TunerSignalState.detected,
);

Future<_Tuner> _pump(WidgetTester tester, TunerState initial) async {
  final tuner = _Tuner(const TunerState());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [tunerProvider.overrideWith(() => tuner)],
      child: MaterialApp(
        theme: MonoPulseTheme.theme,
        home: const Scaffold(
          body: StageModeOverlay(child: Center(child: Text('Tuner page'))),
        ),
      ),
    ),
  );
  tuner.change(initial);
  await tester.pump();
  return tuner;
}

void main() {
  for (final signal in [
    TunerSignalState.idle,
    TunerSignalState.noSignal,
    TunerSignalState.unstable,
  ]) {
    testWidgets('${signal.name} shows no old note, cents or In Tune', (
      tester,
    ) async {
      final tuner = await _pump(tester, _stage);
      final hint = find.text('Tap to exit Stage Mode');
      expect(find.text('A'), findsOneWidget);
      final hintRect = tester.getRect(hint);

      tuner.change(_stage.copyWith(signalState: signal));
      await tester.pump();

      expect(find.text('--'), findsOneWidget);
      expect(find.text('A'), findsNothing);
      expect(find.textContaining('440'), findsNothing);
      expect(find.textContaining('In Tune').hitTestable(), findsNothing);
      expect(find.textContaining('cents').hitTestable(), findsNothing);
      expect(tester.getRect(hint).top, hintRect.top);
    });
  }

  testWidgets('In Tune follows the tolerance of the user', (tester) async {
    final tuner = await _pump(
      tester,
      _stage.copyWith(cents: 8, signalState: TunerSignalState.inTune),
    );
    final inTune = find.textContaining('In Tune');
    expect(inTune, findsOneWidget);
    expect(
      tester.widget<Text>(inTune).style!.color,
      MonoPulseColors.accentOrange,
    );

    tuner.change(_stage.copyWith(cents: 0));
    await tester.pump();
    expect(inTune, findsNothing);
    expect(find.text('0 cents'), findsOneWidget);

    tuner.change(_stage.copyWith(cents: 3));
    await tester.pump();
    expect(
      tester.widget<Text>(find.text('+3 cents')).style!.color,
      isNot(MonoPulseColors.successGreen),
    );
  });

  group('inactivity timer', () {
    const enabled = TunerState(stageModeEnabled: true);
    const wait = Duration(seconds: 11);

    testWidgets('turning stage mode off stops an armed timer', (tester) async {
      final tuner = await _pump(tester, enabled);
      await tester.tap(find.text('Tuner page'));
      await tester.pump(const Duration(seconds: 5));

      tuner.toggleStageModeEnabled();
      await tester.pump(wait);

      expect(tuner.state.stageModeActive, isFalse);
      tuner.setStageModeActive(active: true);
      expect(tuner.state.stageModeActive, isFalse);
    });

    testWidgets('turning stage mode on starts the timer without a touch', (
      tester,
    ) async {
      final tuner = await _pump(tester, const TunerState());
      tuner.toggleStageModeEnabled();
      await tester.pump(const Duration(seconds: 9));
      expect(tuner.state.stageModeActive, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(tuner.state.stageModeActive, isTrue);
    });

    testWidgets('an open sheet pauses the timer', (tester) async {
      final tuner = await _pump(tester, enabled);
      await tester.tap(find.text('Tuner page'));
      final page = tester.element(find.text('Tuner page'));
      unawaited(
        showAppSheet<void>(
          context: page,
          builder: (_) => const SizedBox(height: 200, child: Text('Sheet')),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(wait);
      expect(tuner.state.stageModeActive, isFalse);

      Navigator.of(page).pop();
      await tester.pumpAndSettle();
      expect(tuner.state.stageModeActive, isFalse);
      await tester.pump(wait);
      expect(tuner.state.stageModeActive, isTrue);
    });
  });
}
