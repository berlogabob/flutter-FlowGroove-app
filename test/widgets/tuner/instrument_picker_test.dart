import 'package:flowgroove/models/instrument.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/providers/tuner_provider.dart';
import 'package:flowgroove/widgets/tuner/instrument_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _guitar = Instrument(
  id: 'guitar',
  name: 'Guitar',
  subtitle: '',
  origin: '',
  icon: 'guitar',
  stringCount: 6,
  stringLabels: ['E', 'A', 'D', 'G', 'B', 'E'],
  tunings: [],
);

class _Tuner extends TunerNotifier {
  @override
  TunerState build() => const TunerState(
    instruments: [_guitar],
    selectedInstrument: _guitar,
    customTunings: [
      Tuning(id: 'mine', name: 'Mine', notes: ['E2']),
      Tuning(id: 'ours', name: 'Ours', notes: ['D2']),
    ],
  );

  @override
  String? presetBandId(String presetId) => presetId == 'ours' ? 'b1' : null;
}

void main() {
  for (final canEdit in [false, true]) {
    testWidgets('band tuning delete, member may edit: $canEdit', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            tunerProvider.overrideWith(_Tuner.new),
            canEditBandProvider('b1').overrideWithValue(canEdit),
          ],
          child: const MaterialApp(home: Scaffold(body: InstrumentPicker())),
        ),
      );
      expect(find.byTooltip('Delete Mine'), findsOneWidget);
      expect(
        find.byTooltip('Delete Ours'),
        canEdit ? findsOneWidget : findsNothing,
      );
    });
  }
}
