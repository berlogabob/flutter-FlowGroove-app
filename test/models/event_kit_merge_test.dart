// Two people change the same event kit area: entry by entry, both are kept.

import 'package:flowgroove/models/event_kit.dart';
import 'package:flowgroove/models/event_kit_merge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const drums = StagePlacement(kind: 'equipment', label: 'Drum kit');
  const amp = StagePlacement(kind: 'equipment', label: 'Amp');
  const ana = EventPerson(id: 'p1', name: 'Ana', role: 'client');

  test('one zone changed by both keeps both placements', () {
    final merged = mergeEventKitArea(
      'stage',
      before: const EventKit(),
      after: const EventKit(
        stage: {
          'back-left': [drums],
        },
      ),
      current: const EventKit(
        stage: {
          'back-left': [amp],
          'mid-left': [amp],
        },
      ).toJson(),
    );
    final stage = EventKit.fromJson({'stage': merged.value}).stage;
    expect(stage['back-left']!.map((p) => p.label), ['Amp', 'Drum kit']);
    expect(stage['mid-left']!.single.label, 'Amp');
    expect(merged.zones, {'back-left'});
  });

  test('fields of a person this version does not know stay', () {
    final merged = mergeEventKitArea(
      'people',
      before: const EventKit(people: [ana]),
      after: EventKit(people: [ana.copyWith(notes: 'Call')]),
      current: {
        'people': [
          {...ana.toJson(), 'fromNewerApp': 1},
        ],
      },
    );
    expect(merged.value, [
      {...ana.toJson(), 'fromNewerApp': 1, 'notes': 'Call'},
    ]);
    expect(merged.bothChanged, isEmpty);
  });

  test('the same field changed by both is named', () {
    final merged = mergeEventKitArea(
      'people',
      before: const EventKit(people: [ana]),
      after: EventKit(people: [ana.copyWith(role: 'manager')]),
      current: EventKit(people: [ana.copyWith(role: 'driver')]).toJson(),
    );
    expect((merged.value as List).single, containsPair('role', 'manager'));
    expect(merged.bothChanged, {'role'});
  });

  test('a person stored before ids existed is matched by name', () {
    final before = EventKit.fromJson({
      'people': [
        {'name': 'Bea', 'role': 'driver'},
      ],
    });
    final merged = mergeEventKitArea(
      'people',
      before: before,
      after: const EventKit(),
      current: {
        'people': [
          {'name': 'Bea', 'role': 'driver'},
          ana.toJson(),
        ],
      },
    );
    expect(merged.value, [ana.toJson()]);
  });

  test('equal rider labels are separate items', () {
    const item = RiderItem(label: 'Mic');
    final merged = mergeEventKitArea(
      'rider',
      before: const EventKit(rider: [item, item]),
      after: EventKit(rider: [item, item.copyWith(done: true)]),
      current: const EventKit(rider: [item, item]).toJson(),
    );
    expect((merged.value as List).map((r) => (r as Map)['done']), [
      false,
      true,
    ]);
  });
}
