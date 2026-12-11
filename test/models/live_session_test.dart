import 'package:flowgroove/models/live_session.dart';
import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/models/metronome_state.dart';
import 'package:flowgroove/models/section.dart';
import 'package:flowgroove/models/section_span.dart';
import 'package:flowgroove/models/song.dart';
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
        transport: const LiveTransport(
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
      expect(session.toJson().containsKey('setlist'), isFalse);
      expect(restored.setlist, isNull);
      final withSetlist = LiveSession(
        id: session.id,
        hostUid: session.hostUid,
        status: session.status,
        song: session.song,
        transport: session.transport,
        setlist: const LiveSetlist(
          title: 'Set',
          items: [LiveSetlistItem(title: 'Test Song', artist: 'Test Artist')],
          index: 0,
        ),
      );
      expect(LiveSession.fromJson('s1', withSetlist.toJson()), withSetlist);
      expect(
        LiveSetlist.fromJson(const {}),
        const LiveSetlist(title: '', items: [], index: 0),
      );
      expect(
        LiveSetlistItem.fromJson(const {}),
        const LiveSetlistItem(title: '', artist: ''),
      );
    });

    test('LiveTransport.fromJson({}) defaults', () {
      final transport = LiveTransport.fromJson(const <String, dynamic>{});

      expect(transport.bpm, equals(120));
      expect(transport.beatsPerBar, equals(4));
      expect(transport.playing, isFalse);
    });

    test('toJson omits id keys when ids are null', () {
      const transport = LiveTransport(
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

  test('liveSongFrom drops spans from another song', () {
    final now = DateTime(2020);
    final song = Song(
      id: 's',
      title: 'T',
      artist: 'A',
      createdAt: now,
      updatedAt: now,
      sections: [Section(id: 'mine', name: 'Verse')],
    );
    final live = liveSongFrom(song, MetronomeState.initial(), const [
      SectionSpan(sectionId: 'mine', startBar: 0, bars: 4),
      SectionSpan(sectionId: 'other', startBar: 4, bars: 4),
    ]);
    expect(live.spans.map((s) => s.sectionId), ['mine']);
  });

  test('hostGone reads the heartbeat against the live limit', () {
    LiveSession at(String status, Object? beat) => LiveSession.fromJson('s', {
      'hostUid': 'h',
      'status': status,
      'heartbeatAt': beat,
    });
    final limit = LiveSession.staleAfter.inMilliseconds;

    expect(at('live', 1000).heartbeatMs, 1000);
    expect(at('live', DateTime.fromMillisecondsSinceEpoch(5)).heartbeatMs, 5);
    expect(at('live', 1000).hostGone(1000 + limit), isFalse);
    expect(at('live', 1000).hostGone(1001 + limit), isTrue);
    // An ended session is ended, not gone; no heartbeat is an older host app.
    expect(at('ended', 1000).hostGone(1001 + limit), isFalse);
    expect(at('live', null).hostGone(1 << 50), isFalse);
    expect(at('live', 'garbage').heartbeatMs, isNull);
  });
}
