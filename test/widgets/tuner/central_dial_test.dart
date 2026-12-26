import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/tuner/central_dial.dart';
import 'package:flowgroove/widgets/tuner/tick_marks.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Tuner extends TunerNotifier {
  _Tuner(this.mode);

  final TunerMode mode;

  @override
  TunerState build() => TunerState(mode: mode);
}

void main() {
  for (final (mode, label) in [
    (TunerMode.generate, 'Tuning dial, drag to set the tone frequency'),
    (TunerMode.listen, 'Tuning dial'),
  ]) {
    testWidgets('a screen reader names the dial in ${mode.name}', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [tunerProvider.overrideWith(() => _Tuner(mode))],
          child: MaterialApp(
            theme: MonoPulseTheme.theme,
            home: const Scaffold(body: CentralDial()),
          ),
        ),
      );

      // The dial's readout follows its name in the same node.
      expect(find.bySemanticsLabel(RegExp('^$label\n')), findsOneWidget);
      semantics.dispose();
    });
  }

  testWidgets('the tick ring paints no labels under the dial', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: MonoPulseTheme.theme,
        home: const Center(child: TickMarks(size: 300)),
      ),
    );

    final ring = find.descendant(
      of: find.byType(TickMarks),
      matching: find.byType(CustomPaint),
    );
    expect(ring, paints..line());
    expect(ring, isNot(paints..paragraph()));
  });
}
