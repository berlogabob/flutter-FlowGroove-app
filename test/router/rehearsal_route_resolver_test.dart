import 'dart:async';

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

  Future<void> pump(
    WidgetTester tester,
    Stream<Rehearsal?> stream, {
    Rehearsal? extra,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rehearsalProvider(('b1', 'r1')).overrideWith((ref) => stream),
        ],
        child: MaterialApp(
          home: RehearsalRouteResolver(
            bandId: 'b1',
            rehearsalId: 'r1',
            extra: extra,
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

  testWidgets('opens the stored rehearsal, not an older snapshot', (
    tester,
  ) async {
    await pump(
      tester,
      Stream.value(stored),
      extra: stored.copyWith(title: 'Old title'),
    );
    expect(find.text('Friday jam'), findsOneWidget);
    expect(find.text('Old title'), findsNothing);
  });

  testWidgets('a deleted rehearsal is not opened from the snapshot', (
    tester,
  ) async {
    await pump(tester, Stream.value(null), extra: stored);
    expect(find.textContaining('was deleted'), findsOneWidget);
  });

  testWidgets('the snapshot opens when the rehearsal could not be loaded', (
    tester,
  ) async {
    await pump(tester, Stream.error(Exception('offline')), extra: stored);
    await tester.pump();
    expect(find.text('Friday jam'), findsOneWidget);
  });

  testWidgets('an open form keeps the copy it opened with', (tester) async {
    final live = StreamController<Rehearsal?>();
    addTearDown(() => unawaited(live.close()));
    await pump(tester, live.stream);
    live.add(stored);
    await tester.pump();
    await tester.pump();
    expect(find.text('Friday jam'), findsOneWidget);

    live.add(stored.copyWith(title: 'Renamed by a bandmate'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Friday jam'), findsOneWidget);
  });
}
