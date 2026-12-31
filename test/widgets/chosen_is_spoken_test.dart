// A choice that is only a colour is no choice for a screen reader.
import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design_render/fonts.dart';
import '../design_render/render_test.dart' show openRender, pumpRender;

void main() {
  setUpAll(loadAppFonts);

  for (final (key, choice) in [
    ('role_picker_dialog', 'Vocalist'),
    ('tuner_settings_sheet', 'Eb'),
    ('event_kit_editor_sheet_l154', 'Drum throne'),
  ]) {
    testWidgets('$key says that $choice is chosen', (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(412, 3000);
      addTearDown(tester.view.reset);
      await openRender(tester, key);
      final tile = find.text(choice).last;
      Matcher chosen(bool yes) =>
          isSemantics(isButton: true, hasSelectedState: true, isSelected: yes);
      expect(tester.getSemantics(tile), chosen(false));
      await tester.tap(tile);
      await pumpRender(tester, key);
      expect(tester.getSemantics(find.text(choice).last), chosen(true));
    });
  }

  testWidgets('the arrow beside the setlist name keeps its state to itself', (
    tester,
  ) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 915);
    addTearDown(tester.view.reset);
    await openRender(tester, 'create_setlist');
    final name = tester.getSemantics(find.byType(EditableText).first);
    expect(name.label, 'Setlist Name, required');
    expect(name.flagsCollection.isExpanded, Tristate.none);
    expect(name.rect.width, lessThan(350));
    final arrow = tester.getSemantics(find.byTooltip('Show event details'));
    expect(arrow.flagsCollection.isExpanded, Tristate.isFalse);
  });
}
