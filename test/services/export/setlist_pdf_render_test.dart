// Builds every setlist PDF from the fixture below, with the network blocked,
// and reads the printed text back out of the file.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/services/export/pdf_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';

/// Fails the build at once when anything opens a connection.
class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      throw const SocketException('The network is off in this test');
}

const _stamp = '2026-01-02T00:00:00.000';

/// As Firestore returns it: a gig with a guest, a break, a song played in
/// another key and tempo, and a song that only has its original key and tempo.
final _fixture = <String, dynamic>{
  'setlist': {
    'id': 'set-1',
    'bandId': 'band-1',
    'name': 'Зимний концерт',
    'description': 'Two short sets — with a guest…',
    'eventLocation': 'Клуб',
    'songIds': ['snow', 'river', 'snow'],
    'items': [
      {
        'id': 'i1',
        'songId': 'snow',
        'keyOverride': 'Em',
        'bpmOverride': 92,
        'performerIds': ['guest'],
      },
      {'id': 'i2', 'type': 'break', 'breakType': 'break', 'breakLabel': 'Bar'},
      {'id': 'i3', 'songId': 'river'},
      {'id': 'i4', 'songId': 'snow'},
    ],
    'eventKit': {
      'stage': {
        'back-left': [
          {'kind': 'equipment', 'label': 'Bass amp', 'brand': 'Combo'},
        ],
        'front-center': [
          {'kind': 'member', 'label': 'Анна'},
        ],
      },
      'people': [
        {'id': 'guest', 'name': 'Анна', 'role': 'vocals', 'notes': 'Set 1'},
      ],
      'rider': [
        {'label': 'Mic stand', 'qty': 2, 'done': true},
        {'label': 'Стул', 'notes': 'low', 'done': false},
      ],
    },
    'createdAt': _stamp,
    'updatedAt': _stamp,
  },
  'songs': [
    {
      'id': 'snow',
      'title': 'Белый снег',
      'artist': 'Группа',
      'originalKey': 'Dm',
      'originalBPM': 140,
      'ourKey': 'Am',
      'ourBPM': 120,
      'sections': [
        {
          'id': 's1',
          'name': 'Куплет',
          'chordChart':
              '[Am]Белый снег [F]летит, све[C]тает\n'
              'G       Dm\n'
              'Тихо за окном\n'
              'e|--0--3--|',
        },
        {'id': 's2', 'name': 'Outro', 'notes': 'Am  F  C'},
      ],
      'createdAt': _stamp,
      'updatedAt': _stamp,
    },
    {
      'id': 'river',
      'title': 'River',
      'artist': 'Someone',
      'originalKey': 'F#m',
      'originalBPM': 77,
      'sections': [
        {
          'id': 's3',
          'name': 'Verse',
          'chordChart': '[F♯m]Down by the [E]river, don’t go…',
        },
      ],
      'createdAt': _stamp,
      'updatedAt': _stamp,
    },
  ],
};

/// The words drawn in [bytes], in drawing order, one space between them.
String _printedText(Uint8List bytes) {
  final raw = latin1.decode(bytes);
  String inflate(int objectStart) {
    var from = raw.indexOf('stream', objectStart) + 'stream'.length;
    final end = raw.indexOf('endstream', from);
    while (bytes[from] == 13 || bytes[from] == 10) {
      from++;
    }
    final body = bytes.sublist(from, end);
    try {
      return latin1.decode(zlib.decode(body));
    } on FormatException {
      return latin1.decode(body);
    }
  }

  final objects = {
    for (final m in RegExp(r'(\d+) 0 obj').allMatches(raw))
      m.group(1)!: m.start,
  };
  // Font object -> its code-to-character table.
  final tables = <String, Map<String, String>>{};
  for (final MapEntry(key: id, value: start) in objects.entries) {
    final end = raw.indexOf('endobj', start);
    final cmap = RegExp(r'/ToUnicode (\d+) 0 R')
        .firstMatch(raw.substring(start, end))
        ?.group(1);
    if (cmap == null) continue;
    tables[id] = {
      for (final m in RegExp(
        '<([0-9a-fA-F]{4})> <([0-9a-fA-F]{4})>',
      ).allMatches(inflate(objects[cmap]!)))
        m.group(1)!.toLowerCase(): String.fromCharCode(
          int.parse(m.group(2)!, radix: 16),
        ),
    };
  }

  final words = <String>[];
  for (final m in RegExp(r'/Contents (\d+) 0 R').allMatches(raw)) {
    final page = inflate(objects[m.group(1)!]!);
    var font = '';
    for (final t in RegExp(
      r'/F(\d+) [\d.]+ Tf|<([0-9a-fA-F]+)>|\(((?:\\.|[^\\)])*)\)',
    ).allMatches(page)) {
      if (t.group(1) != null) {
        font = t.group(1)!;
      } else if (t.group(2) case final hex?) {
        words.add(
          [
            for (var i = 0; i + 4 <= hex.length; i += 4)
              tables[font]?[hex.substring(i, i + 4).toLowerCase()] ?? '?',
          ].join(),
        );
      } else {
        words.add(t.group(3)!);
      }
    }
  }
  return words.join(' ');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final setlist = Setlist.fromJson(_fixture['setlist'] as Map<String, dynamic>);
  final songs = [
    for (final s in _fixture['songs'] as List)
      Song.fromJson(s as Map<String, dynamic>),
  ];

  setUp(() {
    final before = HttpOverrides.current;
    HttpOverrides.global = _NoNetwork();
    addTearDown(() => HttpOverrides.global = before);
  });

  Future<Uint8List> build(SetlistPdfLayout layout) =>
      PdfService.buildSetlistBytes(
        setlist,
        songs,
        layout: layout,
        performerId: layout == SetlistPdfLayout.performer ? 'guest' : null,
      );

  group('setlist PDF render', () {
    test('the fixture parses into models the PDF can consume', () {
      expect(setlist.name, isNotEmpty);
      expect(songs, isNotEmpty);
      // effectiveItems is what the PDF iterates; a break divider has no songId.
      expect(
        setlist.effectiveItems.where((i) => i.isBreak),
        isNotEmpty,
        reason: 'expected the medley divider to survive parsing',
      );
      expect(
        setlist.eventKit?.people ?? const [],
        isNotEmpty,
        reason: 'the lineup section needs an Event Kit roster',
      );
      expect(
        setlist.effectiveItems.where((i) => i.performerIds.isNotEmpty),
        isNotEmpty,
        reason: 'per-song performers are the whole point of the lineup section',
      );
    });

    for (final layout in SetlistPdfLayout.values) {
      test('${layout.name}: a valid PDF without a network', () async {
        final bytes = await build(layout);
        expect(
          bytes.length,
          greaterThan(2000),
          reason: '$layout produced a suspiciously small file',
        );
        // A PDF must start with %PDF- and end with the EOF marker.
        expect(
          String.fromCharCodes(bytes.take(5)),
          '%PDF-',
          reason: '$layout is not a PDF',
        );
        expect(
          String.fromCharCodes(bytes.skip(bytes.length - 8)),
          contains('EOF'),
          reason: '$layout is truncated',
        );
        expect(_printedText(bytes), contains('Белый снег'));
      });
    }
  });

  // The gig's own key and tempo, else the band's, else the original ones.
  for (final (layout, gig, original, usual) in [
    (SetlistPdfLayout.detailed, 'Em 92 BPM', 'F#m 77 BPM', 'Am 120 BPM'),
    (SetlistPdfLayout.eventGuide, 'Em 92 BPM', 'F#m 77 BPM', 'Am 120 BPM'),
    for (final list in [
      SetlistPdfLayout.compact,
      SetlistPdfLayout.performer,
      SetlistPdfLayout.pack,
    ])
      (list, 'Em · 92 BPM', 'F#m · 77 BPM', 'Am · 120 BPM'),
    (
      SetlistPdfLayout.cheatSheet,
      'Em · minor · 92 BPM',
      'F#m · minor · 77 BPM',
      'Am · minor · 120 BPM',
    ),
  ]) {
    test("${layout.name}: prints the gig's key and tempo", () async {
      final text = _printedText(await build(layout));
      expect(text, contains(gig));
      expect(text, contains(original));
      // The same song later in the set, without a gig key.
      expect(text, contains(usual));
    });
  }

  test("the pack has a sheet per setlist song, in the gig's key", () async {
    final text = _printedText(await build(SetlistPdfLayout.pack));
    final sheets = [
      'Белый снег Em · minor · 92 BPM',
      'River F#m · minor · 77 BPM',
      'Белый снег Am · minor · 120 BPM',
    ].map(text.indexOf).toList();
    expect(sheets, everyElement(isNonNegative));
    expect(sheets, [...sheets]..sort());
  });

  test('the pack prints chords over Cyrillic and Latin lyrics', () async {
    final text = _printedText(await build(SetlistPdfLayout.pack));
    // Each chord comes right before the syllable it stands over.
    expect(text, contains('Am Белый снег F летит, све C тает'));
    // Chords typed on their own line above the lyrics.
    expect(text, contains('G Тихо за Dm окном'));
    expect(text, contains('e|--0--3--|'));
    expect(text, contains("Down by the river, don't go..."));
    expect(text, contains('F#m E'));
  });

  for (final fitOnePage in [true, false]) {
    test('a song sheet prints offline, one page: $fitOnePage', () async {
      final bytes = await PdfService.buildSongSheetBytes(
        songs.first.title,
        songs.first.sections,
        transpose: 2,
        songKey: 'B♭m',
        bpm: 92,
        timeTop: 4,
        fitOnePage: fitOnePage,
      );
      final text = _printedText(bytes);
      expect(text, contains('Белый снег Bbm · minor · 92 BPM'));
      expect(text, contains('Bm Белый снег G летит, све D тает'));
    });
  }

  test('no PDF prints an empty box for a sign the font lacks', () async {
    final log = <String>[];
    await runZoned(
      () async {
        for (final layout in SetlistPdfLayout.values) {
          await build(layout);
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => log.add(line),
      ),
    );
    expect(log.where((l) => l.startsWith('Unable to find a font')), isEmpty);
  });

  test('the bundled fonts hold every sign the PDFs print', () {
    const signs =
        'AZaz09#×•·—–…№«»’“”[]éüß'
        'АБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ'
        'абвгдеёжзийклмнопрстуфхцчшщъыьэюяІіЇїЄєҐґ';
    final missing = <String>{};
    for (final face in ['Regular', 'Bold', 'Italic', 'BoldItalic']) {
      final data = File('assets/fonts/Roboto-$face.ttf').readAsBytesSync();
      final font = PdfTtfFont(PdfDocument(), ByteData.sublistView(data));
      for (final rune in signs.runes) {
        if (!font.isRuneSupported(rune)) {
          missing.add('$face ${String.fromCharCode(rune)}');
        }
      }
    }
    expect(missing, isEmpty);
  });
}
