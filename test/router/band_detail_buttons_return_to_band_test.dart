import 'package:flowgroove/screens/bands/band_setlists_screen.dart';
import 'package:flowgroove/screens/bands/band_songs_screen.dart';
import 'package:flowgroove/screens/bands/the_band_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../design_render/fixtures.dart';
import '../helpers/routed_test_harness.dart';

/// The tests next to this one push the routes themselves. Here the production
/// routes show the real band screen and its own cards are tapped, so a `go`
/// written into the screen fails: Back would not come back to the band.
void main() {
  for (final (card, screen) in const [
    ('Songs', BandSongsScreen),
    ('Setlists', BandSetlistsScreen),
  ]) {
    testWidgets('Back from the $card card returns to the band', (tester) async {
      tester.view
        ..physicalSize = const Size(412, 915)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setupRenderApiKeys();
      final router = await pumpRoutedTestApp(
        tester,
        initialLocation: '/main/bands/band1',
        overrides: renderOverrides(key: 'the_band'),
        productionRoutes: true,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(card).first);
      await tester.pumpAndSettle();
      expect(find.byType(screen), findsOneWidget);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.byType(TheBandScreen), findsOneWidget);
      expect(find.byType(screen), findsNothing);
    });
  }
}
