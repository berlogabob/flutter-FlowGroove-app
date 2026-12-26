// Two editors work on one rehearsal. Saving the form, or pressing a status
// button, must not undo what the other one saved meanwhile.

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/providers/auth/auth_provider.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/providers/permissions_provider.dart';
import 'package:flowgroove/repositories/firestore_rehearsal_repository.dart';
import 'package:flowgroove/screens/bands/rehearsals/rehearsal_detail_screen.dart';
import 'package:flowgroove/screens/bands/rehearsals/rehearsal_edit_screen.dart';
import 'package:flowgroove/widgets/primary_action_bar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/field_finders.dart';
import '../../../helpers/mocks.dart';
import '../../../helpers/routed_test_harness.dart';
import '../../../helpers/test_helpers.dart';
import '../../../helpers/two_phones.dart';

const _path = 'bands/band-1/rehearsals/r1';

void main() {
  final band = Band(
    id: 'band-1',
    name: 'Band',
    createdBy: 'u1',
    createdAt: DateTime(2026),
    members: [BandMember(uid: 'u1', role: BandMember.roleAdmin)],
  );
  CandidateSlot slot(int day) => CandidateSlot(
    id: 'slot-$day',
    startTime: DateTime(2027, 1, day, 18),
    endTime: DateTime(2027, 1, day, 20),
  );
  final opened = Rehearsal(
    id: 'r1',
    bandId: 'band-1',
    createdBy: 'u1',
    title: 'Gig prep',
    description: 'From an older app',
    durationMinutes: 120,
    notes: 'Old notes',
    candidateSlots: [slot(1), slot(2)],
    requiredMemberUids: const ['u1'],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  late FakeServer server;
  late FakePhone phone1;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    deviceNetwork('wifi');
    server = FakeServer()..put(_path, opened.toJson());
    phone1 = FakePhone(server);
  });

  Rehearsal stored() => Rehearsal.fromJson(server.docs[_path]!);
  void phone2(Rehearsal Function(Rehearsal now) change) =>
      server.put(_path, change(stored()).toJson());

  List<dynamic> overrides() {
    final auth = signedIn();
    const key = ('band-1', 'r1');
    return [
      currentUserProvider.overrideWithValue(
        AsyncValue<User?>.data(auth.currentUser),
      ),
      appUserProvider.overrideWith(
        () => TestAppUserNotifier(MockDataHelper.createMockAppUser()),
      ),
      canEditBandProvider('band-1').overrideWithValue(true),
      bandSetlistsProvider('band-1')
          .overrideWith((ref) => Stream.value(const <Setlist>[])),
      rehearsalProvider(key).overrideWith((ref) => Stream.value(opened)),
      rehearsalVotesProvider(key).overrideWith((ref) => Stream.value({})),
      rehearsalRepositoryProvider.overrideWithValue(
        FirestoreRehearsalRepository(firestore: phone1, auth: auth),
      ),
    ];
  }

  Future<void> openForm(WidgetTester tester, {bool isNew = false}) async {
    tester.view
      ..physicalSize = const Size(1200, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: '/edit',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('back')),
          routes: [
            GoRoute(
              path: 'edit',
              builder: (_, _) => RehearsalEditScreen(
                band: band,
                rehearsal: isNew ? null : opened,
              ),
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
        ...overrides(),
        bandRehearsalsProvider('band-1')
            .overrideWith((ref) => Stream.value([opened])),
      ],
    );
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    tester.widget<PrimaryActionBar>(find.byType(PrimaryActionBar)).onPressed!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('new notes keep a time confirmed meanwhile', (tester) async {
    await openForm(tester);
    phone2(
      (now) => now.copyWith(
        status: Rehearsal.statusConfirmed,
        confirmedSlotId: 'slot-1',
        location: 'Studio A',
        venueType: Rehearsal.venueCustom,
      ),
    );
    await tester.enterText(
      fieldLabelled(TextFormField, 'Notes (optional)'),
      'Bring cables',
    );
    await save(tester);

    expect(stored().notes, 'Bring cables');
    expect(stored().status, Rehearsal.statusConfirmed);
    expect(stored().confirmedSlotId, 'slot-1');
    expect(stored().location, 'Studio A');
    expect(stored().venueType, Rehearsal.venueCustom);
    // The form does not show these two; they used to be cleared.
    expect(stored().description, 'From an older app');
    expect(stored().durationMinutes, 120);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('offline notes are queued without the rest', (tester) async {
    phone1.online = false;
    await openForm(tester);
    await tester.enterText(
      fieldLabelled(TextFormField, 'Notes (optional)'),
      'Bring cables',
    );
    await save(tester);
    await tester.pump(const Duration(seconds: 11));
    // Both pages of the closing transition show the one message.
    expect(find.textContaining('is saved on this phone'), findsWidgets);

    phone2((now) => now.copyWith(title: 'Renamed'));
    phone1.reconnect();
    await tester.pumpAndSettle(const Duration(seconds: 5));

    expect(stored().title, 'Renamed');
    expect(stored().notes, 'Bring cables');
  });

  testWidgets('offline a new rehearsal closes the form', (tester) async {
    phone1.online = false;
    await openForm(tester, isNew: true);
    await tester.tap(find.text('Use'));
    await tester.pump();
    await save(tester);
    await tester.pump(const Duration(seconds: 11));
    expect(find.textContaining('is saved on this phone'), findsWidgets);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(find.text('back'), findsOneWidget);

    phone1.reconnect();
    expect(
      server.docs.keys.where((k) => k.startsWith('bands/band-1/rehearsals/')),
      hasLength(2),
    );
  });

  testWidgets('both changed the notes: the user is asked first', (
    tester,
  ) async {
    await openForm(tester);
    phone2((now) => now.copyWith(notes: 'Their notes'));
    await tester.enterText(
      fieldLabelled(TextFormField, 'Notes (optional)'),
      'Bring cables',
    );
    await save(tester);

    expect(stored().notes, 'Their notes');
    expect(
      find.textContaining('Someone else changed the notes too'),
      findsWidgets,
    );
    expect(find.text('Bring cables'), findsOneWidget);

    await save(tester);
    expect(stored().notes, 'Bring cables');
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('removing a time that was just confirmed keeps it', (
    tester,
  ) async {
    await openForm(tester);
    phone2(
      (now) => now.copyWith(
        status: Rehearsal.statusConfirmed,
        confirmedSlotId: 'slot-1',
        candidateSlots: [...now.candidateSlots, slot(3)],
      ),
    );
    await tester.tap(find.byTooltip('Remove time option').first);
    await tester.pump();
    await save(tester);

    expect(stored().candidateSlots.map((s) => s.id), [
      'slot-1',
      'slot-2',
      'slot-3',
    ]);
    expect(stored().confirmedSlot, isNotNull);
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  test('each side invites or moves someone: nobody is lost', () async {
    final base = opened.copyWith(requiredMemberUids: ['u1', 'u2']);
    server.put(
      _path,
      base.copyWith(requiredMemberUids: ['u1', 'u2', 'u3']).toJson(),
    );
    await FirestoreRehearsalRepository(
      firestore: phone1,
      auth: signedIn(),
    ).saveRehearsalEdit(
      base.copyWith(requiredMemberUids: ['u1'], optionalMemberUids: ['u2']),
      original: base,
    );
    expect(stored().requiredMemberUids, ['u1', 'u3']);
    expect(stored().optionalMemberUids, ['u2']);
  });

  testWidgets('cancelling keeps notes changed meanwhile', (tester) async {
    tester.view
      ..physicalSize = const Size(1200, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpAppWidget(
      tester,
      RehearsalDetailScreen(band: band, rehearsalId: 'r1'),
      overrides: overrides(),
    );
    await tester.pumpAndSettle();
    phone2((now) => now.copyWith(notes: 'Their notes'));
    await tester.tap(find.textContaining('Cancel').last);
    await tester.pumpAndSettle();
    // It asks first.
    await tester.tap(find.text('Cancel rehearsal').last);
    await tester.pumpAndSettle();

    expect(stored().status, Rehearsal.statusCancelled);
    expect(stored().notes, 'Their notes');
  });
}
