import 'dart:math' as math;

import 'transport.dart';
import 'voice_backend.dart';

/// One thing a track wants at a musical position.
class SeqHit {
  const SeqHit(
    this.beat, {
    required this.length,
    this.sample,
    this.gain = 1,
    this.bus = 0,
    this.offset = 0,
    this.duration,
    this.payload,
  });

  final double beat;

  /// Seconds the voice sounds; it counts against the voice budget that long.
  final double length;

  /// Seconds into the sample where the voice starts.
  final double offset;

  /// Seconds after which the voice is cut; null plays the sample to its end.
  final double? duration;

  /// The sample to play, or null for a hit that only reports [payload].
  final int? sample;
  final double gain;
  final int bus;

  /// Handed back by [Sequencer.takeDue] when this hit has been heard.
  final Object? payload;
}

/// A source of hits. Pure: the same grid and range give the same hits.
abstract class Track {
  /// Hits with [fromBeat] <= beat < [toBeat].
  Iterable<SeqHit> hits(Transport transport, double fromBeat, double toBeat);
}

/// Turns tracks into timed voices on a [VoiceBackend].
///
/// It has no timer of its own: whoever owns it calls [pump] often (every
/// 25-50 ms) and [takeDue] when it wants to show what has been heard. The
/// backend's clock places every sound, so a late pump costs nothing as long
/// as it comes within [horizon].
class Sequencer {
  Sequencer(this.backend, {this.maxLive = 400});

  final VoiceBackend backend;
  final transport = Transport();
  final tracks = <Track>[];

  /// Seconds of music kept scheduled ahead of the clock. Deeper survives a
  /// longer stall of the caller; edits are still heard at once, because
  /// [edit] takes back what it scheduled.
  double horizon = 2;

  /// Voices waiting or sounding at once. The backend silently steals voices
  /// past its own limit, so this must stay below it.
  final int maxLive;

  /// Nothing closer to the clock than this is scheduled or taken back: the
  /// mixer may already be rendering it.
  static const minLead = 0.04;

  /// Hits that came up too late to play (the caller stalled past [horizon]).
  /// They are skipped, never played late.
  int lateDropped = 0;

  final _live = <int, ({double beat, double end, int bus})>{};
  final _due = <({double at, double beat, Object payload})>[];
  var _filledToBeat = 0.0;
  var _nextVoice = 1;
  var _running = false;

  // Slack for comparing positions that went through time conversion.
  static const _slack = 1e-9;

  bool get running => _running;
  int get liveVoices => _live.length;

  /// Beat 0 sounds [lead] seconds from now and begins bar [firstBar].
  void start({
    required double bpm,
    required int beatsPerBar,
    double lead = 0.05,
    int firstBar = 0,
  }) {
    _clear();
    backend.keepRunning(on: true);
    final now = backend.now;
    transport.start(
      now + lead,
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      firstBar: firstBar,
    );
    _filledToBeat = 0;
    _running = true;
    _fill(now);
  }

  void stop() {
    final was = _running;
    _running = false;
    _clear();
    // After the voices are gone: the backend lets go of what they played in.
    if (was) backend.keepRunning(on: false);
  }

  /// Schedules everything up to [horizon] ahead that is not scheduled yet.
  void pump() {
    if (_running) _fill(backend.now);
  }

  // [now] is one reading of the backend clock. The clock steps a mix buffer at
  // a time, so a caller that has just placed something a fixed lead ahead of
  // a reading must fill with that same reading, or the step makes it "late".
  void _fill(double now) {
    _live.removeWhere((_, voice) => voice.end <= now);
    final toBeat = transport.beatAt(now + horizon);
    if (toBeat <= _filledToBeat) return;

    final hits = [
      for (final track in tracks)
        ...track.hits(transport, _filledToBeat, toBeat),
    ]..sort((a, b) => a.beat.compareTo(b.beat));
    final batch = <VoiceEvent>[];
    var filledTo = toBeat;
    // Where the hits of the beat being placed begin, to take them back.
    var beat = double.nan;
    var batchMark = 0;
    var dueMark = 0;
    for (final hit in hits) {
      final at = transport.timeOfBeat(hit.beat);
      if (at < now + minLead - _slack) {
        lateDropped++;
        continue;
      }
      if (hit.beat != beat) {
        beat = hit.beat;
        batchMark = batch.length;
        dueMark = _due.length;
      }
      final sample = hit.sample;
      if (sample != null) {
        if (_live.length >= maxLive) {
          // Out of voices: stop here and take the rest on a later pump. The
          // next fill starts at this beat again, so what this pass already
          // placed on it goes back, or it would be placed twice.
          for (final event in batch.skip(batchMark)) {
            _live.remove((event as PlayVoice).voice);
          }
          batch.removeRange(batchMark, batch.length);
          _due.removeRange(dueMark, _due.length);
          filledTo = hit.beat;
          break;
        }
        final voice = _nextVoice++;
        _live[voice] = (beat: hit.beat, end: at + hit.length, bus: hit.bus);
        batch.add(
          PlayVoice(
            voice,
            sample,
            at,
            gain: hit.gain,
            bus: hit.bus,
            offset: hit.offset,
            duration: hit.duration,
          ),
        );
      }
      final payload = hit.payload;
      if (payload != null) _due.add((at: at, beat: hit.beat, payload: payload));
    }
    _filledToBeat = filledTo;
    if (batch.isNotEmpty) backend.schedule(batch);
  }

  /// Applies a change to the transport or a track from a point just ahead of
  /// the clock: [change] gets that time and its beat. Voices that would start
  /// later are taken back and scheduled again, so the change is heard at once.
  void edit(void Function(double at, double beat) change) {
    if (!_running) return;
    final now = backend.now;
    final at = now + minLead;
    final beat = transport.beatAt(at);
    final from = beat - _slack;
    final cancelled = [
      for (final entry in _live.entries)
        if (entry.value.beat >= from) entry.key,
    ];
    cancelled.forEach(_live.remove);
    _due.removeWhere((due) => due.beat >= from);
    if (cancelled.isNotEmpty) {
      backend.schedule([for (final voice in cancelled) CancelVoice(voice)]);
    }
    // Whatever [change] does to what plays on the coming bars, the bar
    // lines already heard stay where they were.
    transport.remap(at: at);
    change(at, beat);
    _filledToBeat = math.min(_filledToBeat, from);
    _fill(now);
  }

  /// Holds the tempo at [bpm], a recorded song's own, whatever tempo the
  /// transport is given; null lets go. Heard at once while playing.
  void lockTempo(double? bpm) {
    if (_running) {
      edit((at, _) => transport.lockTempo(bpm, at: at));
    } else {
      transport.lockTempo(bpm, at: backend.now);
    }
  }

  /// Bars as long as [source] says, in seconds (see [Transport.followBars]);
  /// null lets go. Heard at once while playing.
  void followBars(double? Function(int bar)? source) {
    if (_running) {
      edit((at, _) => transport.followBars(source, at: at));
    } else {
      transport.followBars(source, at: backend.now);
    }
  }

  /// Fades out what has already started on the buses [onBus] accepts, from
  /// just ahead of the clock. [edit] only takes back what has not started;
  /// together they silence a bus at once.
  void fadeOut(bool Function(int bus) onBus, {double fade = 0.02}) {
    if (!_running) return;
    final at = backend.now + minLead;
    final batch = <VoiceEvent>[];
    for (final MapEntry(key: id, value: voice) in _live.entries.toList()) {
      if (!onBus(voice.bus) ||
          voice.end <= at + fade ||
          transport.timeOfBeat(voice.beat) >= at) {
        continue;
      }
      batch.add(StopVoice(id, at, fade: fade));
      _live[id] = (beat: voice.beat, end: at + fade, bus: voice.bus);
    }
    if (batch.isNotEmpty) backend.schedule(batch);
  }

  /// Payloads of the hits that have left the device by [time] on the
  /// backend's clock, oldest first.
  List<Object> takeDue(double time) {
    final heard = time - backend.outputLatency;
    var count = 0;
    while (count < _due.length && _due[count].at <= heard) {
      count++;
    }
    final taken = [for (final due in _due.take(count)) due.payload];
    _due.removeRange(0, count);
    return taken;
  }

  /// When the next payload will be heard, or null if none is waiting.
  double? get nextDueTime =>
      _due.isEmpty ? null : _due.first.at + backend.outputLatency;

  void _clear() {
    if (_live.isNotEmpty) {
      backend.schedule([for (final voice in _live.keys) CancelVoice(voice)]);
    }
    _live.clear();
    _due.clear();
  }
}
