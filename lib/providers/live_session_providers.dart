import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show FirebaseException;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/live_session.dart';
import '../models/live_transport.dart';
import '../models/metronome_state.dart';
import '../models/user_error.dart';
import '../repositories/firestore_timeout.dart';
import '../services/audio/engine/latency_calibration.dart';
import '../services/server_clock.dart';
import '../utils/live_clock.dart';
import '../utils/snackbar.dart';
import '../utils/user_message.dart';
import 'auth/auth_provider.dart';
import 'data/backing_transport_provider.dart';
import 'data/data_providers.dart';
import 'data/metronome_provider.dart';

final serverClockProvider = Provider<ServerClock>((ref) {
  final clock = ServerClock();
  ref.onDispose(clock.dispose);
  return clock;
});

final liveHostControllerProvider =
    NotifierProvider<LiveHostController, String?>(LiveHostController.new);

typedef EventLink = ({String? bandId, String? ownerUid, String setlistId});

class LiveHostController extends Notifier<String?> {
  ProviderSubscription<BackingTransportState>? _backingSub;
  ProviderSubscription<MetronomeState>? _metronomeSub;
  void Function()? _stopAuth;
  Timer? _heartbeat;
  bool _beating = false;
  bool _starting = false;
  bool _ending = false;
  bool _hasSetlist = false;
  bool _songDirty = false;
  late ServerClock _clock;
  bool _clockHeld = false;
  int _offset = 0;
  int _latency = 0;
  EventLink? _eventLink;
  String? _bandId;

  /// The beat of the running click as followers get it; null while stopped.
  LiveTransport? _beat;
  late LiveBeat _click;

  /// The beat was started and its first tick has not been heard yet.
  bool _awaitingTick = false;
  bool _awaitingFirstBar = false;

  // How late the ticks come, against [_beat]. A report is only ever late, so
  // the least of several is the closest.
  int _ticks = 0;
  double _leastLate = double.infinity;

  // What followers do not have yet. One write at a time: without a network the
  // newest state waits here, and not a queue of old ones.
  bool _newSong = false;
  bool _newTransport = false;
  bool _writing = false;

  /// Counts the sessions: a write of an earlier one that still waits must not
  /// hold up the next.
  int _session = 0;

  /// How far ahead a change is announced, so that followers have it in time.
  // shortcut: a fixed time; measure the way to the followers if half a second
  // is often too short.
  static const _changeLeadMs = 500;

  /// Main beats that are compared before the published beat is corrected.
  static const _ticksCompared = 8;
  static const _smallestCorrectionMs = 5;

  /// How long End waits for the server before it goes on without it.
  static const _endDeadline = Duration(seconds: 5);

  @override
  String? build() {
    ref.onDispose(_cancelListeners);
    return null;
  }

  Future<String> start(
    LiveSong song, {
    LiveSetlist? setlist,
    EventLink? event,
    String? bandId,
  }) async {
    if (_starting || _ending || state != null) {
      throw UserStateError('A live session is already active');
    }
    _starting = true;
    try {
      final uid = ref.read(firebaseAuthProvider).currentUser?.uid;
      if (uid == null) throw UserStateError('Sign in to host a live session');
      final repository = ref.read(liveSessionRepositoryProvider);
      final notifier = ref.read(metronomeProvider.notifier);
      _clock = ref.read(serverClockProvider);
      _clock.addListener(_onClock);
      _clockHeld = true;
      _offset = await _clock.offsetMs();
      final prefs = await SharedPreferences.getInstance();
      _latency = LatencyCalibration(prefs: prefs).userOffsetMs;
      _click = LiveBeat(nowMs: () => _now, play: notifier.shareBeat);
      _beat = null;
      if (ref.read(metronomeProvider).isPlaying) _beatStarted();
      final initial = _transport();
      final id = await repository.create(
        hostUid: uid,
        song: song,
        transport: initial,
        setlist: setlist,
        hostName: ref.read(appUserProvider).value?.displayName ?? '',
        bandId: bandId,
      );
      // Personal setlists don't store ownerUid: the host owns them.
      final link = event == null
          ? null
          : (
              bandId: event.bandId,
              ownerUid: event.bandId == null ? event.ownerUid ?? uid : null,
              setlistId: event.setlistId,
            );
      _eventLink = link;
      _bandId = bandId ?? event?.bandId;
      if (link != null) {
        // Not awaited: the session works without the event's Join live link.
        unawaited(() async {
          try {
            await ref
                .read(eventShareServiceProvider)
                .setEventLive(
                  bandId: link.bandId,
                  ownerUid: link.ownerUid,
                  setlistId: link.setlistId,
                  sessionId: id,
                );
          } catch (error) {
            debugPrint('Unable to publish live event: $error');
          }
        }());
      }
      _hasSetlist = setlist != null;
      _songDirty = false;
      state = id;
      // Without it a host whose app dies stays "live" for followers until
      // the session expires a day later.
      _heartbeat = Timer.periodic(LiveSession.heartbeatInterval, (_) {
        if (state == id && !_ending) unawaited(_sendHeartbeat(id));
      });
      // Whoever signs in next does not host this session.
      _stopAuth = ref.listen(authStateProvider, (_, _) {
        if (ref.read(firebaseAuthProvider).currentUser?.uid != uid) _leave();
      }).close;
      _backingSub = ref.listen(backingTransportProvider, _onBacking);
      _metronomeSub = ref.listen(metronomeProvider, _onMetronome);
      // What changed while the session was being created.
      final metronome = ref.read(metronomeProvider);
      if (metronome.isPlaying != (_beat != null)) {
        metronome.isPlaying ? _beatStarted() : _beatStopped();
      } else if (_beat != null) {
        _beatChanged(metronome, newSong: false);
      }
      final current = _transport();
      if (initial.playing != current.playing ||
          initial.bpm != current.bpm ||
          initial.beatsPerBar != current.beatsPerBar ||
          initial.playingId != current.playingId ||
          initial.queuedId != current.queuedId) {
        _publish();
      }
      return id;
    } finally {
      _starting = false;
      if (ref.mounted && state == null) _releaseClock();
    }
  }

  /// What is published from now on uses the newest offset; a failed
  /// measurement keeps the last one.
  void _onClock() => _offset = _clock.offset ?? _offset;

  void _releaseClock() {
    if (_clockHeld) _clock.removeListener(_onClock);
    _clockHeld = false;
  }

  /// The session's time.
  int get _now => _clock.serverNow(_offset) - _latency;

  void _onMetronome(MetronomeState? previous, MetronomeState next) {
    final newSong =
        previous?.activeSong?.id != next.activeSong?.id ||
        previous?.currentSetlistIndex != next.currentSetlistIndex;
    final changed =
        previous?.isPlaying != next.isPlaying ||
        previous?.bpm != next.bpm ||
        previous?.exactBpm != next.exactBpm ||
        previous?.beatsPerMeasure != next.beatsPerMeasure;
    if (!next.isPlaying) {
      if (_beat != null) _beatStopped();
    } else if (_beat == null) {
      _beatStarted();
    } else if (changed || (newSong && next.activeSong != null)) {
      _beatChanged(next, newSong: newSong && next.activeSong != null);
    } else if (next.currentBeat >= 0 &&
        (previous?.currentBeat != next.currentBeat ||
            previous?.completedBars != next.completedBars)) {
      _onTick(next);
    }
    if (previous?.regularBeats != next.regularBeats) _compareAnew();
    if (newSong) {
      if (next.activeSong != null) {
        _songDirty = true;
        _publishSong();
      }
    } else if (changed) {
      _publish();
    }
  }

  void _onBacking(BackingTransportState? previous, BackingTransportState next) {
    // The new song's spans land after its backing loads.
    if (_songDirty && previous?.spans != next.spans) {
      _songDirty = false;
      _publishSong();
    }
    final padStarted =
        next.playingId != null && previous?.playingId != next.playingId;
    var jumped = false;
    if (previous?.songBar != next.songBar || padStarted) {
      if (_beat != null) {
        _countFrom(next.songBar);
        // Followers count on by themselves; anything else (the first bar
        // after play, a loop wrap, a pad jump) has to be told.
        jumped =
            _awaitingFirstBar || next.songBar != (previous?.songBar ?? 0) + 1;
        _awaitingFirstBar = false;
      }
    }
    if (jumped ||
        previous?.playingId != next.playingId ||
        previous?.queuedId != next.queuedId) {
      _publish();
    }
  }

  void _beatStarted() {
    final backing = ref.read(backingTransportProvider);
    final metronome = ref.read(metronomeProvider);
    _click.stop();
    // Until the first tick is heard, this moment is the best guess.
    _awaitingTick = true;
    _awaitingFirstBar = true;
    _beat = LiveTransport(
      playing: true,
      bpm: metronome.exactBpm ?? metronome.bpm.toDouble(),
      beatsPerBar: metronome.beatsPerMeasure,
      anchorBar: backing.playingId == null && backing.queuedId == null
          ? 0
          : backing.songBar,
      anchorServerMs: _now,
    );
  }

  void _beatStopped() {
    _click.stop();
    _beat = null;
    _awaitingTick = false;
    _awaitingFirstBar = false;
  }

  /// Tempo, bar or song changed while the click runs: all change on the next
  /// bar line that followers can still hear of.
  void _beatChanged(MetronomeState next, {required bool newSong}) {
    final bpm = next.exactBpm ?? next.bpm.toDouble();
    final beats = next.beatsPerMeasure;
    final beat = _beat!;
    if (!newSong && bpm == beat.bpm && beats == beat.beatsPerBar) return;
    _compareAnew();
    LiveTransport changed(int bar, int serverMs, {LiveTransport? before}) =>
        LiveTransport(
          playing: true,
          bpm: bpm,
          beatsPerBar: beats,
          anchorBar: bar,
          anchorServerMs: serverMs,
          before: before,
        );
    if (_awaitingTick) {
      // Not taken over yet: the click changes by itself.
      _beat = changed(newSong ? 0 : beat.anchorBar, _now);
      return;
    }
    final backing = ref.read(backingTransportProvider);
    final sounding = beat.at(_now);
    if ((bpm != sounding.bpm || beats != sounding.beatsPerBar) &&
        (backing.rendering ||
            backing.playingId != null ||
            backing.queuedId != null)) {
      // The backing stops and is made anew for the tempo: a pad that waits for
      // its bar would be lost if the click changed later than that.
      final parts = next.regularBeats;
      final oldPart = sounding.barMs / sounding.beatsPerBar / parts;
      final part = (_now - sounding.anchorServerMs) ~/ oldPart + 1;
      final perBar = sounding.beatsPerBar * parts;
      final place = part % perBar;
      final gone = place >= beats * parts;
      _beat = changed(
        newSong ? 0 : sounding.anchorBar + part ~/ perBar + (gone ? 1 : 0),
        (sounding.anchorServerMs +
                part * oldPart -
                (gone ? 0 : place) * 60000 / bpm / parts)
            .round(),
      );
      _click.follow(_beat!);
      return;
    }
    final lead = _now + _changeLeadMs;
    final base = beat.at(lead);
    final bars = ((lead - base.anchorServerMs) / base.barMs - 1e-6).ceil();
    final at = (base.anchorServerMs + bars * base.barMs).round();
    _beat = changed(
      newSong
          ? 0
          // A change on top of one that is still to come keeps its bar.
          : at == beat.anchorServerMs
          ? beat.anchorBar
          : base.anchorBar + bars,
      at,
      before: base.anchoredAt(
        bar: base.anchorBar,
        serverMs: base.anchorServerMs,
      ),
    );
    // The same beat goes on by itself; only its bars are counted anew.
    if (beat.before != null || bpm != base.bpm || beats != base.beatsPerBar) {
      _click.follow(_beat!);
    }
  }

  void _onTick(MetronomeState metronome) {
    final beat = _beat!;
    final now = _now;
    final partMs = beat.barMs / beat.beatsPerBar / metronome.regularBeats;
    if (_awaitingTick) {
      _awaitingTick = false;
      final at = (now - metronome.currentBeat * partMs).round();
      _click.adopt(
        beat.anchoredAt(bar: beat.anchorBar, serverMs: at),
        bar: metronome.completedBars,
      );
      final bar = _hasPad ? beat.anchorBar : metronome.completedBars;
      _beat = beat.anchoredAt(bar: bar, serverMs: at);
      _publish();
      return;
    }
    // An announced change is still to come.
    if (now < beat.anchorServerMs) return;
    if (metronome.currentBeat % metronome.regularBeats != 0) return;
    final expected = beat.anchorServerMs + metronome.currentBeat * partMs;
    final late =
        (now - expected + beat.barMs / 2) % beat.barMs - beat.barMs / 2;
    if (late < _leastLate) _leastLate = late;
    if (++_ticks < _ticksCompared) return;
    final correction = _leastLate.round();
    _compareAnew();
    // The sound clock drifts, and sound can stand still for a moment.
    if (correction.abs() < _smallestCorrectionMs) return;
    _beat = beat.anchoredAt(
      bar: beat.anchorBar,
      serverMs: beat.anchorServerMs + correction,
    );
    _publish();
  }

  void _compareAnew() {
    _ticks = 0;
    _leastLate = double.infinity;
  }

  bool get _hasPad {
    final backing = ref.read(backingTransportProvider);
    return backing.playingId != null || backing.queuedId != null;
  }

  /// The bar line nearest to now is bar [songBar] of the song.
  void _countFrom(int songBar) {
    final beat = _beat!;
    final now = _now;
    final sounding = beat.at(now);
    final bars = ((now - sounding.anchorServerMs) / sounding.barMs).round();
    final here = sounding.anchoredAt(
      bar: songBar,
      serverMs: (sounding.anchorServerMs + bars * sounding.barMs).round(),
    );
    _beat = identical(sounding, beat)
        ? here
        : LiveTransport(
            playing: true,
            bpm: beat.bpm,
            beatsPerBar: beat.beatsPerBar,
            anchorBar: beat.anchorBar,
            anchorServerMs: beat.anchorServerMs,
            before: here,
          );
  }

  LiveTransport _transport() {
    final backing = ref.read(backingTransportProvider);
    final beat = _beat;
    if (beat != null) return _withPads(beat, backing);
    final metronome = ref.read(metronomeProvider);
    return LiveTransport(
      playing: false,
      bpm: metronome.exactBpm ?? metronome.bpm.toDouble(),
      beatsPerBar: metronome.beatsPerMeasure,
      anchorBar: backing.songBar,
      anchorServerMs: _now,
      playingId: backing.playingId,
      queuedId: backing.queuedId,
      queuedAtBar: backing.queuedAtBar,
    );
  }

  LiveTransport _withPads(LiveTransport t, BackingTransportState backing) =>
      LiveTransport(
        playing: true,
        bpm: t.bpm,
        beatsPerBar: t.beatsPerBar,
        anchorBar: t.anchorBar,
        anchorServerMs: t.anchorServerMs,
        playingId: backing.playingId,
        queuedId: backing.queuedId,
        // The pads count the bars of the click, followers those of the song.
        queuedAtBar: switch (backing.queuedAtBar) {
          final at? => t.anchorBar + at - _click.barAt(t.anchorServerMs),
          null => null,
        },
        before: switch (t.before) {
          final before? => _withPads(before, backing),
          null => null,
        },
      );

  void _publish() {
    _newTransport = true;
    scheduleMicrotask(_flush);
  }

  void _publishSong() {
    final id = state;
    final metronome = ref.read(metronomeProvider);
    final song = metronome.activeSong;
    if (id == null || _ending || song == null) return;
    // A jam started outside a band that then loads band music becomes the
    // band's session: tag it once so band mates see it in "Live now".
    final band = song.bandId ?? metronome.sourceBandId;
    if (_bandId == null && band != null && band.isNotEmpty) {
      _bandId = band;
      unawaited(
        ref.read(liveSessionRepositoryProvider).setBand(id, band).catchError((
          Object error,
        ) {
          debugPrint('Unable to publish live band: $error');
        }),
      );
    }
    _newSong = true;
    _publish();
  }

  Future<void> _flush() async {
    if (_writing || !ref.mounted) return;
    final session = _session;
    _writing = true;
    try {
      while (session == _session && (_newSong || _newTransport)) {
        final id = state;
        if (id == null || _ending) return;
        final metronome = ref.read(metronomeProvider);
        final song = _newSong ? metronome.activeSong : null;
        final repository = ref.read(liveSessionRepositoryProvider);
        _newSong = false;
        _newTransport = false;
        await _answered(
          song == null
              ? repository.updateTransport(id, _transport())
              : repository.changeSong(
                  id,
                  song: liveSongFrom(
                    song,
                    metronome,
                    ref.read(backingTransportProvider).spans,
                  ),
                  index: _hasSetlist ? metronome.currentSetlistIndex : null,
                  transport: _transport(),
                ),
        );
        if (!ref.mounted) return;
      }
    } finally {
      if (session == _session) _writing = false;
    }
  }

  Future<void> _sendHeartbeat(String id) async {
    if (_beating) return;
    final session = _session;
    _beating = true;
    await _answered(ref.read(liveSessionRepositoryProvider).heartbeat(id));
    if (session == _session) _beating = false;
  }

  /// Waits until the server has taken or refused [write], however long that
  /// is: Firestore keeps it, and a second one would only wait behind it.
  static Future<void> _answered(Future<void> write) async {
    try {
      await write;
    } on WriteStillWaiting catch (waiting) {
      return _answered(waiting.write);
    } catch (error) {
      debugPrint('Unable to publish live session: $error');
    }
  }

  /// The host's part in a jam, shown first on everyone's roster.
  Future<void> setRole(String role) async {
    final id = state;
    if (id == null || _ending) return;
    try {
      await ref.read(liveSessionRepositoryProvider).setHostRole(id, role);
    } catch (error) {
      debugPrint('Unable to publish host role: $error');
    }
  }

  /// Ends the session, or says why it could not.
  Future<void> end() async {
    final id = state;
    if (id == null || _ending) return;
    _ending = true;
    try {
      final ack = await awaitServerAck(
        ref.read(liveSessionRepositoryProvider).end(id),
        deadline: _endDeadline,
      );
      if (ack == WriteAck.queued) {
        showGlobalSnackBar(
          "You're offline. The others see the end when you're back online.",
        );
      }
    } catch (error, stack) {
      // A session that is gone has ended.
      if (error is! FirebaseException || error.code != 'not-found') {
        showGlobalSnackBar(
          userMessage(
            error,
            what: 'Could not end the live session.',
            stackTrace: stack,
          ),
          error: true,
        );
        _publish();
        return;
      }
    } finally {
      _ending = false;
    }
    if (!ref.mounted || state != id) return;
    final event = _eventLink;
    _leave();
    if (event == null) return;
    try {
      await ref
          .read(eventShareServiceProvider)
          .setEventLive(
            bandId: event.bandId,
            ownerUid: event.ownerUid,
            setlistId: event.setlistId,
            sessionId: null,
            endedSessionId: id,
          );
    } catch (error) {
      debugPrint('Unable to clear live event: $error');
    }
  }

  /// This device no longer hosts; its click goes on by itself.
  void _leave() {
    _cancelListeners();
    _eventLink = null;
    _session++;
    _newSong = _newTransport = _writing = _beating = false;
    _beatStopped();
    ref.read(metronomeProvider.notifier).shareBeat(null);
    state = null;
  }

  void _cancelListeners() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _backingSub?.close();
    _metronomeSub?.close();
    _stopAuth?.call();
    _backingSub = null;
    _metronomeSub = null;
    _stopAuth = null;
    if (_beat != null) _click.stop();
    _releaseClock();
  }
}

/// How often the "Live now" card asks again while it is on screen.
const liveNowRefresh = Duration(minutes: 1);

/// Live sessions on the user's band events that someone else hosts, for the
/// "Live now" card. Re-asks every [liveNowRefresh] while watched; empty when
/// signed out or when the server cannot be reached.
final myLiveSessionsProvider =
    FutureProvider.autoDispose<List<BandLiveSession>>((ref) async {
      final user = ref.watch(authStateProvider).value;
      if (user == null) return const [];
      final timer = Timer(liveNowRefresh, ref.invalidateSelf);
      ref.onDispose(timer.cancel);
      try {
        final sessions = await ref
            .read(eventShareServiceProvider)
            .myLiveSessions();
        return [
          for (final session in sessions)
            if (!session.isHost) session,
        ];
      } catch (error) {
        debugPrint('Unable to load live sessions: $error');
        return const [];
      }
    });

/// Followers who picked a part in a jam, as stored; see [sortedRoster] and
/// [LivePlayer.gone] for what the roster shows.
final livePlayersProvider = StreamProvider.autoDispose
    .family<List<LivePlayer>, String>(
      (ref, id) => ref.watch(liveSessionRepositoryProvider).watchPlayers(id),
    );
