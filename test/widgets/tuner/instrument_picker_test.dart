import 'package:flowgroove/models/instrument.dart';
import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flowgroove/widgets/tuner/instrument_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _standard = Tuning(id: 'standard', name: 'Standard', notes: ['E2']);
const _mine = Tuning(id: 'custom_1', name: 'Mine', notes: ['D2']);
const _guitar = Instrument(
  id: 'guitar',
  name: 'Guitar',
  subtitle: '6 strings',
  origin: '',
  icon: '',
  stringCount: 1,
  stringLabels: ['1'],
  tunings: [_standard],
);

void main() {
  late _Tuner tuner;

  Future<void> open(WidgetTester tester) async {
    tuner = _Tuner();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [tunerProvider.overrideWith(() => tuner)],
        child: MaterialApp(
          theme: MonoPulseTheme.theme,
          home: const Scaffold(body: InstrumentPicker()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('only your own tuning can be deleted, after a question', (
    tester,
  ) async {
    await open(tester);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);

    await tester.tap(find.byTooltip('Delete Mine'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(tuner.removed, isEmpty);

    await tester.tap(find.byTooltip('Delete Mine'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(tuner.removed, ['custom_1']);
  });

  testWidgets('a screen reader hears which tuning is chosen', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);

    expect(
      tester.getSemantics(find.text('Standard')),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(
      tester.getSemantics(find.text('Mine')),
      isSemantics(isButton: true, isSelected: false, hasTapAction: true),
    );
    semantics.dispose();
  });
}

class _Tuner extends TunerNotifier {
  final removed = <String>[];

  @override
  TunerState build() => const TunerState(
    instruments: [_guitar],
    selectedInstrument: _guitar,
    selectedTuning: _standard,
    customTunings: [_mine],
  );

  @override
  Future<void> removeCustomTuning(String tuningId) async =>
      removed.add(tuningId);
}
