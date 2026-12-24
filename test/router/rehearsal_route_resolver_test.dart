import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/router/app_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final stored = Rehearsal(
    id: 'r1',
    bandId: 'b1',
    createdBy: 'u1',
    title: 'Friday jam',
    candidateSlots: const [],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Future<void> pump(WidgetTester tester, Stream<Rehearsal?> stream) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rehearsalProvider(('b1', 'r1')).overrideWith((ref) => stream),
        ],
        child: MaterialApp(
          home: RehearsalRouteResolver(
            bandId: 'b1',
            rehearsalId: 'r1',
            builder: (r) => Text(r.title),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('loads the rehearsal when a refresh dropped the snapshot', (
    tester,
  ) async {
    await pump(tester, Stream.value(stored));
    expect(find.text('Friday jam'), findsOneWidget);
  });

  testWidgets('says so when the rehearsal is gone', (tester) async {
    await pump(tester, Stream.value(null));
    expect(find.textContaining('was deleted'), findsOneWidget);
  });
}
