import 'package:flowgroove/models/live_transport.dart';
import 'package:flowgroove/utils/live_clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const transport = LiveTransport(
    playing: true,
    bpm: 120,
    beatsPerBar: 4,
    anchorBar: 2,
    anchorServerMs: 10000,
    playingId: 'a',
    queuedId: 'b',
    queuedAtBar: 3,
  );

  group('livePosition', () {
    test('at the anchor time the position is bar 2 beat 0 phase 0', () {
      final position = livePosition(transport, 10000);
      expect(position.bar, 2);
      expect(position.beat, 0);
      expect(position.phase, 0);
    });

    test('at 10500 the position is bar 2 beat 1', () {
      final position = livePosition(transport, 10500);
      expect(position.bar, 2);
      expect(position.beat, 1);
      expect(position.phase, 0);
    });

    test('at 10250 the position is bar 2 beat 0 with phase 0.5', () {
      final position = livePosition(transport, 10250);
      expect(position.bar, 2);
      expect(position.beat, 0);
      expect(position.phase, closeTo(0.5, 1e-9));
    });

    test('at 12000 the position is bar 3 beat 0', () {
      final position = livePosition(transport, 12000);
      expect(position.bar, 3);
      expect(position.beat, 0);
      expect(position.phase, 0);
    });

    test('at 9500 the position is bar 1 beat 3', () {
      final position = livePosition(transport, 9500);
      expect(position.bar, 1);
      expect(position.beat, 3);
      expect(position.phase, 0);
    });

    test('when not playing the position holds the anchor', () {
      final stopped = const LiveTransport(
        playing: false,
        bpm: 120,
        beatsPerBar: 4,
        anchorBar: 2,
        anchorServerMs: 10000,
        playingId: 'a',
        queuedId: 'b',
        queuedAtBar: 3,
      );
      final position = livePosition(stopped, 99999);
      expect(position.bar, 2);
      expect(position.beat, 0);
      expect(position.phase, 0);
    });
  });

  group('liveSectionAt', () {
    test('returns the playing section before the queued bar', () {
      expect(liveSectionAt(transport, 2), 'a');
    });

    test('returns the queued section from the queued bar on', () {
      expect(liveSectionAt(transport, 3), 'b');
      expect(liveSectionAt(transport, 9), 'b');
    });

    test('returns the playing id when queuedId is null', () {
      final noQueued = const LiveTransport(
        playing: true,
        bpm: 120,
        beatsPerBar: 4,
        anchorBar: 2,
        anchorServerMs: 10000,
        playingId: 'a',
      );
      expect(liveSectionAt(noQueued, 2), 'a');
    });
  });

  group('0.42 and newer in one session', () {
    /// How 0.42 reads the beat, kept as it was.
    ({int bar, int beat, double phase}) positionIn042(
      Map<String, dynamic> json,
      int nowServerMs,
    ) {
      final bpm = (json['bpm'] as num?)?.toDouble() ?? 120;
      final beatsPerBar = (json['beatsPerBar'] as num?)?.toInt() ?? 4;
      final anchorBar = (json['anchorBar'] as num?)?.toInt() ?? 0;
      final anchorServerMs = (json['anchorServerMs'] as num?)?.toInt() ?? 0;
      final beatsF = (nowServerMs - anchorServerMs) / (60000 / bpm);
      final whole = beatsF.floor();
      final total = anchorBar * beatsPerBar + whole;
      final bar = (total / beatsPerBar).floor();
      return (bar: bar, beat: total - bar * beatsPerBar, phase: beatsF - whole);
    }

    test('a 0.42 follower reads what a new host writes', () {
      const written = {
        'playing': true,
        'bpm': 169.6,
        'beatsPerBar': 4,
        'anchorBar': 5,
        'anchorServerMs': 20000,
        'playingId': 'v',
        'before': {
          'playing': true,
          'bpm': 120.0,
          'beatsPerBar': 4,
          'anchorBar': 0,
          'anchorServerMs': 10000,
          'playingId': 'v',
        },
      };
      final transport = LiveTransport.fromJson(written);
      expect(transport.toJson(), written);
      for (final ms in [20000, 20700, 31000]) {
        expect(positionIn042(written, ms), livePosition(transport, ms));
      }
      // Before the change it is on the new tempo already, and on the change it
      // begins the same bar as everyone.
      expect(positionIn042(written, 19999).bar, 4);
      expect(livePosition(transport, 19000).bar, 4);
      expect(livePosition(transport, 19000).beat, 2);
    });

    test('a new follower reads what a 0.42 host writes', () {
      final transport = LiveTransport.fromJson(const {
        'playing': true,
        'bpm': 120.0,
        'beatsPerBar': 4,
        'anchorBar': 2,
        'anchorServerMs': 10000,
        'playingId': 'a',
        'queuedId': 'b',
        'queuedAtBar': 3,
      });
      expect(transport.before, isNull);
      expect(livePosition(transport, 12500), (bar: 3, beat: 1, phase: 0.0));
      expect(livePosition(transport, 9500), (bar: 1, beat: 3, phase: 0.0));
    });

    test('a beat that makes no sense is no beat', () {
      for (final json in [
        {'bpm': 0},
        {'bpm': double.infinity},
        {'bpm': double.nan},
        {'beatsPerBar': 0},
      ]) {
        expect(LiveTransport.fromJson(json).hasBeat, isFalse, reason: '$json');
      }
      expect(transport.hasBeat, isTrue);
    });
  });
}
