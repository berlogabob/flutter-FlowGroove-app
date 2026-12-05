import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveSession Model', () {
    test('round-trips through fromJson and equals the original', () {
      final sections = <Section>[
        Section(id: 'sec-1', name: 'Intro'),
        Section(id: 'sec-2', name: 'Verse'),
      ];
      const spans = <SectionSpan>[
        SectionSpan(sectionId: 'sec-1', startBar: 0, bars: 4),
        SectionSpan(sectionId: 'sec-2', startBar: 4, bars: 4),
      ];
      final session = LiveSession(
        id: 's1',
        hostUid: 'host-1',
        status: 'live',
        song: LiveSong(
          title: 'Test Song',
          artist: 'Test Artist',
          bpm: 120,
          beatsPerBar: 4,
          sections: sections,
          spans: spans,
        ),
        transport: LiveTransport(
          playing: false,
          bpm: 120,
          beatsPerBar: 4,
          anchorBar: 0,
          anchorServerMs: 0,
          playingId: 'a',
          queuedId: 'b',
          queuedAtBar: 8,
        ),
      );

      final restored = LiveSession.fromJson('s1', session.toJson());

      expect(restored, equals(session));
    });

    test('LiveTransport.fromJson({}) defaults', () {
      final transport = LiveTransport.fromJson(<String, dynamic>{});

      expect(transport.bpm, equals(120));
      expect(transport.beatsPerBar, equals(4));
      expect(transport.playing, isFalse);
    });

    test('toJson omits id keys when ids are null', () {
      final transport = LiveTransport(
        playing: false,
        bpm: 120,
        beatsPerBar: 4,
        anchorBar: 0,
        anchorServerMs: 0,
      );

      final json = transport.toJson();

      expect(json.containsKey('playingId'), isFalse);
      expect(json.containsKey('queuedId'), isFalse);
      expect(json.containsKey('queuedAtBar'), isFalse);
    });
  });
}
