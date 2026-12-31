import 'package:flowgroove/screens/songs/add_song_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design_render/fixtures.dart';
import '../design_render/fonts.dart';
import '../design_render/render_test.dart' show openRender, pumpRender;

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a plain beat opens a filled Add Song form', (tester) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(412, 915);
    addTearDown(tester.view.reset);
    await setupRenderApiKeys();
    await openRender(tester, 'metronome', route: '/main/metronome');
    await tester.tap(find.text('Menu').hitTestable());
    await pumpRender(tester, 'metronome');
    await tester.tap(find.text('Save New Song'));
    await pumpRender(tester, 'metronome');
    expect(tester.takeException(), isNull);
    expect(find.byType(AddSongScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AddSongScreen),
        matching: find.byType(TextFormField),
      ),
      findsWidgets,
    );
  });
}
