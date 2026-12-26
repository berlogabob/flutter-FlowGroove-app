import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/live_session.dart';
import '../../models/live_transport.dart';
import '../../models/section.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/metronome_provider.dart';
import '../../providers/live_session_providers.dart';
import '../../services/connectivity_service.dart';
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

/// How the follower is connected to the session.
enum _Link { live, reconnecting, hostOffline, ended }

class _LiveFollowScreenState extends ConsumerState<LiveFollowScreen> {
  late final ServerClock _clock;

  /// The shared clock's offset in use; null until it is known, and the page
  /// then runs on this device's own clock and says so.
  int? _offset;
  late final MetronomeNotifier _metronome;
  late final LiveBeat _beat;
  LiveSession? _session;

  /// The host was there while this page is open. Its beat then goes on when
  /// it is lost; a session that was already left alone does not start again.
  bool _heardHost = false;
  bool _click = false;

  /// The click plays for this page.
  bool _clicking = false;
  bool _showSong = false;
  Timer? _songTimer;
  Timer? _hostCheck;

  @override
  void initState() {
    super.initState();
    _metronome = ref.read(metronomeProvider.notifier);
    _clock = ref.read(serverClockProvider)..addListener(_onClock);
    _beat = LiveBeat(
      nowMs: () => _serverNow,
      play: (beat) {
        _metronome.follow(beat);
        _clicking = true;
      },
    );
    ref.listenManual(liveSessionProvider(widget.sessionId), (_, next) {
      // A connection that fails, or is made again, keeps the beat it had.
      if (next is! AsyncData<LiveSession?>) return;
      final incoming = next.value;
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
      _syncClick();
    }, fireImmediately: true);
    // Stopped by the phone or the browser, not by this page: the chip says so.
    ref.listenManual(metronomeProvider.select((s) => s.isPlaying), (_, plays) {
      if (plays || !_clicking) return;
      _clicking = false;
      _beat.stop();
      setState(() => _click = false);
    });
    // A host that dies sends nothing more: look again now and then. Players
    // who are gone leave the roster the same way.
    _hostCheck = Timer.periodic(const Duration(seconds: 15), (_) {
      _syncClick();
      setState(() {});
    });
  }

  int get _serverNow => _clock.serverNow(_offset ?? 0);

  void _onClock() {
    _offset = _clock.offset ?? _offset;
    _syncClick();
    setState(() {});
  }

  _Link _linkOf(LiveSession session, {required bool offline}) {
    if (!session.isLive) return _Link.ended;
    // Without a network it is not known whether the host is there.
    if (offline || (_clock.failed && _offset != null)) {
      return _Link.reconnecting;
    }
    return session.hostGone(_serverNow) ? _Link.hostOffline : _Link.live;
  }

  /// Whether the host's beat runs on this page.
  bool _plays(LiveSession session) {
    if (!session.isLive) return false;
    _heardHost = _heardHost || !session.hostGone(_serverNow);
    return _heardHost && session.transport.playing && session.transport.hasBeat;
  }

  void _syncClick() {
    final session = _session;
    if (_click && session != null && _plays(session)) {
      _beat.follow(session.transport);
    } else {
      _stopClick();
    }
  }

  void _stopClick() {
    _clicking = false;
    _beat.stop();
    _metronome.unfollow();
  }

  @override
  void dispose() {
    _songTimer?.cancel();
    _hostCheck?.cancel();
    _stopClick();
    _clock.removeListener(_onClock);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(liveSessionProvider(widget.sessionId));
    return session.when(
      skipLoadingOnReload: true,
      skipError: true,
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
    final now = _serverNow;
    final transport = session.transport.at(now);
    final playing = _plays(session);
    final position = playing
        ? livePosition(transport, now)
        : (bar: transport.anchorBar, beat: 0, phase: 0.0);
    final link = _linkOf(session, offline: ref.watch(offlineProvider));
    final gone = link == _Link.hostOffline;
    final beatRow = _BeatRow(
      transport: session.transport,
      nowMs: () => _serverNow,
      playing: playing,
      onBar: () => setState(() {}),
    );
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
    final ended = link == _Link.ended || (gone && !playing);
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
                  ? (playing
                        ? 'Host is offline · the beat goes on'
                        : 'Host is offline')
                  : ended
                  ? 'Host has ended'
                  : link == _Link.reconnecting
                  ? (playing
                        ? 'Reconnecting · the beat goes on'
                        : 'Reconnecting')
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
          if (link == _Link.live)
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
                  beatRow,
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
                              beatRow,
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
                            icon: !ended
                                ? Icons.hourglass_empty
                                : Icons.stop_circle_outlined,
                            iconSize: MonoPulseSpacing.massive,
                            iconColor: context.mp.textSecondary,
                            message: _showSong
                                ? session.song.title
                                : gone
                                ? 'Host is offline'
                                : !ended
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
                  _syncClick();
                },
              ),
              const SizedBox(width: MonoPulseSpacing.md),
              Expanded(
                child: _click && playing
                    ? _syncDot(context, link)
                    : const SizedBox.shrink(),
              ),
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

  /// How well the click can match the host's, as far as this device knows.
  Widget _syncDot(BuildContext context, _Link link) {
    final errorMs = _clock.errorMs;
    final (color, label) = _offset == null
        ? (MonoPulseColors.error, 'May be out of time')
        : link == _Link.reconnecting || errorMs == null || errorMs > _goodMs
        ? (MonoPulseColors.warning, 'Nearly in time')
        : (MonoPulseColors.successGreen, 'In time');
    return Row(
      children: [
        Container(
          width: MonoPulseSpacing.sm,
          height: MonoPulseSpacing.sm,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: MonoPulseSpacing.sm),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MonoPulseTypography.labelMedium.copyWith(
              color: context.mp.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  /// The most the shared clock may be off for "In time". It is the worst case,
  /// half the way to the server and back; the real error is mostly far less.
  static const _goodMs = 50;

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

/// The beat, drawn anew on every frame while it runs. It is the only part of
/// the page that is; [onBar] tells the page of each new bar.
class _BeatRow extends StatefulWidget {
  const _BeatRow({
    required this.transport,
    required this.nowMs,
    required this.playing,
    required this.onBar,
  });

  final LiveTransport transport;
  final int Function() nowMs;
  final bool playing;
  final VoidCallback onBar;

  @override
  State<_BeatRow> createState() => _BeatRowState();
}

class _BeatRowState extends State<_BeatRow>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_onFrame);
  (int, LiveTransport)? _bar;

  (int, LiveTransport) _barNow() {
    final now = widget.nowMs();
    return (livePosition(widget.transport, now).bar, widget.transport.at(now));
  }

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void didUpdateWidget(_BeatRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    _run();
  }

  void _run() {
    // The page has just been built for this bar.
    _bar = widget.playing ? _barNow() : null;
    if (widget.playing == _ticker.isActive) return;
    widget.playing ? _ticker.start() : _ticker.stop();
  }

  void _onFrame(Duration _) {
    setState(() {});
    final bar = _barNow();
    if (bar == _bar) return;
    _bar = bar;
    widget.onBar();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.nowMs();
    final transport = widget.transport.at(now);
    final playing = widget.playing;
    final position = playing
        ? livePosition(transport, now)
        : (bar: transport.anchorBar, beat: 0, phase: 0.0);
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
}
