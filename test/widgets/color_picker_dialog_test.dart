import 'package:flowgroove/screens/songs/components/song_constructor/widgets/color_picker_dialog.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design_render/fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final scale in [1.0, 1.3]) {
    testWidgets('every tab fits a phone at text size $scale', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: MonoPulseTheme.theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(
            body: Dialog(
              // The padding that section_picker.dart puts around it.
              child: Padding(
                padding: EdgeInsets.all(MonoPulseSpacing.xxl),
                child: ColorPickerDialog(
                  sectionName: 'Verse',
                  initialColor: Colors.red,
                ),
              ),
            ),
          ),
        ),
      );
      for (final tab in ['Theme', 'Wheel', 'Hex']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: tab);
      }
      // The Hex tab is open: every preset takes taps over at least 48.
      final presets = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_HexPresetChip',
      );
      expect(presets, findsWidgets);
      for (final preset in presets.evaluate()) {
        expect(preset.size!.width, greaterThanOrEqualTo(48));
        expect(preset.size!.height, greaterThanOrEqualTo(48));
      }
    });
  }
}
