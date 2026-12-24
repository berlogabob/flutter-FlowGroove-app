import 'package:intl/intl.dart';

import '../../../models/rehearsal.dart';

/// "Sat, Jul 4 · 19:00–21:00" for a candidate slot (device local time).
String formatSlotRange(CandidateSlot slot) {
  final day = DateFormat('EEE, MMM d').format(slot.startTime);
  final start = DateFormat('HH:mm').format(slot.startTime);
  final end = DateFormat('HH:mm').format(slot.endTime);
  return '$day · $start–$end';
}

/// "Sat, Jul 4 · 18:00" for a response deadline (device local time).
String formatDeadline(DateTime deadline) =>
    DateFormat('EEE, MMM d · HH:mm').format(deadline);

/// End of a slot that starts at [start] and ends at this time of day. An end
/// before the start is after midnight; the same time means the usual 2 hours.
DateTime slotEnd(DateTime start, {required int hour, required int minute}) {
  final end = DateTime(start.year, start.month, start.day, hour, minute);
  if (end.isAfter(start)) return end;
  if (end.isAtSameMomentAs(start)) return start.add(const Duration(hours: 2));
  return DateTime(start.year, start.month, start.day + 1, hour, minute);
}
