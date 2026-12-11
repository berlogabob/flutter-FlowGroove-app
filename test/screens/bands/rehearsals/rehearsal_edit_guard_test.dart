import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/screens/bands/rehearsals/rehearsal_edit_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/mocks.dart';
import '../../../helpers/test_helpers.dart';

void main() {
  final band = MockDataHelper.createMockBand();

  Future<void> pumpPushed(WidgetTester tester) async {
    await pumpAppWidget(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => RehearsalEditScreen(band: band),
            ),
          ),
          child: const Text('open'),
        ),
      ),
      overrides: [
        bandSetlistsProvider(
          band.id,
        ).overrideWith((ref) => Stream.value(const <Setlist>[])),
      ],
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('Back on an untouched form leaves without asking', (
    tester,
  ) async {
    await pumpPushed(tester);
    expect(find.byType(RehearsalEditScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Discard changes?'), findsNothing);
    expect(find.byType(RehearsalEditScreen), findsNothing);
  });

  testWidgets('Back with edits asks first, and Cancel keeps them', (
    tester,
  ) async {
    await pumpPushed(tester);
    await tester.enterText(find.byType(TextFormField).first, 'Gig prep');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(RehearsalEditScreen), findsOneWidget);
    expect(find.text('Gig prep'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.byType(RehearsalEditScreen), findsNothing);
  });

  testWidgets('Save is pinned outside the scrolling form', (tester) async {
    await pumpPushed(tester);
    final scaffold = tester.widget<Scaffold>(
      find
          .descendant(
            of: find.byType(RehearsalEditScreen),
            matching: find.byType(Scaffold),
          )
          .first,
    );
    expect(scaffold.bottomNavigationBar, isNotNull);
  });
}
