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
}
