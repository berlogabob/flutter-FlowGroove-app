// The rehearsal form with stored values that no longer fit: a deleted setlist,
// a deadline that has passed, a confirmed time that is taken away.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/repositories/rehearsal_repository.dart';
import 'package:flowgroove/screens/bands/rehearsals/rehearsal_edit_screen.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/mocks.dart';
import '../../../helpers/mocks.mocks.dart';
import '../../../helpers/test_helpers.dart';

class _Edits extends Fake implements RehearsalRepository {
  Rehearsal? saved;

  @override
  Future<Set<String>> saveRehearsalEdit(
    Rehearsal edited, {
    required Rehearsal original,
  }) async {
    saved = edited;
    return const {};
  }
}

void main() {
  final band = MockDataHelper.createMockBand();
  final stored = Rehearsal(
    id: 'r1',
    bandId: band.id,
    createdBy: 'u1',
    title: 'Gig prep',
    candidateSlots: [
      for (final day in [1, 2])
        CandidateSlot(
          id: 'slot-$day',
          startTime: DateTime(2027, 1, day, 18),
          endTime: DateTime(2027, 1, day, 20),
        ),
    ],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );
  final confirmed = stored.copyWith(
    status: Rehearsal.statusConfirmed,
    confirmedSlotId: 'slot-1',
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_Edits> open(WidgetTester tester, Rehearsal rehearsal) async {
    tester.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final edits = _Edits();
    final user = MockUser();
    when(user.uid).thenReturn('u1');
    final router = GoRouter(
      initialLocation: '/edit',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('back')),
          routes: [
            GoRoute(
              path: 'edit',
              builder: (_, _) =>
                  RehearsalEditScreen(band: band, rehearsal: rehearsal),
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpAppWidget(
      tester,
      Router<Object>.withConfig(config: router),
      overrides: [
        currentUserProvider.overrideWithValue(AsyncValue<User?>.data(user)),
        bandSetlistsProvider(band.id).overrideWith(
          (ref) => Stream.value(<Setlist>[
            MockDataHelper.createMockSetlist(
              id: 'autumn',
              bandId: band.id,
              name: 'Autumn set',
            ),
          ]),
        ),
        rehearsalRepositoryProvider.overrideWithValue(edits),
      ],
    );
    await tester.pumpAndSettle();
    return edits;
  }

  Future<void> save(WidgetTester tester) async {
    tester.widget<PrimaryActionBar>(find.byType(PrimaryActionBar)).onPressed!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('opens when its setlist was deleted, and keeps the link until '
      'another is chosen', (tester) async {
    final edits = await open(tester, stored.copyWith(setlistId: 'gone'));
    expect(tester.takeException(), isNull);
    expect(find.text('Setlist not available'), findsOneWidget);
    await save(tester);
    expect(edits.saved!.setlistId, 'gone');
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a deleted setlist can be replaced', (tester) async {
    final edits = await open(tester, stored.copyWith(setlistId: 'gone'));
    await tester.tap(find.text('Setlist not available'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Autumn set').last);
    await tester.pumpAndSettle();
    expect(find.text('Setlist not available'), findsNothing);
    await save(tester);
    expect(edits.saved!.setlistId, 'autumn');
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('a deadline that has passed can be moved', (tester) async {
    await open(
      tester,
      stored.copyWith(
        responseDeadline: DateTime.now().subtract(const Duration(days: 9)),
      ),
    );
    await tester.tap(find.textContaining('Respond by'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(DateUtils.isSameDay(picker.initialDate, DateTime.now()), isTrue);
  });

  testWidgets('a deadline ahead opens on its own day', (tester) async {
    final deadline = DateTime.now().add(const Duration(days: 9));
    await open(tester, stored.copyWith(responseDeadline: deadline));
    await tester.tap(find.textContaining('Respond by'));
    await tester.pumpAndSettle();
    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(DateUtils.isSameDay(picker.initialDate, deadline), isTrue);
  });

  testWidgets('taking away the confirmed time opens voting again', (
    tester,
  ) async {
    final edits = await open(tester, confirmed);
    await tester.tap(find.byTooltip('Remove time option').first);
    await tester.pump();
    await save(tester);
    expect(edits.saved!.confirmedSlotId, isNull);
    expect(edits.saved!.status, Rehearsal.statusCollecting);
    expect(find.textContaining('Voting is open again'), findsWidgets);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('taking away another time keeps the confirmed one', (
    tester,
  ) async {
    final edits = await open(tester, confirmed);
    await tester.tap(find.byTooltip('Remove time option').last);
    await tester.pump();
    await save(tester);
    expect(edits.saved!.confirmedSlotId, 'slot-1');
    expect(edits.saved!.status, Rehearsal.statusConfirmed);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('only venues that work are offered', (tester) async {
    await open(tester, stored);
    expect(find.text('Custom place'), findsOneWidget);
    expect(find.text('Rehearsal studio'), findsNothing);
    expect(find.byTooltip('Coming soon'), findsNothing);
  });
}
