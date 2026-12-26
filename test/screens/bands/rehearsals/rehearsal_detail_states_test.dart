// Every button of the rehearsal page says what became of it, and every status
// has its own look: voting, confirmed, cancelled, deleted.

import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/api_error.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/rehearsal_repository.dart';
import 'package:flowgroove/screens/bands/rehearsals/rehearsal_detail_screen.dart';
import 'package:flowgroove/services/save_state.dart';
import 'package:flowgroove/widgets/app_menu_sheet.dart';
import 'package:flowgroove/widgets/confirmation_dialog.dart';
import 'package:flowgroove/widgets/custom_button.dart';
import 'package:flowgroove/widgets/standard_screen_scaffold.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/mocks.dart';
import '../../../helpers/mocks.mocks.dart';
import '../../../helpers/routed_test_harness.dart';
import '../../../helpers/test_helpers.dart';

/// One stored rehearsal, shown again after every change.
class _Store extends Fake implements RehearsalRepository {
  _Store(this.rehearsal);

  Rehearsal? rehearsal;
  final votes = <String, RehearsalVote>{};
  final _changed = StreamController<void>.broadcast();

  /// Set to refuse every write.
  Object? refuse;

  /// Set to keep writes waiting, as without a connection.
  Completer<void>? waiting;

  Future<void> _write(void Function() apply) async {
    if (refuse case final error?) throw error;
    if (waiting case final w?) await w.future;
    apply();
    _changed.add(null);
  }

  @override
  Stream<Rehearsal?> watchRehearsal(String bandId, String id) async* {
    yield rehearsal;
    yield* _changed.stream.map((_) => rehearsal);
  }

  @override
  Stream<Map<String, RehearsalVote>> watchVotes(
    String bandId,
    String id,
  ) async* {
    yield {...votes};
    yield* _changed.stream.map((_) => {...votes});
  }

  @override
  Future<Set<String>> saveRehearsalEdit(
    Rehearsal edited, {
    required Rehearsal original,
  }) async {
    await _write(() => rehearsal = edited);
    return const {};
  }

  @override
  Future<void> saveVote(String bandId, String id, RehearsalVote vote) =>
      _write(() => votes[vote.uid] = vote);

  @override
  Future<void> deleteRehearsal(String bandId, String id) =>
      _write(() => rehearsal = null);
}

void main() {
  final band = MockDataHelper.createMockBand();
  final member = MockDataHelper.createMockAppUser();
  final proposal = Rehearsal(
    id: 'r1',
    bandId: band.id,
    createdBy: member.uid,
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
  final confirmed = proposal.copyWith(
    status: Rehearsal.statusConfirmed,
    confirmedSlotId: 'slot-1',
  );
  final denied = ApiError.permission(message: 'You may not do this.');

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_Store> open(
    WidgetTester tester,
    Rehearsal rehearsal, {
    bool canEdit = true,
    bool isAdmin = true,
  }) async {
    tester.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _Store(rehearsal);
    final user = MockUser();
    when(user.uid).thenReturn(member.uid);
    final router = GoRouter(
      initialLocation: '/detail',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('the list')),
          routes: [
            GoRoute(
              path: 'detail',
              builder: (_, _) =>
                  RehearsalDetailScreen(band: band, rehearsalId: rehearsal.id),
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
        appUserProvider.overrideWith(() => TestAppUserNotifier(member)),
        canEditBandProvider(band.id).overrideWithValue(canEdit),
        isBandAdminProvider(band.id).overrideWithValue(isAdmin),
        bandSetlistsProvider(band.id)
            .overrideWith((ref) => Stream.value(const <Setlist>[])),
        bandSongsProvider(band.id)
            .overrideWith((ref) => Stream.value(const <Song>[])),
        rehearsalRepositoryProvider.overrideWithValue(store),
      ],
    );
    await tester.pumpAndSettle();
    return store;
  }

  final cancelButton = find.widgetWithText(CustomButton, 'Cancel rehearsal');
  final reopenButton = find.widgetWithText(CustomButton, 'Reopen voting');
  Finder inDialog(String label) => find.descendant(
    of: find.byType(ConfirmationDialog),
    matching: find.text(label),
  );

  group('a refused change is shown', () {
    testWidgets('vote', (tester) async {
      final store = await open(tester, proposal);
      store.refuse = denied;
      await tester.tap(find.widgetWithText(ChoiceChip, 'Can').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Your vote is not saved.'), findsWidgets);

      // The same tap is the retry.
      store.refuse = null;
      await tester.tap(find.widgetWithText(ChoiceChip, 'Can').first);
      await tester.pumpAndSettle();
      expect(store.votes[member.uid]?.answers, {'slot-1': 'can'});
    });

    testWidgets('confirm', (tester) async {
      final store = await open(tester, proposal);
      store.refuse = denied;
      await tester.tap(find.text('Confirm this time').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('The rehearsal is not saved.'), findsWidgets);
      // The button works again.
      store.refuse = null;
      await tester.tap(find.text('Confirm this time').first);
      await tester.pumpAndSettle();
      expect(store.rehearsal!.confirmedSlotId, 'slot-1');
    });

    testWidgets('suggestion, and its text is kept', (tester) async {
      final store = await open(tester, proposal);
      store.refuse = denied;
      await tester.tap(find.textContaining('suggest a time'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Sunday 18:00?');
      await tester.tap(find.text('Send'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(
        find.textContaining('Your suggestion is not saved.'),
        findsWidgets,
      );
      final saves = ProviderScope.containerOf(
        tester.element(find.byType(RehearsalDetailScreen)),
      ).read(savesProvider);
      expect(saves.unsaved.single.text, 'Sunday 18:00?');
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });
  });

  testWidgets('a suggestion is sent when the page is gone meanwhile', (
    tester,
  ) async {
    final store = await open(tester, proposal);
    await tester.tap(find.textContaining('suggest a time'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Sunday 18:00?');
    // The rehearsal is shown as gone while the dialog is open.
    store.rehearsal = null;
    store._changed.add(null);
    await tester.pump();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(store.votes[member.uid]?.comment, 'Sunday 18:00?');
  });

  testWidgets('without an answer the vote is saved on this phone, and a late '
      'refusal is still shown', (tester) async {
    final store = await open(tester, proposal);
    store.waiting = Completer<void>();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Can').first);
    await tester.pump(const Duration(seconds: 11));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('Your vote is saved on this phone.'),
      findsWidgets,
    );

    store.waiting!.completeError(denied);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('Your vote is not saved.'), findsWidgets);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('buttons wait while a status is being saved', (tester) async {
    final store = await open(tester, proposal);
    store.waiting = Completer<void>();
    await tester.tap(find.text('Confirm this time').first);
    await tester.pump();
    expect(tester.widget<CustomButton>(cancelButton).onPressed, isNull);

    store.waiting!.complete();
    await tester.pumpAndSettle();
    expect(tester.widget<CustomButton>(cancelButton).onPressed, isNotNull);
    expect(tester.widget<CustomButton>(reopenButton).onPressed, isNotNull);
  });

  testWidgets('Cancel asks first', (tester) async {
    final store = await open(tester, proposal);
    await tester.tap(cancelButton);
    await tester.pumpAndSettle();
    expect(store.rehearsal!.status, Rehearsal.statusCollecting);

    await tester.tap(inDialog('Keep it'));
    await tester.pumpAndSettle();
    expect(store.rehearsal!.status, Rehearsal.statusCollecting);

    await tester.tap(cancelButton);
    await tester.pumpAndSettle();
    await tester.tap(inDialog('Cancel rehearsal'));
    await tester.pumpAndSettle();
    expect(store.rehearsal!.status, Rehearsal.statusCancelled);
  });

  testWidgets('a cancelled rehearsal says so and takes no votes', (
    tester,
  ) async {
    await open(
      tester,
      proposal.copyWith(
        status: Rehearsal.statusCancelled,
        responseDeadline: DateTime(2026, 12, 30),
      ),
    );
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('Confirm this time'), findsNothing);
    expect(find.textContaining('Respond by'), findsNothing);
    expect(find.textContaining('Waiting on'), findsNothing);
    expect(find.textContaining('suggest a time'), findsNothing);
    expect(cancelButton, findsNothing);
    expect(reopenButton, findsOneWidget);
  });

  testWidgets('a confirmed rehearsal can be cancelled and reopened, and its '
      'old time is cleared', (tester) async {
    final store = await open(tester, confirmed);
    await tester.tap(cancelButton);
    await tester.pumpAndSettle();
    await tester.tap(inDialog('Cancel rehearsal'));
    await tester.pumpAndSettle();
    expect(store.rehearsal!.status, Rehearsal.statusCancelled);
    expect(store.rehearsal!.confirmedSlotId, isNull);

    await tester.tap(reopenButton);
    await tester.pumpAndSettle();
    expect(store.rehearsal!.status, Rehearsal.statusCollecting);
    expect(find.byType(ChoiceChip), findsWidgets);
  });

  testWidgets('reopening a confirmed rehearsal clears the old time', (
    tester,
  ) async {
    final store = await open(tester, confirmed);
    await tester.tap(reopenButton);
    await tester.pumpAndSettle();
    expect(store.rehearsal!.status, Rehearsal.statusCollecting);
    expect(store.rehearsal!.confirmedSlotId, isNull);
  });

  group('delete', () {
    AppMenuItem? deleteItem(WidgetTester tester) => tester
        .widget<StandardScreenScaffold>(find.byType(StandardScreenScaffold))
        .menuItems
        ?.where((item) => item.label == 'Delete rehearsal')
        .firstOrNull;

    testWidgets('asks, removes the rehearsal and goes back', (tester) async {
      final store = await open(tester, proposal);
      deleteItem(tester)!.onTap!();
      await tester.pumpAndSettle();
      expect(store.rehearsal, isNotNull);

      await tester.tap(inDialog('Delete'));
      await tester.pumpAndSettle();
      expect(store.rehearsal, isNull);
      expect(find.text('the list'), findsOneWidget);
      expect(find.text('Rehearsal deleted'), findsWidgets);
    });

    testWidgets('without an answer it goes back and says it is on this phone', (
      tester,
    ) async {
      final store = await open(tester, proposal);
      store.waiting = Completer<void>();
      deleteItem(tester)!.onTap!();
      await tester.pumpAndSettle();
      await tester.tap(inDialog('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('the list'), findsOneWidget);
      await tester.pump(const Duration(seconds: 11));
      expect(
        find.textContaining('Rehearsal deleted on this phone.'),
        findsWidgets,
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('a refused delete is shown', (tester) async {
      final store = await open(tester, proposal);
      store.refuse = denied;
      deleteItem(tester)!.onTap!();
      await tester.pumpAndSettle();
      await tester.tap(inDialog('Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(store.rehearsal, isNotNull);
      expect(
        find.textContaining('Could not delete the rehearsal.'),
        findsWidgets,
      );
      await tester.pumpAndSettle(const Duration(seconds: 5));
    });

    testWidgets('only a band admin has it', (tester) async {
      await open(tester, proposal, isAdmin: false);
      expect(deleteItem(tester), isNull);
    });
  });
}
