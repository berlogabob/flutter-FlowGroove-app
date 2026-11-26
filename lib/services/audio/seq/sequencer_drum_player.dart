import 'dart:async';
import 'dart:typed_data';

import '../../../models/midi_pattern.dart';
import '../midi/drum_map.dart';
import '../midi/drum_player.dart';
import '../midi/drum_samples.dart';
import 'pattern_track.dart';
import 'sequencer_driver.dart';

/// Drum practice on the shared sequencer.
///
/// The pattern is a track on the click's transport: it starts on a bar line,
/// follows every tempo change, and a mute or a cell edit is heard at once.
/// Drums always ride the click, so starting them alone starts the click too.
class SequencerDrumPlayer implements DrumPlayer {
  SequencerDrumPlayer(
    this._driver, {
    required this.clickBpm,
    required this.firstBar,
    required this.startTransport,
    Future<Map<DrumLane, Float32List>> Function()? loadKit,
  }) : _loadKit = loadKit ?? _recordedKit;

  final SequencerDriver _driver;

  /// The click's tempo. [load] is given the pattern's own tempo; the track
  /// needs the ratio of the two.
  final double Function() clickBpm;

  /// The bar the music starts on (the count-in bars come before it).
  final int Function() firstBar;

  /// Starts the click when the drums are started on their own.
  final void Function() startTransport;

  final Future<Map<DrumLane, Float32List>> Function() _loadKit;
  final _steps = StreamController<int>.broadcast();
  final _samples = <DrumLane, ({int id, double seconds})>{};
  final _gains = <DrumLane, double>{};
  Future<void>? _loading;
  StreamSubscription<Object>? _heard;
  PatternTrack? _track;
  MidiPattern? _pattern;
  double _speed = 1;
  bool _disposed = false;

  static const _sampleRate = 44100;

  @override
  bool get playing => _track != null;

  @override
  Stream<int> get stepStream => _steps.stream;

  @override
  Future<void> load(MidiPattern p, double bpm) async {
    if (_disposed) throw StateError('DrumPlayer has been disposed');
    // Rejects a tempo or grid that cannot be played, as the other players do.
    drumStepIndex(Duration.zero, bpm, p.stepsPerBeat, p.totalSteps);
    final speed = bpm / clickBpm();
    await (_loading ??= _loadSamples());
    _pattern = p;
    _speed = speed;
    final track = _track;
    if (track == null) return;
    _change(() {
      track
        ..pattern = p
        ..speed = speed;
    });
  }

  @override
  Future<void> start() async {
    if (_disposed) throw StateError('DrumPlayer has been disposed');
    final pattern = _pattern;
    if (pattern == null) throw StateError('Load a pattern before starting');
    if (_track != null) return;
    final track = _track = PatternTrack(
      pattern: pattern,
      speed: _speed,
      gains: _gains,
      sampleFor: (lane) => _samples[lane],
      firstBar: firstBar,
    );
    _heard ??= _driver.heard.listen((payload) {
      if (payload is DrumStep && identical(payload.track, _track)) {
        _steps.add(payload.index);
      }
    });
    final sequencer = _driver.sequencer;
    if (!sequencer.running) {
      // The track waits in the list and starts with the music.
      sequencer.tracks.add(track);
      return startTransport();
    }
    sequencer.edit((_, beat) {
      final transport = sequencer.transport;
      track.launch = (run: transport.runs, bar: transport.barOfBeat(beat) + 1);
      sequencer.tracks.add(track);
    });
    _driver.poke();
  }

  @override
  Future<void> stop() async {
    final track = _track;
    if (track == null) return;
    _track = null;
    _change(() => _driver.sequencer.tracks.remove(track));
  }

  @override
  void setLaneGain(DrumLane lane, double gain) {
    if ((_gains[lane] ?? 1) == gain) return;
    // Applied inside the edit, so hits it takes back are placed again with
    // the new gain.
    _change(() => _gains[lane] = gain);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stop();
    unawaited(_heard?.cancel());
    for (final sample in _samples.values) {
      _driver.sequencer.backend.unload(sample.id);
    }
    _samples.clear();
    await _steps.close();
  }

  // While playing, a change goes through the sequencer so that it is heard
  // at once; while stopped there is nothing scheduled to take back.
  void _change(void Function() change) {
    final sequencer = _driver.sequencer;
    if (!sequencer.running) return change();
    sequencer.edit((_, _) => change());
    _driver.poke();
  }

  Future<void> _loadSamples() async {
    try {
      final backend = _driver.sequencer.backend;
      await backend.ensureReady();
      for (final MapEntry(key: lane, value: pcm)
          in (await _loadKit()).entries) {
        final id = await backend.loadPcm(pcm, sampleRate: _sampleRate);
        if (_disposed) return backend.unload(id);
        _samples[lane] = (id: id, seconds: pcm.length / _sampleRate);
      }
    } on Object {
      _loading = null; // let the next load try again
      rethrow;
    }
  }

  static Future<Map<DrumLane, Float32List>> _recordedKit() async {
    await preloadDrumSamples();
    return {for (final lane in DrumLane.values) lane: drumSample(lane)};
  }
}
