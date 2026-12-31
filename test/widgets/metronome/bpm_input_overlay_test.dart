import 'package:flowgroove/widgets/metronome/bpm_input_overlay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/metronome_test_runtime.dart';

void main() {
  testWidgets('a screen reader hears the field and which way is chosen', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: buildMetronomeTestOverrides(),
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => showTempoInputSheet(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.byType(EditableText)).label,
      contains('BPM'),
    );
    expect(
      tester.getSemantics(find.text('Enter BPM')),
      isSemantics(isButton: true, isSelected: true),
    );
    await tester.tap(find.text('Tap Tempo'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Tap Tempo')),
      isSemantics(isButton: true, isSelected: true),
    );
  });
}
