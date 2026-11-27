import 'dart:async';
import 'dart:typed_data';

import '../backing_engine.dart';
import 'sequencer.dart';
import 'sequencer_driver.dart';
import 'stem_track.dart';

/// Today's pre-rendered backing stems on the shared sequencer.
///
/// It keeps the [BackingEngine] contract the transport provider already
/// speaks (bar commands in, queued / playing / stopped and bar numbers out),
/// so MIDI backing and the Song Map ride the click's transport wherever the
/// sequencer runs, including the platforms that had no backing engine.
class SequencerBackingEngine implements BackingEngine {
  SequencerBackingEngine(this._driver) {
    _heard = _driver.heard.listen(_onHeard);
  }

  final SequencerDriver _driver;
  final _states = StreamController<BackingState>.broadcast(sync: true);
  final _bars = StreamController<int>.broadcast(sync: true);
  late final StreamSubscription<Object> _heard;
  StemTrack? _track;

  // What has been heard, as opposed to what is scheduled ahead: commands
  // still waiting for their bar, and the launch that is sounding.
  final _pending = <BackingCommand>[];
  BackingCommand? _playing;

  // Commands belong to one transport run: its bars start again at 0.
  int _run = -1;

  // The bar that is sounding in that run, or -1 before its first one.
  int _lastBar = -1;

  Sequencer get _sequencer => _driver.sequencer;

  @override
  Stream<BackingState> get states => _states.stream;

  @override
  Stream<int> get bars => _bars.stream;

  /// The mixer's own rate, so a song keeps its top octave and bars join on
  /// the frame.
  // shortcut: a stem is held as floats, about 10 MB a minute at 44.1 kHz. Fine
  // for a song and a drum loop; a MIDI song of many tracks waits for the note
  // engine, which holds notes instead of whole songs.
  @override
  Future<int> engineSampleRate() async => _sequencer.backend.sampleRate;

  @override
  Future<void> load(BackingStems stems) async {
    var barSeconds = stems.ticksPerBar * stems.intervalMicros / 1e6;
    if (stems.sampleRate <= 0 ||
        !stems.renderBpm.isFinite ||
        stems.renderBpm <= 0 ||
        barSeconds * stems.sampleRate < 1) {
      throw ArgumentError('Invalid backing tempo or grid');
    }
    // The grid comes in whole microseconds a tick, so its bar is a hair off
    // the click's bar at most tempos. Bars placed at one length and read at
    // another slip by a frame every few bars; the click's length is used.
    final beats = (barSeconds * stems.renderBpm / 60).round();
    final clickBar = beats * 60 / stems.renderBpm;
    if ((barSeconds - clickBar).abs() < 1e-4) barSeconds = clickBar;
    final barStarts = stems.barStarts;
    if (barStarts != null) {
      var rising = barStarts.length >= 2 && barStarts.first.isFinite;
      for (var i = 1; rising && i < barStarts.length; i++) {
        rising = barStarts[i].isFinite && barStarts[i] > barStarts[i - 1];
      }
      if (!rising) throw ArgumentError('Invalid bar map');
    }
    await clear();
    final backend = _sequencer.backend;
    await backend.ensureReady();
    final samples = <int>[];
    try {
      for (final (index, stem) in stems.stems.indexed) {
        final pcm = Float32List(stem.length);
        for (var i = 0; i < stem.length; i++) {
          pcm[i] = stem[i] / 32768;
        }
        samples.add(
          await backend.loadPcm(
            pcm,
            sampleRate: stems.sampleRate,
            channels: stems.channels?[index] ?? 1,
          ),
        );
      }
    } on Object {
      // Nothing owns the stems that did load: free them, or every retry
      // leaves another copy of the song in memory.
      samples.forEach(backend.unload);
      rethrow;
    }
    final track = _track = StemTrack(
      samples: samples,
      barSeconds: barSeconds,
      renderBpm: stems.renderBpm,
      barStarts: barStarts,
    );
    _change(() => _sequencer.tracks.add(track));
    // A song at a tempo between two whole numbers cannot follow a click that
    // counts in whole BPM, so the click follows the song: the transport is
    // held at the song's tempo for as long as these stems are loaded.
    final bpm = stems.renderBpm;
    _sequencer.lockTempo((bpm - bpm.round()).abs() < 0.001 ? null : bpm);
    // A song with bars of its own lengths: each transport bar is as long as
    // the song bar on it, so the click stays on a band that wanders.
    if (barStarts != null) {
      final transport = _sequencer.transport;
      _sequencer.followBars((bar) => track.secondsOfBar(transport, bar));
    }
    _driver.poke();
  }

  @override
  Future<void> command(BackingCommand c) async {
    final track = _track;
    if (track == null) return;
    _syncRun(track);
    if (c.kind == BackingKind.cancel) {
      // fromBar carries the token of the launch to drop.
      final index = _pending.indexWhere((other) => other.token == c.fromBar);
      if (index < 0) return;
      final dropped = _pending.removeAt(index);
      _change(() => track.commands.remove(dropped));
      if (_begun(dropped.atBar)) _fadeOut(track);
      return;
    }
    if (c.atBar < 0 ||
        (c.kind == BackingKind.launch && (c.fromBar < 0 || c.bars <= 0))) {
      throw ArgumentError('Invalid backing bar range');
    }
    if (c.kind == BackingKind.stop && !_sequencer.running) {
      // The transport has already stopped and everything with it; what was
      // queued for its next start goes too.
      track.commands.clear();
      _pending.clear();
      _playing = null;
      _states.add(BackingState(c.token, BackingStateKind.stopped, c.atBar));
      return;
    }
    // The newest command wins from its bar on: an older one that was to take
    // over on that bar or later (the loop a mode switch queued behind the
    // pass that is playing) must not come back after it.
    bool replaced(BackingCommand other) =>
        other.token < c.token && other.atBar >= c.atBar;
    _pending.removeWhere(replaced);
    final index = _pending.indexWhere((other) => other.atBar > c.atBar);
    _pending.insert(index < 0 ? _pending.length : index, c);
    _states.add(BackingState(c.token, BackingStateKind.queued, c.atBar));
    _change(() {
      track.commands.removeWhere(replaced);
      track.add(c);
    });
    // A stop on a bar the mixer already has cuts it. A launch there lets the
    // bar end and comes in on the next bar line.
    if (c.kind == BackingKind.stop && _begun(c.atBar)) _fadeOut(track);
    // Its bar has been heard, so it takes effect now.
    if (c.atBar <= _lastBar) _promote(_lastBar);
  }

  // Whether the mixer already has [bar]: its voices can no longer be taken
  // back. That is earlier than the bar being heard, by the output latency.
  bool _begun(int bar) =>
      _sequencer.running &&
      _sequencer.transport.timeOfBar(bar) <
          _sequencer.backend.now + Sequencer.minLead;

  @override
  void setGain(int stem, double gain) {
    final track = _track;
    if (track == null || stem < 0 || stem >= track.samples.length) {
      throw ArgumentError.value(stem, 'stem');
    }
    if (!gain.isFinite) throw ArgumentError.value(gain, 'gain');
    _sequencer.backend.setBusGain(stem + 1, gain);
  }

  @override
  Future<void> clear() async {
    final track = _track;
    if (track == null) return;
    _track = null;
    _pending.clear();
    _playing = null;
    _change(() => _sequencer.tracks.remove(track));
    _fadeOut(track);
    _sequencer.lockTempo(null);
    if (track.barStarts != null) _sequencer.followBars(null);
    track.samples.forEach(_sequencer.backend.unload);
  }

  @override
  Future<void> dispose() async {
    await clear();
    unawaited(_heard.cancel());
    await _states.close();
    await _bars.close();
  }

  // A stop of the transport ends its run: bars start again at 0, so what was
  // queued or sounding in the old run must not act in the next one. Commands
  // sent while the transport is stopped are for the run that starts next.
  void _syncRun(StemTrack track) {
    final run = _sequencer.transport.runs + (_sequencer.running ? 0 : 1);
    track.run = run;
    if (run == _run) return;
    _run = run;
    // The owner is told, or it shows a pad playing over silence when the
    // transport was restarted without a stop (a phase reset).
    final ended = [?_playing, ..._pending];
    final bar = _lastBar < 0 ? 0 : _lastBar;
    _lastBar = -1;
    track.commands.clear();
    _pending.clear();
    _playing = null;
    for (final c in ended) {
      _states.add(BackingState(c.token, BackingStateKind.stopped, bar));
    }
  }

  void _onHeard(Object payload) {
    if (payload is! BackingBar || !identical(payload.track, _track)) return;
    _syncRun(payload.track);
    _lastBar = payload.bar;
    _promote(payload.bar);
    _bars.add(payload.bar);
  }

  // Commands whose bar has come take effect: a launch plays, a stop stops.
  void _promote(int bar) {
    while (_pending.isNotEmpty && _pending.first.atBar <= bar) {
      final c = _pending.removeAt(0);
      _finish(c.atBar);
      final launch = c.kind == BackingKind.launch;
      _playing = launch ? c : null;
      _states.add(
        BackingState(
          c.token,
          launch ? BackingStateKind.playing : BackingStateKind.stopped,
          c.atBar,
        ),
      );
    }
    _finish(bar);
  }

  // A run that does not loop ends by itself at its last bar.
  void _finish(int bar) {
    final playing = _playing;
    if (playing == null || playing.loop || bar < playing.atBar + playing.bars) {
      return;
    }
    _playing = null;
    _states.add(
      BackingState(
        playing.token,
        BackingStateKind.stopped,
        playing.atBar + playing.bars,
      ),
    );
  }

  // shortcut: the stems own every bus from 1 up; give them a bus range when
  // another track needs a bus of its own.
  void _fadeOut(StemTrack track) =>
      _sequencer.fadeOut((bus) => bus >= 1 && bus <= track.samples.length);

  // While playing, a change goes through the sequencer so that bars already
  // scheduled ahead are taken back and placed again.
  void _change(void Function() change) {
    if (!_sequencer.running) return change();
    _sequencer.edit((_, _) => change());
    _driver.poke();
  }
}
