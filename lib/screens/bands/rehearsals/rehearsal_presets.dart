import '../../../models/rehearsal.dart';

/// "Same as last time" for a new rehearsal (UX audit P1-7): the band's most
/// recently created rehearsal, whose members, setlist, venue and times a new
/// proposal can start from. Null when the band has none.
Rehearsal? lastRehearsal(Iterable<Rehearsal> rehearsals) {
  Rehearsal? last;
  for (final r in rehearsals) {
    if (last == null || r.createdAt.isAfter(last.createdAt)) last = r;
  }
  return last;
}

/// [last]'s times moved forward by whole weeks so each starts after [now]:
/// same weekday, same wall-clock time. A confirmed rehearsal repeats the slot
/// that was played; a proposal repeats all of its options.
List<CandidateSlot> repeatSlots(
  Rehearsal last,
  DateTime now,
  String Function() newId,
) {
  final source = last.confirmedSlot == null
      ? last.candidateSlots
      : [last.confirmedSlot!];
  final slots = <CandidateSlot>[];
  for (final slot in source) {
    var weeks = 0;
    while (!_plusWeeks(slot.startTime, weeks).isAfter(now)) {
      weeks++;
    }
    slots.add(
      CandidateSlot(
        id: newId(),
        startTime: _plusWeeks(slot.startTime, weeks),
        endTime: _plusWeeks(slot.endTime, weeks),
        utcOffset: _plusWeeks(slot.startTime, weeks).timeZoneOffset.inMinutes,
      ),
    );
  }
  slots.sort((a, b) => a.startTime.compareTo(b.startTime));
  return slots;
}

// Calendar days, not 7 * 24 h: keeps 19:00 at 19:00 across a clock change.
DateTime _plusWeeks(DateTime t, int weeks) =>
    DateTime(t.year, t.month, t.day + 7 * weeks, t.hour, t.minute);
