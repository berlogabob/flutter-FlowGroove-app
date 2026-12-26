import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        debugPrint,
        defaultTargetPlatform,
        kDebugMode,
        kIsWeb,
        visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/audio_region.dart';
import '../../models/midi_pattern.dart';
import '../../models/section.dart';
import '../../models/section_span.dart';
import '../../models/song_bar_map.dart';
import '../../models/song_lab.dart';
import '../../services/audio/audio_analysis.dart' show songOnClick;
import '../../services/audio/backing_engine.dart';
import '../../services/audio/backing_engine_factory.dart';
import '../../services/audio/click/contract.dart';
import '../../services/audio/midi/backing_stem_builder.dart';
import '../../services/audio/midi/diagnostic_stem.dart';
import '../../services/audio/midi/midi_song_meta_builder.dart';
import '../../services/audio/midi/drum_loop_renderer.dart';
import '../../services/audio/midi/drum_samples.dart';
import '../../services/audio/seq/sequencer_backing_engine.dart';
import '../../services/audio/song_peaks.dart';
import '../../services/last_practice_context.dart';
import '../../utils/bar_math.dart';
import '../../utils/pad_state.dart';
import '../../utils/play_mode.dart';
import '../../utils/quantize.dart';
import '../../utils/user_message.dart';
import '../metronome_runtime_providers.dart';
import '../sequencer_providers.dart';
import 'drum_practice_provider.dart';
import 'metronome_provider.dart';
import 'midi_song_provider.dart';

final backingEngineProvider = Provider<BackingEngine>((ref) {
  if (ref.read(sequencerEnabledProvider)) {
    // The stems ride the transport the click and the drums are on.
    final engine = SequencerBackingEngine(ref.read(sequencerDriverProvider));
    ref.onDispose(() => unawaited(engine.dispose()));
    return engine;
  }
  BackingWebHooks? hooks;
  WebAudioLookaheadPlaybackClient? webClick;
  if (kIsWeb) {
    final client = ref.read(metronomePlaybackClientProvider);
    final audio = ref.read(metronomeAudioClientProvider);
    if (client is WebAudioLookaheadPlaybackClient &&
        audio is WebAudioMetronomeAudioClient) {
      webClick = client;
      hooks = (
        context: audio.audioContextForBacking(),
        barTimeSeconds: client.barTimeSeconds,
        bpm: () =>
            ref.read(metronomeProvider).exactBpm ??
            ref.read(metronomeProvider).bpm.toDouble(),
      );
    }
  }
  final engine = createBackingEngine(hooks: hooks);
  // The click starts at once: a pad on its first bar cannot wait for the
  // engine's next look at the clock.
  if (engine is WebBackingScheduler) webClick?.onGridMoved = engine.pump;
  ref.onDispose(() => unawaited(engine.dispose()));
  return engine;
});

/// Whether a recorded song on [grid] can play locked to click and drums.
// Asked while a screen builds, so it reads the switch and not the engine:
// reading the engine would make one.
bool songLocks(WidgetRef ref, AudioGrid? grid) =>
    ref.read(sequencerEnabledProvider) || followsSongBars
    ? canLockToSong(grid)
    : grid?.bars == null && canLockToSong(grid);

/// Whether the engine without the sequencer follows a song's own bars
/// ([AudioGrid.bars]): Android's native engine does.
bool get followsSongBars =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// The song as PCM for play with the click: stereo where the engine plays
/// stereo and the song is short enough to hold that way, else through [mono]
/// (the Song Map's own decoder, which a test may have replaced). A stereo
/// buffer carries its channel count in [pcmChannels].
Future<Int16List?> songForClick(
  Future<Int16List?> Function(
    Uint8List bytes, {
    required int sampleRate,
    required int durationMs,
  })
  mono,
  Uint8List bytes,
  int sampleRate,
  int durationMs,
) async {
  final stereo = durationMs <= _stereoLimitMs;
  return (stereo
          ? await decodeSongStereo(bytes, sampleRate: sampleRate)
          : null) ??
      await mono(bytes, sampleRate: sampleRate, durationMs: durationMs);
}

// Stereo as floats is 21 MB a minute at 44.1 kHz; past this the mono mix.
const _stereoLimitMs = 8 * 60 * 1000;

const _unchanged = Object();

class _Superseded implements Exception {
  const _Superseded();
}

class BackingTransportState {
  const BackingTransportState({
    this.spans = const [],
    this.playingId,
    this.queuedId,
    this.queuedAtBar,
    this.rendering = false,
    this.error,
    this.mode = PlayMode.loop,
    this.quantize = Quantize.bar,
    this.songBar = 0,
  });

  final List<SectionSpan> spans;
  final String? playingId;
  final String? queuedId;
  final int? queuedAtBar;
  final bool rendering;

  /// Why the last render failed, for the person; the next tap on a pad tries
  /// again.
  final String? error;
  final PlayMode mode;
  final Quantize quantize;

  bool get loop => mode == PlayMode.loop;
  final int songBar;

  PadState padState(String sectionId) => padStateFor(
    sectionId: sectionId,
    playingId: playingId,
    queuedId: queuedId,
  );

  BackingTransportState copyWith({
    List<SectionSpan>? spans,
    Object? playingId = _unchanged,
    Object? queuedId = _unchanged,
    Object? queuedAtBar = _unchanged,
    bool? rendering,
    Object? error = _unchanged,
    PlayMode? mode,
    Quantize? quantize,
    int? songBar,
  }) => BackingTransportState(
    spans: spans ?? this.spans,
    playingId: identical(playingId, _unchanged)
        ? this.playingId
        : playingId as String?,
    queuedId: identical(queuedId, _unchanged)
        ? this.queuedId
        : queuedId as String?,
    queuedAtBar: identical(queuedAtBar, _unchanged)
        ? this.queuedAtBar
        : queuedAtBar as int?,
    rendering: rendering ?? this.rendering,
    error: identical(error, _unchanged) ? this.error : error as String?,
    mode: mode ?? this.mode,
    quantize: quantize ?? this.quantize,
    songBar: songBar ?? this.songBar,
  );
}

class BackingTransportNotifier extends Notifier<BackingTransportState> {
  late BackingEngine _engine;
  SongLabEntry? _entry;
  Timer? _debounce;
  int _generation = 0;
  int _token = 0;
  int _bar = 0;
  BackingCommand? _playing;
  final _commands = <int, ({BackingCommand command, String? id})>{};
  List<String> _names = [];
  final _muted = <String>{};
  final _volume = <String, double>{};
  String? _solo;
  String? _resumeId;
  Future<void> _engineWork = Future.value();

  /// The render that failed last, for the next tap to try again.
  Future<void> Function(int generation)? _failed;

  /// A tempo change is still waiting out its debounce.
  @visibleForTesting
  bool get renderPending => _debounce?.isActive ?? false;

  @override
  BackingTransportState build() {
    _engine = ref.read(backingEngineProvider);
    final states = _engine.states.listen(_onState);
    final bars = _engine.bars.listen((bar) {
      _bar = bar;
      final playing = _playing;
      if (state.rendering || playing == null || bar < playing.atBar) return;
      final elapsed = bar - playing.atBar;
      final songBar =
          playing.fromBar + (playing.loop ? elapsed % playing.bars : elapsed);
      // In a song run the highlighted pad follows the section being played.
      final section = _isSongRun(playing) ? _spanAt(songBar) : null;
      state = state.copyWith(
        songBar: songBar,
        playingId: section?.sectionId ?? state.playingId,
      );
    });
    ref.listen(metronomeProvider, (previous, next) {
      if (previous?.isPlaying == true && !next.isPlaying) {
        _resumeId = null;
        unawaited(stop());
        _commands.clear();
        _playing = null;
        state = state.copyWith(
          playingId: null,
          queuedId: null,
          queuedAtBar: null,
        );
      }
      if (previous?.bpm != next.bpm && _entry != null) {
        _resumeId = state.playingId ?? state.queuedId ?? _resumeId;
        final generation = _beginRender();
        _debounce = Timer(const Duration(milliseconds: 300), () async {
          try {
            await _prepare(generation, _render);
          } catch (_) {
            // The state says why.
          }
        });
      }
    });
    ref.onDispose(() {
      _generation++;
      _debounce?.cancel();
      unawaited(states.cancel());
      unawaited(bars.cancel());
      unawaited(_serialize(_engine.clear));
    });
    return const BackingTransportState();
  }

  Future<void> _serialize(Future<void> Function() action) {
    final work = _engineWork.then((_) => action());
    _engineWork = work.catchError((Object _) {});
    return work;
  }

  int _beginRender() {
    _debounce?.cancel();
    _commands.clear();
    _playing = null;
    _failed = null;
    state = state.copyWith(
      rendering: true,
      error: null,
      playingId: null,
      queuedId: null,
      queuedAtBar: null,
    );
    unawaited(_serialize(_engine.clear));
    return ++_generation;
  }

  /// Runs [render]. One that fails frees the pads and says why.
  Future<void> _prepare(
    int generation,
    Future<void> Function(int generation) render,
  ) async {
    try {
      await render(generation);
    } on _Superseded {
      return;
    } catch (error, stack) {
      // A newer render has taken over: how this one ended does not matter.
      if (!ref.mounted || generation != _generation) return;
      _failed = render;
      state = state.copyWith(
        rendering: false,
        error: userMessage(
          error,
          what: 'Could not prepare the backing.',
          stackTrace: stack,
        ),
      );
      rethrow;
    }
  }

  /// The bars of the click, by its own rule: stems on any other grid are not
  /// heard. [songBpm] is the tempo of a song the click follows.
  ({double bpm, int ticks, int interval}) _clickGrid([double? songBpm]) {
    final metro = ref.read(metronomeProvider);
    final bpm = songBpm ?? metro.exactBpm ?? metro.bpm.toDouble();
    final click = MetronomePlaybackConfig.fromState(
      metro.copyWith(exactBpm: bpm),
    );
    return (
      bpm: bpm,
      ticks: click.totalTicks,
      interval: click.interval.inMicroseconds,
    );
  }

  /// For a long render: lets the screen draw, and ends a render that a newer
  /// one has replaced.
  Future<void> Function() _giveWay(int generation) => () async {
    await Future<void>.delayed(Duration.zero);
    if (!ref.mounted || generation != _generation) throw const _Superseded();
  };

  void _clearPattern() {
    if (ref.exists(drumPracticeProvider)) {
      unawaited(ref.read(drumPracticeProvider.notifier).clearPattern());
    }
  }

  Future<void> attachPattern(MidiPattern pattern, double bpm) async {
    _entry = null;
    _resumeId = null;
    _muted.clear();
    _volume.clear();
    _solo = null;
    await _prepare(_beginRender(), (g) => _renderPattern(pattern, bpm, g));
  }

  Future<void> _renderPattern(
    MidiPattern pattern,
    double bpm,
    int generation,
  ) async {
    final metro = ref.read(metronomeProvider);
    final (bpm: clickBpm, :ticks, :interval) = _clickGrid();
    final sampleRate = await _engine.engineSampleRate();
    await preloadDrumSamples();
    if (!ref.mounted || generation != _generation) return;
    final patternBars =
        pattern.bars *
        pattern.beatsPerBar *
        clickBpm /
        (bpm * metro.beatsPerMeasure);
    final nearestBar = patternBars.round();
    final bars = (patternBars - nearestBar).abs() < 1e-9
        ? nearestBar
        : patternBars.ceil();
    final frames = barStartFrame(
      bar: bars,
      ticksPerBar: ticks,
      intervalMicros: interval.toDouble(),
      sampleRate: sampleRate,
      epochFrame: 0,
    );
    final stems = BackingStems(
      stems: [
        await renderDrumLoop(
          pattern,
          bpm,
          sampleRate: sampleRate,
          frames: frames,
          yieldHook: _giveWay(generation),
        ),
      ],
      names: const ['Drums'],
      sampleRate: sampleRate,
      renderBpm: clickBpm,
      ticksPerBar: ticks,
      intervalMicros: interval,
    );
    await _serialize(() async {
      if (!ref.mounted || generation != _generation) return;
      await _engine.load(stems);
    });
    if (!ref.mounted || generation != _generation) return;
    _names = stems.names;
    // rendering is cleared even if a gain call fails, or every launch stays blocked.
    try {
      _applyGains();
    } finally {
      state = state.copyWith(
        rendering: false,
        spans: [
          SectionSpan(sectionId: 'drum-pattern', startBar: 0, bars: bars),
        ],
        songBar: 0,
        mode: PlayMode.loop,
      );
    }
  }

  Future<int> engineSampleRate() => _engine.engineSampleRate();

  /// Song audio as a backing stem on the click grid (practice regions).
  ///
  /// [audio] is mono PCM at [engineSampleRate] with its first downbeat on
  /// frame 0, and the click must already run at the song's tempo — the mixer
  /// only sounds stems rendered at the engine bpm. [drums], when given, is a
  /// pattern tiled under the whole song at that tempo.
  ///
  /// [bpm] is the song's own tempo, including fractional BPM.
  ///
  /// [bars] is where bar 0, 1, 2 ... of the song start, in ms, for a song
  /// that holds no one tempo ([AudioGrid.bars]); bar 0 is frame 0 of [audio].
  /// Where the click follows the song it then follows these bars, and the
  /// drums are laid on them; the other engines have no use for it.
  Future<void> attachAudio({
    required Int16List audio,
    required List<SectionSpan> spans,
    MidiPattern? drums,
    double? bpm,
    List<int>? bars,
  }) async {
    _clearPattern();
    _entry = null;
    _resumeId = null;
    _muted.clear();
    _volume.clear();
    _solo = null;
    await _prepare(
      _beginRender(),
      (generation) => _renderAudio(audio, spans, drums, bpm, bars, generation),
    );
  }

  Future<void> _renderAudio(
    Int16List audio,
    List<SectionSpan> spans,
    MidiPattern? drums,
    double? bpm,
    List<int>? bars,
    int generation,
  ) async {
    final metro = ref.read(metronomeProvider);
    final channels = pcmChannels[audio] ?? 1;
    final (bpm: tempo, :ticks, :interval) = _clickGrid(bpm);
    final sampleRate = await _engine.engineSampleRate();
    if (drums != null) await preloadDrumSamples();
    if (!ref.mounted || generation != _generation) return;
    final barStarts =
        bars == null || (_engine is! SequencerBackingEngine && !followsSongBars)
        ? null
        : [for (final ms in bars) (ms - bars.first) / 1000];
    final frames = audio.length ~/ channels;
    if (kDebugMode) {
      // What the engine is about to play against its own click: the place
      // to look first when a click is heard off the song.
      final skip = math.max(1, sampleRate ~/ 22050);
      final mono = Int16List(frames ~/ skip);
      for (var i = 0; i < mono.length; i++) {
        mono[i] = audio[i * skip * channels];
      }
      final sits = songOnClick(
        mono,
        sampleRate ~/ skip,
        bpm: tempo,
        barStarts: barStarts,
        beatsPerBar: metro.beatsPerMeasure,
      );
      final grid = bars == null
          ? 'plain grid'
          : '${bars.length} bars from ${bars.first} ms';
      debugPrint(
        '[click] song on its click: $sits '
        '($tempo BPM, $sampleRate Hz, $frames frames, $channels ch, $grid)',
      );
    }
    final stems = BackingStems(
      stems: [
        audio,
        if (drums != null)
          barStarts == null
              ? await renderDrumLoop(
                  drums,
                  tempo,
                  sampleRate: sampleRate,
                  frames: frames,
                  yieldHook: _giveWay(generation),
                )
              : await renderDrumsOnBars(
                  drums,
                  barStarts,
                  sampleRate: sampleRate,
                  frames: frames,
                  yieldHook: _giveWay(generation),
                ),
      ],
      names: ['Song', if (drums != null) 'Drums'],
      sampleRate: sampleRate,
      renderBpm: tempo,
      channels: channels == 1 ? null : [channels, if (drums != null) 1],
      ticksPerBar: ticks,
      intervalMicros: interval,
      barStarts: barStarts,
    );
    await _serialize(() async {
      if (!ref.mounted || generation != _generation) return;
      await _engine.load(stems);
    });
    if (!ref.mounted || generation != _generation) return;
    _names = stems.names;
    try {
      _applyGains();
    } finally {
      state = state.copyWith(
        rendering: false,
        spans: List.unmodifiable(spans),
        songBar: 0,
        mode: PlayMode.loop,
      );
    }
  }

  /// [attachAudio] with the song's tempo, in a form that fits one line: the
  /// screen that calls it cannot grow, its lines are anchors for design specs.
  Future<void> attachSong(
    Int16List audio,
    List<SectionSpan> spans,
    MidiPattern? drums,
    double bpm, [
    List<int>? bars,
  ]) => attachAudio(
    audio: audio,
    spans: spans,
    drums: drums,
    bpm: bpm,
    bars: bars,
  );

  /// Replaces the launchable spans without re-rendering, e.g. when the loop
  /// selection or the regions change over an already loaded song.
  void setSpans(List<SectionSpan> spans) {
    if (state.rendering) return;
    state = state.copyWith(spans: List.unmodifiable(spans));
  }

  Future<void> attach(SongLabEntry entry, List<Section> sections) async {
    _clearPattern();
    _entry = entry;
    _resumeId = null;
    _seededEntryId = null;
    _volume.clear();
    _muted.clear();
    _solo = null;
    var start = 0;
    final spans = entry.midiSong?.sectionMap;
    state = state.copyWith(
      spans: List.unmodifiable(
        spans != null && spans.isNotEmpty
            ? spans
            : sections.map((section) {
                final span = SectionSpan(
                  sectionId: section.id,
                  startBar: start,
                  bars: section.duration,
                );
                start += section.duration;
                return span;
              }),
      ),
      songBar: 0,
    );
    if (entry.midiSong?.useFileTempo == true) {
      ref
          .read(metronomeProvider.notifier)
          .setBpm(entry.midiSong!.initialBpm.round());
    }
    await _prepare(_beginRender(), _render);
  }

  Future<void> _render(int generation) async {
    final entry = _entry!;
    if (ref.read(midiSongProvider(entry)).hasError) {
      retryMidiSong(ref.invalidate, entry);
    }
    final song = await ref.read(midiSongProvider(entry).future);
    if (!ref.mounted || generation != _generation) return;
    if (song == null) throw StateError('No MIDI song attached');
    final (:bpm, :ticks, :interval) = _clickGrid();
    final sampleRate = await _engine.engineSampleRate();
    final stems = await buildBackingStems(
      song: song,
      meta: entry.midiSong,
      renderBpm: bpm,
      sampleRate: sampleRate,
      ticksPerBar: ticks,
      intervalMicros: interval.toDouble(),
      perTrack: true,
      yieldHook: _giveWay(generation),
    );
    if (!ref.mounted || generation != _generation) return;
    await _serialize(() async {
      if (!ref.mounted || generation != _generation) return;
      await _engine.load(
        BackingStems(
          stems: stems.values.toList(),
          names: stems.keys.toList(),
          sampleRate: sampleRate,
          renderBpm: bpm,
          ticksPerBar: ticks,
          intervalMicros: interval,
        ),
      );
    });
    if (!ref.mounted || generation != _generation) return;
    _names = stems.keys.toList();
    // Per-track stems keep muted tracks; mute is applied live from the saved flags.
    // Seed once per song: later reloads (tempo) keep the live mute state.
    if (_seededEntryId != entry.id) {
      _seededEntryId = entry.id;
      final tracks = buildMidiSongMeta(song, previous: entry.midiSong).tracks;
      final names = trackStemNames(song, tracks);
      _muted
        ..clear()
        ..addAll([
          for (var i = 0; i < tracks.length; i++)
            if (tracks[i].mute) ?names[i],
        ]);
      _volume
        ..clear()
        ..addEntries([
          for (var i = 0; i < tracks.length; i++)
            if (names[i] case final name?) MapEntry(name, tracks[i].volume),
        ]);
    }
    try {
      _applyGains();
    } finally {
      state = state.copyWith(rendering: false);
    }
    final resume = _resumeId;
    _resumeId = null;
    if (resume != null && ref.read(metronomeProvider).isPlaying) {
      await _launch(resume, _nextBar(Quantize.bar));
    }
  }

  SectionSpan? _spanAt(int songBar) {
    for (final span in state.spans) {
      if (songBar >= span.startBar && songBar < span.startBar + span.bars) {
        return span;
      }
    }
    return null;
  }

  /// A one-shot launch that runs past its own section into the following ones.
  bool _isSongRun(BackingCommand command) {
    if (command.loop) return false;
    final start = _spanAt(command.fromBar);
    return start != null && command.bars > start.bars;
  }

  int get _songBars => state.spans.fold<int>(
    0,
    (end, span) => math.max(end, span.startBar + span.bars),
  );

  /// Transport bar where the section that is playing ends, so the next block
  /// starts exactly after it. Falls back to the next bar when nothing is playing.
  int _blockBoundaryBar() {
    final next = _nextBar(Quantize.bar);
    final playing = _playing;
    if (playing == null || state.playingId == null) return next;
    final elapsed = _bar - playing.atBar;
    if (elapsed < 0) return next;
    final int remaining;
    if (playing.loop) {
      remaining = playing.bars - elapsed % playing.bars;
    } else {
      final span = elapsed >= playing.bars
          ? null
          : _spanAt(playing.fromBar + elapsed);
      if (span == null) return next;
      remaining = span.startBar + span.bars - (playing.fromBar + elapsed);
    }
    return math.max(next, _bar + remaining);
  }

  int _nextBar(Quantize quantize) {
    final metro = ref.read(metronomeProvider);
    final current = metro.completedBars > _bar ? metro.completedBars : _bar;
    final ticks = metro.beatsPerMeasure * metro.regularBeats;
    // Commands use whole bars; round beat/now boundaries up to an engine bar.
    final frame = barStartFrame(
      bar: current,
      ticksPerBar: ticks,
      intervalMicros: 1000000,
      sampleRate: 1,
      epochFrame: 0,
    );
    final boundary = nextBoundaryFrame(
      nowFrame: frame,
      q: quantize,
      tickFrames: 1,
      ticksPerBeat: metro.regularBeats,
      ticksPerBar: ticks,
      leadFrames: 1,
    );
    return (boundary / ticks).ceil();
  }

  Future<void> launchDiagnostic() async {
    _clearPattern();
    _entry = null;
    _resumeId = null;
    _muted.clear();
    _solo = null;
    await _prepare(_beginRender(), _renderDiagnostic);
    if (ref.mounted) await launch(_diagnosticId);
  }

  static const _diagnosticId = 'sync-test';

  Future<void> _renderDiagnostic(int generation) async {
    const bars = 4;
    final (:bpm, :ticks, :interval) = _clickGrid();
    final sampleRate = await _engine.engineSampleRate();
    final stems = diagnosticStems(
      sampleRate: sampleRate,
      intervalMicros: interval,
      ticksPerBar: ticks,
      renderBpm: bpm,
      bars: bars,
    );
    await _serialize(() async {
      if (!ref.mounted || generation != _generation) return;
      await _engine.load(stems);
    });
    if (!ref.mounted || generation != _generation) return;
    _names = stems.names;
    _applyGains();
    state = state.copyWith(
      rendering: false,
      spans: const [
        SectionSpan(sectionId: _diagnosticId, startBar: 0, bars: bars),
      ],
      songBar: 0,
      mode: PlayMode.loop,
    );
  }

  Future<void> launch(String sectionId) async {
    if (state.rendering) return;
    if (_failed case final failed?) {
      _resumeId = null;
      try {
        await _prepare(_beginRender(), failed);
      } catch (_) {
        return; // The state says why.
      }
      if (!ref.mounted || state.rendering) return;
    }
    final metro = ref.read(metronomeProvider);
    if (!state.spans.any(
      (span) => span.sectionId == sectionId && span.bars > 0,
    )) {
      return;
    }
    if (!metro.isPlaying) {
      _bar = 0;
      ref.read(metronomeProvider.notifier).start();
      await _launch(sectionId, metro.countInBars);
    } else {
      await _launch(
        sectionId,
        state.quantize == Quantize.block
            ? _blockBoundaryBar()
            : _nextBar(state.quantize),
      );
    }
  }

  Future<void> _launch(String sectionId, int atBar) async {
    final span = state.spans.firstWhere((span) => span.sectionId == sectionId);
    final command = BackingCommand(
      token: ++_token,
      kind: BackingKind.launch,
      fromBar: span.startBar,
      // Song mode runs from this section to the end of the song, once.
      bars: state.mode == PlayMode.song
          ? math.max(span.bars, _songBars - span.startBar)
          : span.bars,
      loop: state.mode == PlayMode.loop,
      atBar: atBar,
    );
    _commands[command.token] = (command: command, id: sectionId);
    state = state.copyWith(queuedId: sectionId, queuedAtBar: atBar);
    await _engine.command(command);
    final entry = _entry;
    if (entry != null) {
      final activeSong = ref.read(metronomeProvider).activeSong;
      final song = activeSong?.id == entry.songId ? activeSong : null;
      if (song != null) {
        unawaited(
          ref
              .read(lastPracticeContextStoreProvider)
              .save(
                LastPracticeContext(
                  songId: song.id,
                  bandId: entry.bandId,
                  title: song.title,
                  bpm: ref.read(metronomeProvider).bpm,
                  updatedAt: DateTime.now(),
                ),
              )
              .then((_) {
                if (ref.mounted) ref.invalidate(lastPracticeContextProvider);
              })
              .catchError((Object _) {}),
        );
      }
    }
  }

  void _onState(BackingState event) {
    if (state.rendering) return;
    final pending = _commands[event.token];
    if (pending == null) return;
    switch (event.kind) {
      case BackingStateKind.queued:
        if (event.token == _token) state = state.copyWith(queuedId: pending.id);
      case BackingStateKind.playing:
        _commands.removeWhere((token, _) => token < event.token);
        _playing = pending.command;
        state = state.copyWith(
          playingId: pending.id,
          queuedId: event.token == _token ? null : state.queuedId,
          queuedAtBar: event.token == _token ? null : state.queuedAtBar,
          songBar: pending.command.fromBar,
        );
      case BackingStateKind.stopped:
        if (_playing?.token == event.token ||
            pending.command.kind == BackingKind.stop) {
          // A mode switch queues its continuation behind the running pass; the
          // pass ending is a hand-over, not the end of playback.
          final superseded =
              pending.command.kind != BackingKind.stop &&
              _commands.keys.any((token) => token > event.token);
          _commands.removeWhere((token, _) => token <= event.token);
          if (superseded) return;
          final endedOnItsOwn =
              pending.command.kind != BackingKind.stop && !pending.command.loop;
          _playing = null;
          state = state.copyWith(
            playingId: null,
            queuedId: event.token == _token ? null : state.queuedId,
            queuedAtBar: event.token == _token ? null : state.queuedAtBar,
          );
          // A Once/Song run that finished takes the click with it; otherwise
          // the click keeps running under an idle "Play" button.
          if (endedOnItsOwn && ref.read(metronomeProvider).isPlaying) {
            // Not inline: stopping the click re-enters the engine event stream.
            scheduleMicrotask(() {
              if (ref.mounted) ref.read(metronomeProvider.notifier).stop();
            });
          }
        }
    }
  }

  Future<void> stop({bool atBar = false}) async {
    _resumeId = null;
    if (state.rendering) return;
    final command = BackingCommand(
      token: ++_token,
      kind: BackingKind.stop,
      atBar: atBar ? _nextBar(Quantize.bar) : _bar,
    );
    _commands[command.token] = (command: command, id: null);
    state = state.copyWith(queuedId: null, queuedAtBar: null);
    await _engine.command(command);
  }

  void setMode(PlayMode mode) {
    final changed = state.mode != mode;
    state = state.copyWith(mode: mode);
    if (changed) _retarget();
  }

  /// Re-aims the running pad at the new mode from the next bar on. The
  /// continuation starts at the exact song position, so audio stays seamless;
  /// Loop plays out the rest of the section, then loops it.
  void _retarget() {
    final playing = _playing;
    if (state.rendering ||
        playing == null ||
        !ref.read(metronomeProvider).isPlaying) {
      return;
    }
    final at = _nextBar(Quantize.bar);
    final elapsed = at - playing.atBar;
    if (elapsed < 0 || (!playing.loop && elapsed >= playing.bars)) return;
    final pos =
        playing.fromBar + (playing.loop ? elapsed % playing.bars : elapsed);
    final span = _spanAt(pos);
    if (span == null) return;
    final id = span.sectionId;
    final sectionEnd = span.startBar + span.bars;
    switch (state.mode) {
      case PlayMode.once:
        unawaited(_issue(id, pos, sectionEnd - pos, false, at));
      case PlayMode.song:
        unawaited(
          _issue(id, pos, math.max(sectionEnd, _songBars) - pos, false, at),
        );
      case PlayMode.loop:
        unawaited(_issue(id, pos, sectionEnd - pos, false, at));
        unawaited(
          _issue(id, span.startBar, span.bars, true, at + sectionEnd - pos),
        );
    }
  }

  Future<void> _issue(String id, int fromBar, int bars, bool loop, int atBar) {
    final command = BackingCommand(
      token: ++_token,
      kind: BackingKind.launch,
      fromBar: fromBar,
      bars: bars,
      loop: loop,
      atBar: atBar,
    );
    _commands[command.token] = (command: command, id: id);
    return _engine.command(command);
  }

  void setQuantize(Quantize quantize) {
    final changed = state.quantize != quantize;
    state = state.copyWith(quantize: quantize);
    if (changed) _retime();
  }

  /// A launch still waiting for its bar moves to the bar the new quantize gives.
  void _retime() {
    final id = state.queuedId;
    if (state.rendering ||
        id == null ||
        !ref.read(metronomeProvider).isPlaying) {
      return;
    }
    final old = _commands[_token];
    if (old == null ||
        old.command.kind != BackingKind.launch ||
        old.id != id ||
        _playing?.token == old.command.token) {
      return;
    }
    final at = state.quantize == Quantize.block
        ? _blockBoundaryBar()
        : _nextBar(state.quantize);
    if (at == old.command.atBar) return;
    _commands.remove(old.command.token);
    unawaited(
      _engine.command(
        BackingCommand(
          token: ++_token,
          kind: BackingKind.cancel,
          fromBar: old.command.token,
          atBar: 0,
        ),
      ),
    );
    unawaited(_launch(id, at));
  }

  String? _seededEntryId;

  void muteStem(String role, {bool mute = true}) {
    mute ? _muted.add(role) : _muted.remove(role);
    if (!state.rendering) _applyGains();
  }

  void soloStem(String role, {bool solo = true}) {
    _solo = solo ? role : null;
    if (!state.rendering) _applyGains();
  }

  void setStemVolume(String name, double volume) {
    _volume[name] = volume.clamp(0.0, 1.0);
    if (!state.rendering) _applyGains();
  }

  void minusOne(String role) => muteStem(role);

  void _applyGains() {
    for (var i = 0; i < _names.length; i++) {
      final name = _names[i];
      final gain = _muted.contains(name) || (_solo != null && _solo != name)
          ? 0.0
          : _volume[name] ?? 1.0;
      _engine.setGain(i, gain);
    }
  }
}

final backingTransportProvider =
    NotifierProvider<BackingTransportNotifier, BackingTransportState>(
      BackingTransportNotifier.new,
    );
