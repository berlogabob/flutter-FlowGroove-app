import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import '../models/rehearsal.dart';
import '../models/setlist.dart';

// ponytail: hand-rolled ICS; swap for a lib only if we need recurrence/timezones.

/// Builds an iCalendar (.ics) document for a confirmed rehearsal.
/// Times are emitted as UTC (`...Z`), which every calendar app accepts.
/// Returns null if the rehearsal has no confirmed slot.
String? rehearsalToIcs(Rehearsal rehearsal, {String? setlistName}) {
  final slot = rehearsal.confirmedSlot;
  if (slot == null) return null;

  final descParts = <String>[
    if (setlistName != null && setlistName.isNotEmpty) 'Setlist: $setlistName',
    if (rehearsal.notes != null && rehearsal.notes!.isNotEmpty)
      rehearsal.notes!,
  ];

  return _calendar('Rehearsal', [
    'UID:rehearsal-${rehearsal.id}@flowgroove.app',
    'DTSTAMP:${_ics(DateTime.now())}',
    'DTSTART:${_ics(slot.startTime)}',
    'DTEND:${_ics(slot.endTime)}',
    'SUMMARY:${_esc(rehearsal.title)}',
    if (rehearsal.location != null && rehearsal.location!.isNotEmpty)
      'LOCATION:${_esc(rehearsal.location!)}',
    if (descParts.isNotEmpty) 'DESCRIPTION:${_esc(descParts.join('\n'))}',
  ]);
}

/// The .ics of a gig. With a start time it is an entry at that local time (a
/// "floating" time without a zone), without one an all-day entry. Returns null
/// if the gig has no date.
String? gigToIcs(Setlist setlist) {
  final date = setlist.eventDateTime;
  if (date == null) return null;
  final place = setlist.eventLocation;
  final notes = setlist.description;
  // DTEND of an all-day entry is the day after. The constructor handles the
  // end of a month and, unlike adding 24 hours, a clock change.
  final next = DateTime(date.year, date.month, date.day + 1);
  return _calendar('Gig', [
    'UID:gig-${setlist.id}@flowgroove.app',
    'DTSTAMP:${_ics(DateTime.now())}',
    if (date.hasStartTime)
      'DTSTART:${_day(date)}T${_two(date.hour)}${_two(date.minute)}00'
    else ...[
      'DTSTART;VALUE=DATE:${_day(date)}',
      'DTEND;VALUE=DATE:${_day(next)}',
    ],
    'SUMMARY:${_esc(setlist.name)}',
    if (place != null && place.isNotEmpty) 'LOCATION:${_esc(place)}',
    if (notes != null && notes.isNotEmpty) 'DESCRIPTION:${_esc(notes)}',
  ]);
}

String _calendar(String product, List<String> event) => [
  'BEGIN:VCALENDAR',
  'VERSION:2.0',
  'PRODID:-//FlowGroove//$product//EN',
  'BEGIN:VEVENT',
  ...event,
  'END:VEVENT',
  'END:VCALENDAR',
].join('\r\n');

/// Builds the .ics and opens the share sheet. Returns false on failure or if
/// there is no confirmed slot.
Future<bool> shareRehearsalIcs(Rehearsal rehearsal, {String? setlistName}) =>
    _share(
      rehearsalToIcs(rehearsal, setlistName: setlistName),
      title: rehearsal.title,
      fallback: 'rehearsal',
    );

/// The same for a gig. False on failure or if the gig has no date.
Future<bool> shareGigIcs(Setlist setlist) =>
    _share(gigToIcs(setlist), title: setlist.name, fallback: 'gig');

Future<bool> _share(
  String? ics, {
  required String title,
  required String fallback,
}) async {
  if (ics == null) return false;
  try {
    final fileName = icsFileName(title, fallback);
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            utf8.encode(ics),
            name: fileName,
            mimeType: 'text/calendar',
          ),
        ],
        fileNameOverrides: [fileName],
        subject: 'FlowGroove — $title',
      ),
    );
    return true;
  } catch (e, stackTrace) {
    debugPrint('ICS share failed: $e\n$stackTrace');
    return false;
  }
}

/// UTC basic format: 20260702T190000Z
String _ics(DateTime dt) {
  final u = dt.toUtc();
  return '${_day(u)}T${_two(u.hour)}${_two(u.minute)}${_two(u.second)}Z';
}

/// 20260702, from the fields of [dt] as they are.
String _day(DateTime dt) =>
    '${dt.year.toString().padLeft(4, '0')}${_two(dt.month)}${_two(dt.day)}';

String _two(int n) => n.toString().padLeft(2, '0');

/// Escapes text per RFC 5545 (commas, semicolons, backslashes, newlines).
String _esc(String s) => s
    .replaceAll(r'\', r'\\')
    .replaceAll(',', r'\,')
    .replaceAll(';', r'\;')
    .replaceAll(RegExp(r'\r\n?|\n'), r'\n');

/// The title as a file name, without the characters file systems refuse.
@visibleForTesting
String icsFileName(String title, String fallback) {
  final cleaned = title
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '')
      .trim()
      .replaceAll(RegExp(r'^\.+'), '');
  // shortcut: 60 code points keep the name under 255 bytes in any script, but
  // can cut an emoji made of several of them.
  final short = String.fromCharCodes(cleaned.runes.take(60)).trim();
  return '${short.isEmpty ? fallback : short}.ics';
}
