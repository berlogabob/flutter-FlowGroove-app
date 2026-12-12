// UX audit P1-7: a new rehearsal can repeat the last one in one tap, and
// invites the whole band by default.
import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/providers/data/data_providers.dart';
import 'package:flowgroove/screens/bands/rehearsals/rehearsal_edit_screen.dart';
import 'package:flowgroove/screens/bands/rehearsals/rehearsal_presets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/mocks.dart';
import '../../../helpers/test_helpers.dart';

Rehearsal _rehearsal({
  required String id,
  required DateTime createdAt,
  required List<CandidateSlot> slots,
  String? confirmedSlotId,
  List<String> required = const ['a'],
  List<String> optional = const [],
}) => Rehearsal(
  id: id,
  bandId: 'band1',
  createdBy: 'a',
  title: 'Thursday rehearsal',
  candidateSlots: slots,
  requiredMemberUids: required,
  optionalMemberUids: optional,
  setlistId: 'autumn',
  venueType: Rehearsal.venueCustom,
  location: 'Studio A',
  confirmedSlotId: confirmedSlotId,
  createdAt: createdAt,
  updatedAt: createdAt,
);

CandidateSlot _slot(String id, DateTime start) => CandidateSlot(
  id: id,
  startTime: start,
  endTime: start.add(const Duration(hours: 2)),
);

void main() {
  group('presets', () {
    test('the last rehearsal is the most recently created one', () {
      final older = _rehearsal(
        id: 'r1',
        createdAt: DateTime(2026, 11),
        slots: [],
      );
      final newer = _rehearsal(
        id: 'r2',
        createdAt: DateTime(2026, 12),
        slots: [],
      );
      expect(lastRehearsal([newer, older])?.id, 'r2');
      expect(lastRehearsal(const []), isNull);
    });

    test('times move to the next same weekday and time', () {
      // Thu 3 Dec 2026 19:00; now is Sat 12 Dec.
      final last = _rehearsal(
        id: 'r1',
        createdAt: DateTime(2026, 11, 30),
        slots: [_slot('s1', DateTime(2026, 12, 3, 19))],
      );
      var n = 0;
      final slots = repeatSlots(
        last,
        DateTime(2026, 12, 12, 10),
        () => 'n${n++}',
      );
      expect(slots.single.startTime, DateTime(2026, 12, 17, 19));
      expect(slots.single.endTime, DateTime(2026, 12, 17, 21));
      expect(slots.single.id, 'n0');
    });

    test('a confirmed rehearsal repeats only the slot that was played', () {
      final last = _rehearsal(
        id: 'r1',
        createdAt: DateTime(2026, 11, 30),
        slots: [
          _slot('s1', DateTime(2026, 12, 3, 19)),
          _slot('s2', DateTime(2026, 12, 5, 14)),
        ],
        confirmedSlotId: 's2',
      );
      final slots = repeatSlots(last, DateTime(2026, 12, 12, 10), () => 'x');
      // Sat 5 Dec 14:00 → Sat 12 Dec 14:00, still ahead of 10:00 that day.
      expect(slots.single.startTime, DateTime(2026, 12, 12, 14));
    });

    test('a slot still ahead keeps its date', () {
      final last = _rehearsal(
        id: 'r1',
        createdAt: DateTime(2026, 12, 10),
        slots: [_slot('s1', DateTime(2026, 12, 20, 19))],
      );
      final slots = repeatSlots(last, DateTime(2026, 12, 12), () => 'x');
      expect(slots.single.startTime, DateTime(2026, 12, 20, 19));
    });
  });

  group('editor', () {
    final band = MockDataHelper.createMockBand(
      members: [
        BandMember(uid: 'a', role: BandMember.roleAdmin, displayName: 'Alex'),
        BandMember(uid: 'b', role: BandMember.roleEditor, displayName: 'Sam'),
      ],
    );

    Future<void> pump(WidgetTester tester, List<Rehearsal> rehearsals) async {
      tester.view.physicalSize = const Size(412, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpAppWidget(
        tester,
        RehearsalEditScreen(band: band),
        overrides: [
          bandSetlistsProvider(band.id).overrideWith(
            (ref) => Stream.value(<Setlist>[
              MockDataHelper.createMockSetlist(
                id: 'autumn',
                bandId: band.id,
                name: 'Autumn set',
              ),
            ]),
          ),
          bandRehearsalsProvider(band.id)
              .overrideWith((ref) => Stream.value(rehearsals)),
        ],
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a new rehearsal invites every member as required', (
      tester,
    ) async {
      await pump(tester, const []);
      expect(find.text('Alex · required'), findsOneWidget);
      expect(find.text('Sam · required'), findsOneWidget);
      expect(find.text('No earlier rehearsal yet'), findsOneWidget);
    });

    testWidgets('Use copies the last rehearsal', (tester) async {
      await pump(tester, [
        _rehearsal(
          id: 'r1',
          createdAt: DateTime(2020),
          slots: [_slot('s1', DateTime(2020, 1, 2, 19))],
          required: ['a'],
          optional: ['b'],
        ),
      ]);
      expect(find.text('Same as last time'), findsOneWidget);

      await tester.tap(find.text('Use'));
      await tester.pumpAndSettle();

      expect(find.text('Thursday rehearsal'), findsOneWidget);
      expect(find.text('Alex · required'), findsOneWidget);
      expect(find.text('Sam · optional'), findsOneWidget);
      expect(find.text('Autumn set'), findsOneWidget);
      expect(find.text('Studio A'), findsOneWidget);
      // One time option, on a Thursday at 19:00.
      expect(find.byIcon(Icons.schedule), findsOneWidget);
      // The slot row and the "Same as last time" summary.
      expect(find.textContaining('Thu, '), findsNWidgets(2));
      expect(find.textContaining('19:00–21:00'), findsWidgets);
    });
  });
}
