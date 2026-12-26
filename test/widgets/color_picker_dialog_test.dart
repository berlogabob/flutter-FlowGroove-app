import 'package:flowgroove/screens/songs/components/song_constructor/widgets/color_picker_dialog.dart';
import 'package:flowgroove/theme/mono_pulse_theme.dart';
import 'package:flutter/rendering.dart';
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
          // As section_picker.dart shows it: no padding of its own around it.
          home: const Scaffold(
            body: Dialog(
              child: ColorPickerDialog(
                sectionName: 'Verse',
                initialColor: Colors.red,
              ),
            ),
          ),
        ),
      );
      for (final tab in ['Theme', 'Wheel', 'Hex']) {
        final label = tester.renderObject<RenderParagraph>(find.text(tab));
        expect(
          label.size.width,
          greaterThanOrEqualTo(label.getMaxIntrinsicWidth(double.infinity)),
          reason: '$tab is cut',
        );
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

  testWidgets('swatches are named once each and say when selected', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ColorPickerDialog(
            sectionName: 'Solo',
            initialColor: MonoPulseColors.section2,
          ),
        ),
      ),
    );
    // Once in the theme grid, once (not twice) under Suggested.
    final purple = find.bySemanticsLabel('Color #9C27B0');
    expect(purple, findsNWidgets(2));
    expect(tester.getSemantics(purple.first), isSemantics(isSelected: true));
    semantics.dispose();
  });

  testWidgets('the colour sliders say what they change', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ColorPickerDialog(
            sectionName: 'Solo',
            initialColor: Color(0xFF00FF00),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Wheel'));
    await tester.pumpAndSettle();
    for (final (name, value) in [
      ('Hue', '120 degrees'),
      ('Saturation', '100%'),
      ('Brightness', '100%'),
    ]) {
      expect(find.text(name), findsOneWidget);
      expect(
        tester.getSemantics(find.text(name)),
        isSemantics(label: name, value: value, isSlider: true),
      );
    }
    semantics.dispose();
  });
}
