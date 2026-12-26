import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/live_session.dart';
import '../../models/live_transport.dart';
import '../../models/section.dart';
import '../../models/time_signature.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/metronome_provider.dart';
import '../../providers/live_session_providers.dart';
import '../../services/server_clock.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/live_clock.dart';
import '../../widgets/app_badge.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_filter_chip.dart';
import '../../widgets/chord_chart_view.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/error_banner.dart';
import '../../widgets/live/live_roster.dart';
import '../../widgets/live/live_section_strip.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/pulse_dot.dart';
import '../../widgets/stable_slot_text.dart';

class LiveFollowScreen extends ConsumerStatefulWidget {
  const LiveFollowScreen({required this.sessionId, super.key});

  final String sessionId;

  @override
  ConsumerState<LiveFollowScreen> createState() => _LiveFollowScreenState();
}

class _LiveFollowScreenState extends ConsumerState<LiveFollowScreen>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  late final ServerClock _clock;

  /// The shared clock's offset in use; null until it is known, and the page
  /// then runs on this device's own clock and says so.
  int? _offset;
  late final MetronomeNotifier _metronome;
  Timer? _clickTimer;
  LiveSession? _session;
  (double, int, int, int, int)? _clickTiming;
  bool _click = false;
  bool _showSong = false;
  Timer? _songTimer;
  Timer? _hostCheck;

  @override
  void initState() {
    super.initState();
    _metronome = ref.read(metronomeProvider.notifier);
    _clock = ref.read(serverClockProvider)..addListener(_onClock);
    ref.listenManual(liveSessionProvider(widget.sessionId), (_, next) {
      final incoming = next.asData?.value;
      final oldIndex = _session?.setlist?.index;
      final newIndex = incoming?.setlist?.index;
      if (oldIndex != null && newIndex != null && oldIndex != newIndex) {
        _showSong = true;
        _songTimer?.cancel();
        _songTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) setState(() => _showSong = false);
        });
      }
      _session = incoming;
      _syncMetronome();
    }, fireImmediately: true);
    _ticker = createTicker((_) {
      if (mounted) setState(() {});
    })..start();
    // A host that dies sends nothing more: look again now and then, so the
    // click stops once its heartbeat has gone stale.
    _hostCheck = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) _syncMetronome();
    });
  }

  /// Live by status and still heard from (see [LiveSession.hostGone]).
  bool _hostLive(LiveSession session) =>
      session.isLive && !session.hostGone(_serverNow);

  int get _serverNow => _clock.serverNow(_offset ?? 0);

  void _onClock() {
    final offset = _clock.offset;
    final used = _offset;
    // A new offset restarts the click, so a difference that is only the
    // inexactness of the measurement is left alone.
    if (offset != null &&
        (used == null || (offset - used).abs() > _clock.errorMs!)) {
      _offset = offset;
      _syncMetronome();
    }
    setState(() {});
  }

  void _syncMetronome() {
    final session = _session;
    final transport = session?.transport;
    if (!_click ||
        session == null ||
        !_hostLive(session) ||
        transport == null ||
        !transport.playing ||
        transport.bpm <= 0 ||
        transport.beatsPerBar <= 0) {
      if (_clickTiming != null) {
        _clickTimer?.cancel();
        _metronome.stop();
        _clickTiming = null;
      }
      return;
    }

    final timing = (
      transport.bpm,
      transport.beatsPerBar,
      transport.anchorBar,
      transport.anchorServerMs,
      _offset ?? 0,
    );
    if (_clickTiming == timing) return;
    _clickTiming = timing;
    _clickTimer?.cancel();
    _metronome.stop();
    _metronome.setBpm(transport.bpm.round());
    _metronome.setTimeSignature(
      TimeSignature(numerator: transport.beatsPerBar, denominator: 4),
    );
    final serverNow = _serverNow;
    final position = livePosition(transport, serverNow);
    final nextBar =
        serverNow +
        ((transport.beatsPerBar - position.beat - position.phase) *
                60000 /
                transport.bpm)
            .ceil();
    // shortcut: Timer start is accurate to ~1 frame, not sample-exact; add a scheduled start to the metronome engine if followers hear drift.
    _clickTimer = Timer(
      Duration(milliseconds: nextBar - serverNow),
      _metronome.start,
    );
  }

  @override
  void dispose() {
    _clickTimer?.cancel();
    _songTimer?.cancel();
    _hostCheck?.cancel();
    if (_clickTiming != null) _metronome.stop();
    _clock.removeListener(_onClock);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(liveSessionProvider(widget.sessionId));
    return session.when(
      loading: () => const Scaffold(body: LoadingIndicator()),
      error: (error, stack) => Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(MonoPulseSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ErrorBanner(
                  message: 'Unable to load the live session',
                  showRetry: true,
                  onRetry: () =>
                      ref.invalidate(liveSessionProvider(widget.sessionId)),
                ),
                const SizedBox(height: MonoPulseSpacing.md),
                CustomButton(
                  label: 'Open FlowGroove',
                  variant: ButtonVariant.outline,
                  onPressed: () => context.go('/main/home'),
                ),
              ],
            ),
          ),
        ),
      ),
      data: (live) {
        if (live == null) {
          return Scaffold(
            appBar: AppBar(),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const EmptyState(
                    icon: Icons.link_off,
                    message: 'Session not found',
                    hint: 'It may have ended. Ask the host for a new link.',
                  ),
                  const SizedBox(height: MonoPulseSpacing.xxl),
                  CustomButton(
                    label: 'Open FlowGroove',
                    variant: ButtonVariant.outline,
                    onPressed: () => context.go('/main/home'),
                  ),
                ],
              ),
            ),
          );
        }
        return _buildSession(context, live);
      },
    );
  }

  Widget _buildSession(BuildContext context, LiveSession session) {
    final transport = session.transport;
    final valid = transport.bpm > 0 && transport.beatsPerBar > 0;
    final position = valid
        ? livePosition(transport, _serverNow)
        : (bar: transport.anchorBar, beat: 0, phase: 0.0);
    final live = _hostLive(session);
    final gone = session.isLive && !live;
    final playing = live && transport.playing && valid;
    final currentId = playing ? liveSectionAt(transport, position.bar) : null;
    final byId = {
      for (final section in session.song.sections) section.id: section,
    };
    final spans = session.song.spans;
    final index = spans.indexWhere(
      (span) =>
          span.sectionId == currentId &&
          position.bar >= span.startBar &&
          position.bar < span.startBar + span.bars,
    );
    final current = byId[currentId];
    final nextId =
        transport.queuedId ??
        (index >= 0 && index + 1 < spans.length
            ? spans[index + 1].sectionId
            : null);
    final next = byId[nextId];
    final nextBar =
        transport.queuedAtBar ??
        (index >= 0 && index + 1 < spans.length
            ? spans[index + 1].startBar
            : null);
    // Without a backing track the host has no section position to share, so
    // followers get the whole chart instead of two empty cards.
    final wholeSong = spans.isEmpty && session.song.sections.isNotEmpty;
    final remaining = nextBar == null
        ? null
        : (nextBar - position.bar).clamp(0, nextBar);
    final setlist = session.setlist;
    final ended = session.status == 'ended' || gone;
    final jam = session.isJam;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              jam ? 'Jam session' : session.song.title,
              style: MonoPulseTypography.headlineLarge,
            ),
            Text(
              gone
                  ? 'Host is offline'
                  : ended
                  ? 'Host has ended'
                  : _clock.failed
                  ? 'May be out of time · trying again'
                  : jam
                  ? (playing
                        ? 'Jam · following host'
                        : 'Jam · waiting for the host to start')
                  : setlist == null
                  ? 'Live · following host'
                  : 'Song ${setlist.index + 1} of ${setlist.items.length} · following host',
              style: MonoPulseTypography.bodySmall,
            ),
          ],
        ),
        actions: [
          if (!ended)
            const AppBadge.solid(
              label: 'LIVE',
              color: MonoPulseColors.accentOrange,
              labelColor: MonoPulseColors.charcoal,
            ),
          const SizedBox(width: MonoPulseSpacing.lg),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        child: jam && !ended
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _beatRow(context, transport, position, playing),
                  const SizedBox(height: MonoPulseSpacing.xxl),
                  Expanded(
                    child: SingleChildScrollView(
                      child: LiveRoster(sessionId: widget.sessionId),
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  LiveSectionStrip(
                    spans: spans,
                    sections: session.song.sections,
                    currentSectionId: currentId,
                  ),
                  const SizedBox(height: MonoPulseSpacing.lg),
                  Expanded(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Visibility(
                          visible: playing && !_showSong,
                          maintainState: true,
                          maintainAnimation: true,
                          maintainSize: true,
                          child: Column(
                            children: [
                              _beatRow(context, transport, position, playing),
                              const SizedBox(height: MonoPulseSpacing.lg),
                              Expanded(
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final currentCard = _sectionCard(
                                      context,
                                      wholeSong
                                          ? session.song.sections
                                          : [?current],
                                      wholeSong
                                          ? 'Whole song'
                                          : current?.name ?? 'Current section',
                                      false,
                                    );
                                    final nextLabel = wholeSong
                                        ? 'No section cues: the host has no backing track'
                                        : next == null
                                        ? 'Next section'
                                        : 'Next: ${next.name}${remaining == null ? '' : ' · in $remaining bars'}';
                                    final nextCard = _sectionCard(
                                      context,
                                      [?next],
                                      nextLabel,
                                      true,
                                    );
                                    if (constraints.maxWidth >= 600) {
                                      return Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Expanded(flex: 3, child: currentCard),
                                          const SizedBox(
                                            width: MonoPulseSpacing.lg,
                                          ),
                                          Expanded(flex: 2, child: nextCard),
                                        ],
                                      );
                                    }
                                    return Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(flex: 3, child: currentCard),
                                        const SizedBox(
                                          height: MonoPulseSpacing.lg,
                                        ),
                                        Expanded(flex: 2, child: nextCard),
                                      ],
                                    );
                                  },
                                ),
                              ),
                              if (setlist != null) ...[
                                const SizedBox(height: MonoPulseSpacing.lg),
                                Row(
                                  children: [
                                    Icon(
                                      Icons.queue_music,
                                      size: 18,
                                      color: context.mp.textSecondary,
                                    ),
                                    const SizedBox(width: MonoPulseSpacing.sm),
                                    Expanded(
                                      child: Text(
                                        setlist.index + 1 < setlist.items.length
                                            ? 'Next song: ${setlist.items[setlist.index + 1].title}'
                                            : 'Last song',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MonoPulseTypography.labelMedium
                                            .copyWith(
                                              color: context.mp.textSecondary,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        Visibility(
                          visible: !playing || _showSong,
                          maintainState: true,
                          maintainAnimation: true,
                          maintainSize: true,
                          child: EmptyState(
                            icon: live
                                ? Icons.hourglass_empty
                                : Icons.stop_circle_outlined,
                            iconSize: MonoPulseSpacing.massive,
                            iconColor: context.mp.textSecondary,
                            message: _showSong
                                ? session.song.title
                                : gone
                                ? 'Host is offline'
                                : live
                                ? 'Waiting for the host to start'
                                : 'Session ended',
                            hint:
                                '${session.song.title} · ${session.song.bpm.toStringAsFixed(0)} BPM · ${session.song.beatsPerBar}/4',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            MonoPulseSpacing.lg,
            MonoPulseSpacing.sm,
            MonoPulseSpacing.lg,
            MonoPulseSpacing.lg,
          ),
          child: Row(
            children: [
              AppFilterChip(
                label: 'Click',
                selected: _click,
                onSelected: (value) {
                  setState(() => _click = value);
                  _syncMetronome();
                },
              ),
              const Spacer(),
              CustomButton(
                label: 'Leave',
                icon: Icons.logout,
                variant: ButtonVariant.outline,
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _beatRow(
    BuildContext context,
    LiveTransport transport,
    ({int bar, int beat, double phase}) position,
    bool playing,
  ) {
    final numberStyle = MonoPulseTypography.headlineLarge.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      children: [
        PulseDot(
          pulse: AlwaysStoppedAnimation(position.phase),
          isPlaying: playing,
        ),
        const SizedBox(width: MonoPulseSpacing.lg),
        for (var beat = 0; beat < transport.beatsPerBar; beat++) ...[
          Container(
            width: MonoPulseSpacing.md,
            height: MonoPulseSpacing.md,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: beat <= position.beat
                  ? MonoPulseColors.accentOrange
                  : MonoPulseColors.accentOrange15,
              border: Border.all(color: context.mp.borderDefault),
            ),
          ),
          const SizedBox(width: MonoPulseSpacing.sm),
        ],
        const Spacer(),
        StableSlotText(
          '${position.bar + 1} : ${position.beat + 1}',
          sample: '8888 : 88',
          style: numberStyle,
        ),
        const SizedBox(width: MonoPulseSpacing.sm),
        SizedBox(
          width: MonoPulseSpacing.fabClearance,
          child: AppBadge(label: '${transport.bpm.toStringAsFixed(0)} BPM'),
        ),
      ],
    );
  }

  Widget _sectionCard(
    BuildContext context,
    List<Section> sections,
    String title,
    bool next,
  ) {
    final color = next ? context.mp.textTertiary : context.mp.textPrimary;
    return AppCard(
      padding: const EdgeInsets.all(MonoPulseSpacing.lg),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  (next
                          ? MonoPulseTypography.labelMedium
                          : MonoPulseTypography.titleMedium)
                      .copyWith(
                        color: next
                            ? context.mp.textSecondary
                            : MonoPulseColors.accentOrange,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
            ),
            for (final section in sections) ...[
              const SizedBox(height: MonoPulseSpacing.sm),
              if (sections.length > 1)
                Text(
                  section.name,
                  style: MonoPulseTypography.labelMedium.copyWith(
                    color: context.mp.textSecondary,
                  ),
                ),
              ChordChartView(
                chart: section.chordChart ?? '',
                lyricStyle:
                    (next
                            ? MonoPulseTypography.bodyMedium
                            : MonoPulseTypography.headlineSmall)
                        .copyWith(color: color),
                chordColor: next
                    ? context.mp.textTertiary
                    : MonoPulseColors.accentOrange,
                lineSpacing: MonoPulseSpacing.sm,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
