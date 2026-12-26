import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flowgroove/models/beat_mode.dart';
import 'package:flowgroove/services/audio/click/android_client.dart';
import 'package:flowgroove/services/audio/click/contract.dart';
import 'package:flowgroove/services/audio/click/fallback_client.dart';
import 'package:flowgroove/services/audio/click/web_client.dart';
import 'package:flowgroove/services/audio/engine/audio_route_monitor.dart';
import 'package:flowgroove/services/audio/engine/audio_sink.dart';
import 'package:flowgroove/services/audio/engine/latency_calibration.dart';
import 'package:flowgroove/services/audio/engine/pcm_click_renderer.dart';
import 'package:flowgroove/services/audio/engine/sinks/soloud_sink.dart';
import 'package:flowgroove/services/audio/engine/unified_engine_playback_client.dart';
import 'package:flowgroove/services/audio/seq/sequencer.dart';
import 'package:flowgroove/services/audio/seq/sequencer_driver.dart';
import 'package:flowgroove/services/audio/seq/sequencer_metronome_client.dart';
import 'package:flowgroove/services/audio/seq/voice_backend.dart';
import 'package:flowgroove/services/audio/wall_clock_scheduler.dart';
import 'package:flowgroove/services/audio/web_audio_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_audio_sink.dart';
import '../helpers/fake_stopwatch.dart';
import '../helpers/fake_voice_backend.dart';
import '../helpers/metronome_test_runtime.dart';

/// Plays the examples of test/fixtures/click_contract.json on every engine
/// with a clock the test moves. The rule: lib/services/audio/click/contract.dart.

const _atOnce = 'the first click sounds at once';
const _reported = 'a tick is reported when it is heard';
const _silentReported = 'silent ticks are reported too';
const _reason = 'an engine that cannot start stops and says why';
const _delay = 'the output delay moves the click, not the report';
const _grid = 'joins a shared grid at the next tick';

/// Where an engine still breaks the rule, and the task that mends it. The
/// test fails when a line here is no longer true: that task deletes the line.
/// Never add one.
const _known = <String, Map<String, String>>{
  'fallback': {},
  'web': {},
  'android': {},
  'ios': {
    'a tempo with decimals': 'C13',
    'the count-in is heard': 'C13',
    'a tempo change keeps the place in the bar': 'C13',
    'a new volume and accent are heard on the next click': 'C13',
    'a phase reset starts the bar over without a count-in': 'C13',
    _reported: 'C13',
    _silentReported: 'C13',
    _reason: 'C13',
    _grid: 'C13',
    _delay: 'C13',
  },
  'sequencer': {
    'a tempo with decimals': 'C13',
    _reason: 'C13',
    _grid: 'C13',
    _delay: 'C13',
  },
};

final Map<String, dynamic> _data = jsonDecode(
  File('test/fixtures/click_contract.json').readAsStringSync(),
) as Map<String, dynamic>;
final _sounds = _data['sounds'] as Map<String, dynamic>;

double _ms(String key) => (_data[key] as num).toDouble();

typedef _Json = Map<String, dynamic>;

MetronomePlaybackConfig _config(
  _Json setup, {
  int outputDelayMs = 0,
  ClickGrid? grid,
}) {
  final s = {...(_data['defaults'] as _Json), ...setup};
  return MetronomePlaybackConfig(
    bpm: s['bpm'] as int,
    exactBpm: (s['exactBpm'] as num?)?.toDouble(),
    accentBeats: s['beats'] as int,
    regularBeats: s['perBeat'] as int,
    beatModes: beatModesFromJson(s['pattern']),
    waveType: s['sound'] as String,
    volume: (s['volume'] as num).toDouble(),
    countInBars: s['countInBars'] as int,
    accentEnabled: true,
    accentFrequency: (_sounds['main'] as num).toDouble(),
    beatFrequency: (_sounds['part'] as num).toDouble(),
    accentBeatFrequency: (_sounds['accent'] as num).toDouble(),
    subdivisionGain: (_sounds['partGain'] as num).toDouble(),
    hapticsEnabled: false,
    outputDelayMs: outputDelayMs,
    grid: grid,
  );
}

/// A click that left the speaker: when (ms), its pitch and its loudness.
typedef _Click = ({double ms, double hz, double volume});

/// One engine on fake sound hardware.
abstract class _Rig {
  _Rig(this.micros, {required this.broken});

  /// The one clock: Dart timers, the sound device and the shared time.
  final int Function() micros;

  /// The device cannot make sound.
  final bool broken;

  double get ms => micros() / 1000;
  WallClockScheduler scheduler() =>
      WallClockScheduler(stopwatch: FakeStopwatch(micros));

  MetronomePlaybackClient get client;

  /// What has been heard so far, oldest first.
  List<_Click> get heard;
}

class _RecordingAudio extends FakeMetronomeAudioClient {
  _RecordingAudio(this._ms);

  final double Function() _ms;
  final clicks = <_Click>[];

  @override
  Future<void> playClick({
    required bool isAccent,
    required String waveType,
    required double volume,
    double? accentFrequency,
    double? beatFrequency,
  }) async => clicks.add((ms: _ms(), hz: accentFrequency!, volume: volume));
}

class _FallbackRig extends _Rig {
  _FallbackRig(super.micros, {required super.broken}) {
    _audio.shouldThrowOnInitialize = broken;
  }

  late final _audio = _RecordingAudio(() => ms);
  @override
  late final client = FlutterMetronomePlaybackClient(
    audioClient: _audio,
    hapticsClient: FakeMetronomeHapticsClient(),
    scheduler: scheduler(),
  );
  @override
  List<_Click> get heard => _audio.clicks;
}

class _WebEngine extends AudioEngine {
  _WebEngine(this._ms);

  final double Function() _ms;
  final clicks = <_Click>[];

  @override
  void scheduleClick({
    required double atTime,
    required String waveType,
    required double volume,
    required double frequency,
  }) => clicks.add((ms: atTime * 1000, hz: frequency, volume: volume));

  @override
  void cancelScheduled() => clicks.removeWhere((click) => click.ms > _ms());
}

class _WebAudio extends WebAudioMetronomeAudioClient {
  _WebAudio(this.engine);

  @override
  final _WebEngine engine;
}

class _WebRig extends _Rig {
  _WebRig(super.micros, {required super.broken});

  late final _engine = _WebEngine(() => ms);
  @override
  late final client = WebAudioLookaheadPlaybackClient(
    webAudioClient: _WebAudio(_engine),
    hapticsClient: FakeMetronomeHapticsClient(),
    // A browser that gives no AudioContext has no clock either.
    clock: () => broken ? null : micros() / 1e6,
    scheduler: scheduler(),
  );
  @override
  List<_Click> get heard => [
    for (final click in _engine.clicks)
      if (click.ms <= ms) click,
  ];
}

/// The Dart side of the Android engine is real. The Kotlin side is a stand-in
/// that does with the arguments what the Kotlin engine does; that one plays the
/// same examples in ClickContractTest.kt.
class _AndroidRig extends _Rig {
  _AndroidRig(super.micros, {required super.broken}) {
    _messenger.setMockMethodCallHandler(_channel, _onCall);
    addTearDown(() => _messenger.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel('test/click_contract');

  // The longest gap between two ticks that the Kotlin side accepts, read from
  // its source; none when that limit is gone.
  static final _longestMicros =
      int.tryParse(
        RegExp(r'coerceIn\(1_000L, ([\d_]+)L\)')
                .firstMatch(
                  File(
                    'android/app/src/main/kotlin/com/flowgroove/app/MetronomeEngine.kt',
                  ).readAsStringSync(),
                )
                ?.group(1)
                ?.replaceAll('_', '') ??
            '',
      ) ??
      60000000;

  final _messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  Map<Object?, Object?> _args = {};
  Timer? _timer;
  int _next = 0;
  double _nextAt = 0;
  int _countInTicks = 0;
  int get _delayMs => _args['outputDelayMs'] as int? ?? 0;

  @override
  final heard = <_Click>[];

  late final _fallbackAudio = FakeMetronomeAudioClient()
    ..shouldThrowOnInitialize = broken;
  @override
  late final client = PlatformMetronomePlaybackClient(
    channel: _channel,
    fallback: FlutterMetronomePlaybackClient(
      audioClient: _fallbackAudio,
      hapticsClient: FakeMetronomeHapticsClient(),
      scheduler: scheduler(),
    ),
  );

  Future<Object?> _onCall(MethodCall call) async {
    if (call.method == 'stop') {
      _timer?.cancel();
      return null;
    }
    if (broken) throw PlatformException(code: 'no output');
    _args = call.arguments as Map<Object?, Object?>;
    // A new tempo starts at the next tick, which stays where it was.
    if (call.method == 'start' || _args['resetPhase'] == true) {
      _next = (_args['initialTick']! as int) + 1;
      _nextAt = ms;
      _countInTicks = call.method == 'start'
          ? (_args['countInBars'] as int? ?? 0) * (_args['ticksPerBar']! as int)
          : 0;
      if (_args['grid'] case final Map<Object?, Object?> grid) {
        final interval = (grid['intervalMicros']! as double) / 1000;
        final age =
            (grid['sharedMs']! as int) - (grid['startMs']! as int) + _delayMs;
        _next = (age / interval).ceil();
        _nextAt += _next * interval - age;
      }
      _arm();
    }
    return null;
  }

  void _arm() {
    _timer?.cancel();
    _timer = Timer(
      Duration(microseconds: ((_nextAt - ms) * 1000).round()),
      _tick,
    );
  }

  void _tick() {
    final ticks = _args['ticks']! as List<Object?>;
    final isCountIn = _next < _countInTicks;
    final index = _next++ % ticks.length;
    final tick = ticks[index]! as Map<Object?, Object?>;
    if (tick['shouldPlay']! as bool) {
      heard.add((
        ms: _nextAt,
        hz: tick['frequency']! as double,
        volume: ((_args['volume']! as double) * (tick['gain']! as double))
            .clamp(0, 1),
      ));
    }
    Timer(
      Duration(milliseconds: _delayMs),
      () => unawaited(
        _messenger.handlePlatformMessage(
          _channel.name,
          _channel.codec.encodeMethodCall(
            MethodCall('tick', {'index': index, 'countIn': isCountIn}),
          ),
          (_) {},
        ),
      ),
    );
    _nextAt += min(_args['intervalMicros']! as int, _longestMicros) / 1000;
    _arm();
  }
}

// Softer than this is the faint end of an earlier click.
const _quiet = 0.012;

/// Finds the clicks in rendered sound: where a loud part begins after 100
/// quiet samples. A sound that is no click of the examples has pitch 0.
List<_Click> _clicksIn(List<double> pcm, int rate) {
  final found = <_Click>[];
  var quiet = 100;
  for (var i = 0; i < pcm.length; i++) {
    if (pcm[i].abs() < _quiet) {
      quiet++;
      continue;
    }
    if (quiet >= 100) {
      // The click fades in, so it began a few samples earlier.
      for (var at = i; ; at--) {
        final sound = at < 0 ? null : _soundAt(pcm, at, rate);
        if (sound == null && at > i - 12) continue;
        found.add((
          ms: (sound == null ? i : at) * 1000 / rate,
          hz: sound?.hz ?? 0,
          volume: sound?.volume ?? 0,
        ));
        break;
      }
    }
    quiet = 0;
  }
  return found;
}

final _references = <int, Map<({double hz, double volume}), Float32List>>{};

/// The click that begins at sample [at], found by comparing it with every
/// pitch and loudness the examples use.
({double hz, double volume})? _soundAt(List<double> pcm, int at, int rate) {
  final references = _references[rate] ??= {
    for (final hz in ['main', 'part', 'accent'])
      for (final volume in [0.5, 0.2, 0.5 * 1.4, 0.2 * 1.4])
        (
          hz: (_sounds[hz] as num).toDouble(),
          volume: volume,
        ): PcmClickRenderer(sampleRate: rate).renderClick(
          frequency: (_sounds[hz] as num).toDouble(),
          volume: volume,
          waveType: 'sine',
        ),
  };
  final end = min(200, pcm.length - at);
  for (final MapEntry(:key, :value) in references.entries) {
    var i = 0;
    while (i < end && (pcm[at + i] - value[i]).abs() < _quiet) {
      i++;
    }
    if (i == end) return key;
  }
  return null;
}

class _Speaker extends FakeAudioSink implements NativeSoLoudSink {
  _Speaker({required this.broken});

  final bool broken;

  // As the real sink: it does not throw, it reports.
  @override
  Future<void> open({required int sampleRate, required int channels}) async {
    await super.open(sampleRate: sampleRate, channels: channels);
    if (broken) emit(const SinkEvent(SinkEventType.error, 'no output'));
  }

  @override
  int get deviceSampleRate => _IosRig.rate;
  @override
  void signalDeviceChanged() {}
  @override
  Future<void> close() async {}
}

class _SpeakerRoute implements AudioRouteMonitor {
  @override
  AudioRoute get current => AudioRoute.speaker;
  @override
  Stream<AudioRoute> get routeChanges => const Stream.empty();
}

class _IosRig extends _Rig {
  _IosRig(super.micros, {required super.broken});

  static const rate = 44100;

  late final _speaker = _Speaker(broken: broken);
  @override
  late final client = UnifiedEnginePlaybackClient(
    sink: _speaker,
    routeMonitor: _SpeakerRoute(),
    sampleRate: rate,
    uiScheduler: scheduler(),
    clockMicros: micros,
  );
  @override
  List<_Click> get heard {
    final played = ms * rate ~/ 1000;
    return [
      for (final click in _clicksIn([
        for (final chunk in _speaker.pushed) ...chunk,
      ], rate))
        if (click.ms * rate <= played * 1000) click,
    ];
  }
}

class _Voices extends FakeVoiceBackend {
  _Voices(this._micros, {required this.broken});

  final int Function() _micros;
  final bool broken;
  final _pcm = <int, Float32List>{};
  final _played = <int, PlayVoice>{};

  @override
  double get now => _micros() / 1e6;

  @override
  Future<void> ensureReady() async {
    if (broken) throw StateError('no output');
  }

  @override
  Future<int> loadPcm(
    Float32List pcm, {
    required int sampleRate,
    int channels = 1,
  }) async {
    final id = await super.loadPcm(
      pcm,
      sampleRate: sampleRate,
      channels: channels,
    );
    _pcm[id] = pcm;
    return id;
  }

  @override
  void schedule(List<VoiceEvent> batch) {
    super.schedule(batch);
    for (final event in batch) {
      if (event is PlayVoice) _played[event.voice] = event;
      if (event is CancelVoice && _played[event.voice]!.at > now) {
        _played.remove(event.voice);
      }
    }
  }

  List<_Click> get clicks {
    final started = [
      for (final voice in _played.values)
        if (voice.at <= now) voice,
    ]..sort((a, b) => a.at.compareTo(b.at));
    return [
      for (final voice in started)
        if (_soundAt(_pcm[voice.sample]!, 0, sampleRate) case final sound)
          (ms: voice.at * 1000, hz: sound?.hz ?? 0, volume: sound?.volume ?? 0),
    ];
  }
}

class _SequencerRig extends _Rig {
  _SequencerRig(super.micros, {required super.broken});

  late final _voices = _Voices(micros, broken: broken);
  @override
  late final client = SequencerMetronomeClient(
    SequencerDriver(Sequencer(_voices), micros: micros),
  );
  @override
  List<_Click> get heard => _voices.clicks;
}

final _engines =
    <String, _Rig Function(int Function(), {required bool broken})>{
      'fallback': _FallbackRig.new,
      'web': _WebRig.new,
      'android': _AndroidRig.new,
      'ios': _IosRig.new,
      'sequencer': _SequencerRig.new,
    };

/// One run of one engine.
class _Run {
  _Run(this._tester, String engine, {bool broken = false}) {
    // The fake clock stands exactly at the timer that is firing.
    final from = _tester.binding.clock.now();
    rig = _engines[engine]!(
      () => _tester.binding.clock.now().difference(from).inMicroseconds,
      broken: broken,
    );
  }

  final WidgetTester _tester;
  late final _Rig rig;
  final ticks = <({double ms, MetronomePlaybackTick tick})>[];
  final stops = <ClickStopReason?>[];

  Future<void> start(MetronomePlaybackConfig config) async {
    await rig.client.start(
      config,
      onTick: (tick) => ticks.add((ms: rig.ms, tick: tick)),
      onStopped: ([reason]) => stops.add(reason),
    );
  }

  /// Lets time pass until [ms] on the clock.
  Future<void> until(double ms) => _tester.pump(
    Duration(microseconds: max(0, ((ms - rig.ms) * 1000).round())),
  );

  Future<double> firstClick() async {
    while (rig.heard.isEmpty) {
      if (rig.ms > 70000) throw StateError('no click in 70 s');
      await until(rig.ms + 5);
    }
    return rig.heard.first.ms;
  }

  Future<void> end() async {
    // Not awaited: a stream's cancel can finish outside the fake clock.
    unawaited(rig.client.stop());
    rig.client.dispose();
    await _tester.pump(const Duration(seconds: 1));
  }
}

String _show(Iterable<Object?> items) => items.join(', ');

/// The difference between what was heard and the clicks of one part of an
/// example, or null. [from] is when that part's first click sounded.
String? _compare(
  List<_Click> heard,
  double from,
  List<dynamic> want,
  MetronomePlaybackConfig config,
) {
  String line(double ms, double hz, double volume) =>
      '${ms.toStringAsFixed(1)} $hz ${volume.toStringAsFixed(2)}';
  final got = [
    for (final click in heard) line(click.ms - from, click.hz, click.volume),
  ];
  final expected = <String>[];
  var same = heard.length == want.length;
  for (final (i, raw) in want.indexed) {
    final [ms as num, sound as String, ...] = raw as List<dynamic>;
    final hz = (_sounds[sound] as num).toDouble();
    final volume =
        config.volume * (sound == 'part' ? config.subdivisionGain : 1);
    expected.add(line(ms.toDouble(), hz, volume));
    if (i >= heard.length) continue;
    final click = heard[i];
    if ((click.ms - from - ms).abs() > _ms('toleranceMs') ||
        click.hz != hz ||
        (click.volume - volume).abs() > 1e-6) {
      same = false;
    }
  }
  return same ? null : 'heard ${_show(got)}; wanted ${_show(expected)}';
}

/// Whether the ticks that belong to [clicks] carry the count-in mark they
/// should.
String? _compareMarks(_Run run, List<dynamic> clicks, int skip) {
  final audible = [
    for (final tick in run.ticks)
      if (tick.tick.shouldPlay) tick.tick.isCountIn,
  ].skip(skip).take(clicks.length).toList();
  final want = [
    for (final click in clicks) (click as List<dynamic>).length > 2,
  ];
  return audible.toString() == want.toString()
      ? null
      : 'count-in marks $audible; wanted $want';
}

Future<String?> _example(WidgetTester tester, String engine, _Json c) async {
  final run = _Run(tester, engine);
  final setup = c['setup'] as _Json;
  final config = _config(setup);
  await run.start(config);
  final first = await run.firstClick();
  final clicks = c['clicks'] as List<dynamic>;
  final change = c['change'] as _Json?;
  double lastOf(List<dynamic> clicks) =>
      ((clicks.last as List<dynamic>).first as num).toDouble();
  if (change == null) {
    await run.until(first + lastOf(clicks) + 10);
    final heard = run.rig.heard;
    final marks = (run.ticks.first.ms - first).abs() > _ms('reportMs')
        ? 'ticks from ${run.ticks.first.ms}, clicks from $first'
        : _compareMarks(run, clicks, 0);
    await run.end();
    // The marks matter only to the example that counts in.
    return _compare(heard, first, clicks, config) ??
        (config.countInBars > 0 ? marks : null);
  }

  final at = first + (change['atMs'] as num);
  await run.until(at);
  final before = [...run.rig.heard];
  final next = _config({...setup, ...change['setup'] as _Json});
  final reset = change['resetPhase'] == true;
  await (reset ? run.rig.client.resetPhase(next) : run.rig.client.update(next));
  final [from as num, to as num] = change['next'] as List<dynamic>;
  final after = change['clicks'] as List<dynamic>;
  await run.until(first + to + lastOf(after) + 10);
  final heard = [
    for (final click in run.rig.heard)
      if (click.ms >= at) click,
  ].take(after.length).toList();
  final marks = _compareMarks(run, after, clicks.length);
  await run.end();
  final wrongBefore = _compare(before, first, clicks, config);
  if (wrongBefore != null) return 'before the change: $wrongBefore';
  if (heard.isEmpty) return 'nothing heard after the change';
  final wait = heard.first.ms - first;
  if (wait < from - _ms('toleranceMs') || wait > to + _ms('toleranceMs')) {
    return 'first click after the change at $wait, wanted $from to $to';
  }
  return _compare(heard, heard.first.ms, after, next) ?? (reset ? marks : null);
}

final _rules = <String, Future<String?> Function(WidgetTester, String)>{
  for (final c in (_data['cases'] as List<dynamic>).cast<_Json>())
    c['name'] as String: (tester, engine) => _example(tester, engine, c),
  _atOnce: (tester, engine) async {
    final run = _Run(tester, engine);
    await run.start(_config({}));
    final first = await run.firstClick();
    await run.end();
    return first <= _ms('atOnceMs') ? null : 'first click after $first ms';
  },
  _reported: (tester, engine) => _reports(tester, engine, 'heard'),
  _silentReported: (tester, engine) => _reports(tester, engine, 'silent'),
  _reason: (tester, engine) async {
    final run = _Run(tester, engine, broken: true);
    Object? thrown;
    try {
      await run.start(_config({}));
    } on Object catch (error) {
      thrown = error;
    }
    await run.until(2000);
    final stops = [...run.stops];
    final ticks = run.ticks.length;
    await run.end();
    return thrown == null &&
            ticks == 0 &&
            stops.length == 1 &&
            stops.single != null
        ? null
        : 'threw $thrown, $ticks ticks without sound, stopped with $stops';
  },
  _delay: (tester, engine) async {
    final example = _data['delay'] as _Json;
    final run = _Run(tester, engine);
    await run.start(
      _config(
        example['setup'] as _Json,
        outputDelayMs: example['outputDelayMs'] as int,
      ),
    );
    final first = await run.firstClick();
    await run.until(first + 1800);
    final heard = run.rig.heard;
    await run.end();
    final early = [for (var i = 1; i < 3; i++) run.ticks[i].ms - heard[i].ms];
    final want = example['clickBeforeReportMs'] as num;
    if (!early.every((ms) => (ms - want).abs() <= _ms('reportMs'))) {
      return 'clicks ${_show(early)} ms before their report, wanted $want';
    }
    // On a shared beat the click leaves early and is reported on the beat.
    final shared = _data['grid'] as _Json;
    final beats = [
      for (final click in shared['clicksFromStart'] as List<dynamic>)
        (click as List<dynamic>).first as num,
    ];
    final other = _Run(tester, engine);
    await other.start(
      _config(
        shared['setup'] as _Json,
        outputDelayMs: example['outputDelayMs'] as int,
        grid: (
          startMs: 5000 - (shared['startedMsAgo'] as int),
          nowMs: () => 5000 + other.rig.ms.round(),
        ),
      ),
    );
    await other.until(beats.last + 60.0);
    final clicks = other.rig.heard;
    await other.end();
    for (var i = 0; i < beats.length; i++) {
      if ((clicks[i].ms + want - beats[i]).abs() > _ms('toleranceMs') ||
          (other.ticks[i].ms - beats[i]).abs() > _ms('reportMs')) {
        return 'click ${clicks[i].ms}, report ${other.ticks[i].ms}, '
            'shared beat ${beats[i]}';
      }
    }
    return null;
  },
  _grid: (tester, engine) async {
    final example = _data['grid'] as _Json;
    final run = _Run(tester, engine);
    final config = _config(
      example['setup'] as _Json,
      grid: (
        startMs: 5000 - (example['startedMsAgo'] as int),
        nowMs: () => 5000 + run.rig.ms.round(),
      ),
    );
    await run.start(config);
    final clicks = example['clicksFromStart'] as List<dynamic>;
    await run.until(
      ((clicks.last as List<dynamic>).first as num).toDouble() + 10,
    );
    final heard = run.rig.heard;
    await run.end();
    return _compare(heard, 0, clicks, config);
  },
};

Future<String?> _reports(
  WidgetTester tester,
  String engine,
  String which,
) async {
  final example = _data['report'] as _Json;
  final run = _Run(tester, engine);
  await run.start(_config(example['setup'] as _Json));
  final first = await run.firstClick();
  await run.until(first + 2700);
  await run.end();
  final missing = [
    for (final raw in example[which] as List<dynamic>)
      if (raw case [final num ms, final int index])
        if (!run.ticks.any(
          (tick) =>
              tick.tick.index == index &&
              (tick.ms - first - ms).abs() <= _ms('reportMs'),
        ))
          '$index at $ms',
  ];
  final got = [
    for (final (:ms, :tick) in run.ticks)
      '${tick.index} at ${(ms - first).round()}',
  ];
  return missing.isEmpty
      ? null
      : 'no report of ${_show(missing)}; reported ${_show(got)}';
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the written gaps name engines and rules that exist', () {
    expect(_known.keys, _engines.keys);
    for (final gaps in _known.values) {
      expect(_rules.keys, containsAll(gaps.keys));
    }
  });

  for (final engine in _engines.keys) {
    group(engine, () {
      for (final MapEntry(key: rule, value: check) in _rules.entries) {
        final task = _known[engine]![rule];
        testWidgets(task == null ? rule : '$rule (not yet: $task)', (
          tester,
        ) async {
          final problem = await check(tester, engine);
          if (task == null) {
            expect(problem, isNull);
          } else {
            expect(
              problem,
              isNotNull,
              reason: 'The rule holds now: delete its line from _known.',
            );
          }
        });
      }
    });
  }
}
