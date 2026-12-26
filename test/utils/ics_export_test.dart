import 'package:flowgroove/models/rehearsal.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/utils/ics_export.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('setlist name and notes are two lines', () {
    final rehearsal = Rehearsal(
      id: 'r',
      bandId: 'b',
      title: 'Friday',
      candidateSlots: [
        CandidateSlot(
          id: 's',
          startTime: DateTime.utc(2027, 6, 12, 19),
          endTime: DateTime.utc(2027, 6, 12, 21),
        ),
      ],
      confirmedSlotId: 's',
      notes: 'Bring cables',
      createdBy: 'u',
      createdAt: DateTime.utc(2027),
      updatedAt: DateTime.utc(2027),
    );
    final ics = rehearsalToIcs(rehearsal, setlistName: 'Main set')!;
    expect(ics, contains(r'DESCRIPTION:Setlist: Main set\nBring cables'));
  });

  Setlist gig(DateTime? date) => Setlist(
    id: 'g',
    bandId: 'b',
    name: 'Концерт, лето',
    eventDateTime: date,
    eventLocation: 'Bar, main room; 2nd floor',
    createdAt: DateTime(2027),
    updatedAt: DateTime(2027),
  );

  test('a gig without a start time is an all-day entry with the place', () {
    final ics = gigToIcs(gig(DateTime(2027, 12, 31)))!;
    expect(ics, contains('DTSTART;VALUE=DATE:20271231\r\n'));
    expect(ics, contains('DTEND;VALUE=DATE:20280101\r\n'));
    expect(ics, contains('LOCATION:Bar\\, main room\\; 2nd floor\r\n'));
    expect(ics, contains('SUMMARY:Концерт\\, лето\r\n'));
  });

  test('a gig with a start time starts then, local time', () {
    final day = DateTime(2027, 6, 12);
    expect(
      gigToIcs(gig(day.startingAt(19, 30))),
      contains('DTSTART:20270612T193000\r\n'),
    );
    expect(
      gigToIcs(gig(day.startingAt(0, 0))),
      contains('DTSTART:20270612T000000\r\n'),
    );
    expect(gigToIcs(gig(null)), isNull);
  });

  test('a non-Latin title stays the file name', () {
    expect(
      icsFileName('Репетиция, пт 1/2?', 'rehearsal'),
      'Репетиция, пт 12.ics',
    );
    expect(icsFileName('  ///  ', 'rehearsal'), 'rehearsal.ics');
  });
}
