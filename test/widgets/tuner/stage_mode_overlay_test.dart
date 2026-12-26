import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/services/audio/pitch_analysis.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/tuner/stage_mode_overlay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Tuner extends TunerNotifier {
  _Tuner(this.initial);

  final TunerState initial;

  @override
  TunerState build() => initial;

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
}
