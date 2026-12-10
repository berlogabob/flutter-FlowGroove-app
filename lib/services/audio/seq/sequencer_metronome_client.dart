import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback, debugPrint;

import '../../../models/beat_mode.dart';
import '../../../providers/metronome_runtime_providers.dart'
    show
        MetronomeHapticsClient,
        MetronomePlaybackClient,
        MetronomePlaybackConfig,
        MetronomePlaybackTick,
        MetronomePlaybackTickCallback;
import '../engine/pcm_click_renderer.dart';
import 'click_track.dart';
import 'sequencer.dart';
import 'sequencer_driver.dart';

/// The metronome on the shared sequencer.
///
/// The click is a track of samples, the tempo belongs to the transport, and
/// the beat display and haptics follow what has been heard. A tempo, pattern
/// or sound change is applied a few tens of milliseconds ahead of the clock
/// without restarting the bar.
class SequencerMetronomeClient implements MetronomePlaybackClient {
  SequencerMetronomeClient(this._driver, {this.haptics});

  final SequencerDriver _driver;
  final MetronomeHapticsClient? haptics;

  static const _sampleRate = 44100;
  final _renderer = PcmClickRenderer(sampleRate: _sampleRate);

  // One sample per (wave, pitch, volume): the renderer clips a loud click, so
  // the volume is part of the waveform and cannot be a voice gain.
  final _samples = <String, int>{};
  Future<void>? _loading;

  ClickTrack? _click;
  MetronomePlaybackConfig? _config;
  MetronomePlaybackConfig? _wanted;
  Future<void>? _applying;
  MetronomePlaybackTickCallback? _onTick;
  StreamSubscription<Object>? _heard;

  // Bumped by start and stop, so work that awaited across one of them stops.
  int _session = 0;
  bool _disposed = false;
  double _lastHaptic = double.negativeInfinity;

  Sequencer get _sequencer => _driver.sequencer;

  /// [initialTick] is not used: the provider always starts on a downbeat.
  @override
  Future<void> start(
    MetronomePlaybackConfig config, {
    required MetronomePlaybackTickCallback onTick,
    VoidCallback? onStopped,
    int initialTick = -1,
  }) async {
    final session = ++_session;
    // A change that arrives while this start is still loading must survive.
    _wanted = config;
    try {
      await _sequencer.backend.ensureReady();
      await _load(config);
    } on Object catch (error) {
      // Tell the owner, or it shows a playing metronome that makes no sound.
      debugPrint('[SequencerMetronomeClient] start failed: $error');
      if (session == _session) {
        await stop();
        onStopped?.call();
      }
      return;
    }
    if (session != _session) return;
    _config = config;
    _onTick = onTick;
    _lastHaptic = double.negativeInfinity;
    _sequencer.tracks.remove(_click);
    _sequencer.tracks.add(_click = ClickTrack(config, _sampleFor));
    unawaited(_heard?.cancel());
    _heard = _driver.heard.listen(_onHeard);
    _sequencer.start(bpm: config.bpm.toDouble(), beatsPerBar: _beats(config));
    _driver.start();
    final wanted = _wanted;
    if (wanted != null && !identical(wanted, config)) unawaited(update(wanted));
  }

  @override
  Future<void> update(MetronomePlaybackConfig config) {
    _wanted = config;
    return _applying ??= _apply().whenComplete(() => _applying = null);
  }

  // Changes can arrive faster than samples load (a slider being dragged);
  // whatever is newest when a load finishes is applied next.
  Future<void> _apply() async {
    while (true) {
      final next = _wanted;
      final current = _config;
      final click = _click;
      if (next == null || identical(next, current)) return;
      // Not playing: [_wanted] keeps it for a start that is still loading.
      if (current == null || click == null || !_sequencer.running) return;
      final session = _session;
      await _load(next);
      if (session != _session) return;
      // A phase reset got in first: start over from what is true now.
      if (!identical(_config, current)) continue;
      _sequencer.edit((at, beat) {
        if (next.bpm != current.bpm) {
          _sequencer.transport.setTempo(next.bpm.toDouble(), at: at);
        }
        if (_beats(next) != _beats(current)) {
          _sequencer.transport.setBeatsPerBar(_beats(next), fromBeat: beat);
        }
        click.config = next;
      });
      _config = next;
      _driver.poke();
      _unloadUnused(click);
    }
  }

  /// The bar starts over from its downbeat; a count-in is not played again.
  @override
  Future<void> resetPhase(MetronomePlaybackConfig config) async {
    final click = _click;
    _wanted = config;
    if (click == null || !_sequencer.running) return;
    final session = _session;
    try {
      await _load(config);
    } on Object catch (error) {
      debugPrint('[SequencerMetronomeClient] phase reset failed: $error');
      return;
    }
    if (session != _session) return;
    _config = config;
    click
      ..config = config
      ..countIn = false;
    // Bars go on counting, as the bar count the app keeps does: the new
    // downbeat begins the bar after the one being heard. Starting at 0 again
    // would queue the next pad as many bars ahead as have been played.
    final transport = _sequencer.transport;
    final heard = _driver.now - _sequencer.backend.outputLatency;
    final next = transport.barOfBeat(transport.beatAt(heard)) + 1;
    _sequencer
      ..stop()
      ..start(
        bpm: config.bpm.toDouble(),
        beatsPerBar: _beats(config),
        firstBar: next < 0 ? 0 : next,
      );
    _driver.poke();
  }

  @override
  Future<void> stop() async {
    _session++;
    _driver.stop();
    _sequencer
      ..stop()
      ..tracks.remove(_click);
    _click = null;
    _onTick = null;
    unawaited(_heard?.cancel());
    _heard = null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    _samples.values.forEach(_sequencer.backend.unload);
    _samples.clear();
  }

  void _onHeard(Object payload) {
    final onTick = _onTick;
    final config = _config;
    if (payload is! MetronomePlaybackTick || onTick == null || config == null) {
      return;
    }
    _vibrate(config, payload);
    onTick(payload);
  }

  // Same rule as the other click clients: a light tick on subdivisions, and
  // on main beats a strength that follows the beat mode.
  void _vibrate(MetronomePlaybackConfig config, MetronomePlaybackTick tick) {
    final client = haptics;
    if (client == null || !config.hapticsEnabled || !tick.shouldPlay) return;
    // After a stall several ticks are reported at once; one buzz is enough.
    final now = _driver.now;
    if (now - _lastHaptic < 0.02) return;
    _lastHaptic = now;
    if (tick.subdivisionIndex > 0) return client.tick();
    final modes = config.beatModes;
    final mode =
        tick.beatIndex < modes.length &&
            tick.subdivisionIndex < modes[tick.beatIndex].length
        ? modes[tick.beatIndex][tick.subdivisionIndex]
        : BeatMode.normal;
    switch (mode) {
      case BeatMode.accent:
        client.heavyClick();
      case BeatMode.normal:
        client.mediumClick();
      case BeatMode.silent:
        break;
    }
  }

  static int _beats(MetronomePlaybackConfig config) =>
      config.accentBeats.clamp(1, 12);

  static double _volume(
    MetronomePlaybackConfig config,
    MetronomePlaybackTick tick,
  ) => (config.volume * tick.gain).clamp(0.0, 1.0);

  static String _key(
    MetronomePlaybackConfig config,
    MetronomePlaybackTick tick,
  ) =>
      '${config.waveType}:${tick.frequency}:'
      '${_volume(config, tick).toStringAsFixed(3)}';

  static Iterable<MetronomePlaybackTick> _audible(
    MetronomePlaybackConfig config,
  ) => [
    for (var index = 0; index < config.totalTicks; index++)
      config.tickForIndex(index),
  ].where((tick) => tick.shouldPlay);

  int? _sampleFor(MetronomePlaybackConfig config, MetronomePlaybackTick tick) =>
      _samples[_key(config, tick)];

  // One at a time, so two callers never load the same click twice.
  Future<void> _load(MetronomePlaybackConfig config) => _loading =
      (_loading ?? Future.value()).catchError((_) {}).then((_) async {
        for (final tick in _audible(config)) {
          final key = _key(config, tick);
          if (_samples.containsKey(key)) continue;
          final sample = await _sequencer.backend.loadPcm(
            _renderer.renderClick(
              frequency: tick.frequency,
              volume: _volume(config, tick),
              waveType: config.waveType,
            ),
            sampleRate: _sampleRate,
          );
          if (_disposed) return _sequencer.backend.unload(sample);
          _samples[key] = sample;
        }
      });

  // Keeps the sounds of every config a bar may still be played with. The
  // backend frees a sample only after the voices already using it have ended.
  void _unloadUnused(ClickTrack click) {
    final keep = {
      for (final config in click.configs)
        for (final tick in _audible(config)) _key(config, tick),
    };
    _samples.removeWhere((key, sample) {
      if (keep.contains(key)) return false;
      _sequencer.backend.unload(sample);
      return true;
    });
  }
}
