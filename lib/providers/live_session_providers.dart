import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/live_session.dart';
import '../models/live_transport.dart';
import '../models/metronome_state.dart';
import '../models/user_error.dart';
import '../services/audio/engine/latency_calibration.dart';
import '../services/server_clock.dart';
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
  Timer? _heartbeat;
  Future<void> _updates = Future.value();
  bool _starting = false;
  bool _ending = false;
  bool _hasSetlist = false;
  bool _songDirty = false;
  late ServerClock _clock;
  bool _clockHeld = false;
  int _offset = 0;
  int _latency = 0;
  int _lastBarWallMs = 0;
  bool _awaitingFirstBar = false;
  EventLink? _eventLink;
  String? _bandId;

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
      _clock = ref.read(serverClockProvider);
      _clock.addListener(_onClock);
      _clockHeld = true;
      _offset = await _clock.offsetMs();
      final prefs = await SharedPreferences.getInstance();
      _latency = LatencyCalibration(prefs: prefs).userOffsetMs;
      _lastBarWallMs = _clock.serverNow(0);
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
        if (state != id || _ending) return;
        _updates = _updates.then((_) => repository.heartbeat(id)).catchError((
          Object error,
        ) {
          debugPrint('Unable to send live heartbeat: $error');
        });
      });
      _backingSub = ref.listen(backingTransportProvider, (previous, next) {
        // The new song's spans land after its backing loads.
        if (_songDirty && previous?.spans != next.spans) {
          _songDirty = false;
          _publishSong(_transport());
        }
        var reanchor = false;
        if (previous?.songBar != next.songBar) {
          _lastBarWallMs = _clock.serverNow(0);
          // Followers extrapolate +1 bar per bar; anything else (the first
          // tick after play, a loop wrap, a pad jump) needs a fresh anchor.
          reanchor =
              ref.read(metronomeProvider).isPlaying &&
              (_awaitingFirstBar ||
                  next.songBar != (previous?.songBar ?? 0) + 1);
          if (reanchor) _awaitingFirstBar = false;
        }
        if (reanchor ||
            previous?.playingId != next.playingId ||
            previous?.queuedId != next.queuedId) {
          _publish();
        }
      });
      _metronomeSub = ref.listen(metronomeProvider, (previous, next) {
        if (previous?.activeSong?.id != next.activeSong?.id ||
            previous?.currentSetlistIndex != next.currentSetlistIndex) {
          if (next.activeSong != null) {
            _songDirty = true;
            // Next/previous keeps the click running: re-anchor on the new
            // song's first bar instead of telling followers it stopped.
            _lastBarWallMs = _clock.serverNow(0);
            _awaitingFirstBar = next.isPlaying;
            _publishSong(_transport());
          }
          return;
        }
        if (previous?.isPlaying != true && next.isPlaying) {
          // Until the first bar ticks, the play moment is the best anchor.
          _lastBarWallMs = _clock.serverNow(0);
          _awaitingFirstBar = true;
        }
        if (previous?.isPlaying != next.isPlaying ||
            previous?.bpm != next.bpm ||
            previous?.beatsPerMeasure != next.beatsPerMeasure) {
          _publish();
        }
      });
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

  LiveTransport _transport() {
    final backing = ref.read(backingTransportProvider);
    final metronome = ref.read(metronomeProvider);
    return LiveTransport(
      playing: metronome.isPlaying,
      bpm: metronome.bpm.toDouble(),
      beatsPerBar: metronome.beatsPerMeasure,
      anchorBar: backing.songBar,
      anchorServerMs: _lastBarWallMs + _offset - _latency,
      playingId: backing.playingId,
      queuedId: backing.queuedId,
      queuedAtBar: backing.queuedAtBar,
    );
  }

  void _publish() {
    final id = state;
    if (id == null || _ending) return;
    final transport = _transport();
    final repository = ref.read(liveSessionRepositoryProvider);
    _updates = _updates.then((_) => repository.updateTransport(id, transport));
    _updates = _updates.catchError((Object error) {
      debugPrint('Unable to publish live transport: $error');
    });
  }

  void _publishSong(LiveTransport transport) {
    final id = state;
    final metronome = ref.read(metronomeProvider);
    final song = metronome.activeSong;
    if (id == null || _ending || song == null) return;
    final snapshot = liveSongFrom(
      song,
      metronome,
      ref.read(backingTransportProvider).spans,
    );
    final index = _hasSetlist ? metronome.currentSetlistIndex : null;
    final repository = ref.read(liveSessionRepositoryProvider);
    // A jam started outside a band that then loads band music becomes the
    // band's session: tag it once so band mates see it in "Live now".
    final band = song.bandId ?? metronome.sourceBandId;
    if (_bandId == null && band != null && band.isNotEmpty) {
      _bandId = band;
      _updates = _updates.then((_) => repository.setBand(id, band));
    }
    _updates = _updates.then(
      (_) => repository.changeSong(
        id,
        song: snapshot,
        index: index,
        transport: transport,
      ),
    );
    _updates = _updates.catchError((Object error) {
      debugPrint('Unable to publish live song: $error');
    });
  }

  /// The host's part in a jam, shown first on everyone's roster.
  Future<void> setRole(String role) async {
    final id = state;
    if (id == null || _ending) return;
    final repository = ref.read(liveSessionRepositoryProvider);
    _updates = _updates.then((_) => repository.setHostRole(id, role));
    _updates = _updates.catchError((Object error) {
      debugPrint('Unable to publish host role: $error');
    });
    await _updates;
  }

  Future<void> end() async {
    final id = state;
    if (id == null || _ending) return;
    _ending = true;
    try {
      await _updates;
      await ref.read(liveSessionRepositoryProvider).end(id);
      final event = _eventLink;
      if (event != null) {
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
        _eventLink = null;
      }
      _cancelListeners();
      state = null;
    } finally {
      _ending = false;
    }
  }

  void _cancelListeners() {
    _heartbeat?.cancel();
    _heartbeat = null;
    _backingSub?.close();
    _metronomeSub?.close();
    _backingSub = null;
    _metronomeSub = null;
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
