import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../models/metronome_runtime_state.dart';
import '../models/metronome_state.dart';
import '../providers/auth/auth_provider.dart';
import '../providers/data/data_providers.dart';
import '../providers/data/drum_active_provider.dart';
import '../providers/data/metronome_provider.dart';
import '../providers/permissions_provider.dart';
import '../router/app_router.dart';
import '../theme/mono_pulse_theme.dart';
import '../widgets/app_menu_sheet.dart';
import '../widgets/tools/tool_scaffold.dart';
import '../widgets/tools/tool_transport_bar.dart';
import '../models/song.dart';
import '../models/song_lab.dart';
import '../providers/data/midi_hidden_provider.dart';
import '../providers/metronome_runtime_providers.dart';
import '../providers/wakelock_provider.dart';
import '../repositories/repositories.dart' show SongRepository;
import '../services/analytics_service.dart';
import '../services/power_reliability.dart';
import '../services/save_state.dart';
import '../services/wakelock_controller.dart';
import '../utils/snackbar.dart' show showGlobalSnackBar;
import '../widgets/app_sheet.dart';
import '../widgets/custom_button.dart';
import '../widgets/metronome/backing_sheet.dart';
import '../widgets/metronome/metronome_keyboard_shortcuts.dart';
import '../widgets/metronome/metronome_sheets.dart';
import '../widgets/metronome/reliability_sheet.dart';
import '../widgets/metronome/song_library_block.dart';
import '../widgets/metronome/tempo_control_cluster.dart';
import '../widgets/metronome/time_signature_block.dart';
import '../widgets/practice/launchpad_view.dart';
import 'concert_mode_screen.dart';
import 'songs/models/song_form_data.dart';

/// Metronome Screen - ToolScreenScaffold Migration (Sprint 5)
///
/// Migrated to use ToolScreenScaffold for consistent tool screen structure:
/// - ToolAppBar with back button, title, three dots menu
/// - Main content: Time Signature + Central Tempo Circle
/// - Secondary: Fine Adjustment Buttons
/// - Bottom: Transport Bar + Song Library
/// - Standard PopupMenu for menu items
///
/// Screen Structure (Top to Bottom):
/// 1. ToolAppBar (~56px) - Back arrow, title, three dots menu
/// 2. Time Signature Block (~80-100px) - Accents + beats with +/- buttons
/// 3. Central Tempo Circle (50-60% screen width) - Rotary dial
/// 4. Fine Adjustment Buttons - +1/-1, +5/-5, +10/-10
/// 5. Bottom Transport Bar (64-80px) - Play/Pause, Previous/Next
/// 6. Song Library Block - Compact pill + expanded panel
class MetronomeScreen extends ConsumerStatefulWidget {
  const MetronomeScreen({super.key});

  @override
  ConsumerState<MetronomeScreen> createState() => _MetronomeScreenState();
}

class _MetronomeScreenState extends ConsumerState<MetronomeScreen>
    with WidgetsBindingObserver {
  late final MetronomeNotifier _metronome;
  Timer? _tempoSaveDebounce;

  /// The tempo the user set that is not written yet.
  MetronomeState? _pendingTempo;

  /// Outlives the screen, so a save can finish after the user has left.
  late final ProviderContainer _container;
  bool _reliabilityChecked = false;

  @override
  void initState() {
    super.initState();
    // Once per visit; the route builder re-ran on every router rebuild.
    AnalyticsService.logToolOpened(tool: 'metronome');
    _metronome = ref.read(metronomeProvider.notifier);
    _container = ProviderScope.containerOf(context, listen: false);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_showCutOffNoticeIfNeeded());
    });
  }

  @override
  void dispose() {
    _tempoSaveDebounce?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Debounced: writes the current BPM back to the loaded song once the user
  /// settles on a tempo (tap, dial, or typed). Silent on success; the
  /// explicit ⋮ "Save to …" item remains for everything else.
  void _scheduleTempoAutoSave(bool canEditSource) {
    final state = ref.read(metronomeProvider);
    // A ramp step is practice, not the song's new tempo, also after the ramp
    // stopped on it. A tempo the user set before the ramp still goes out.
    if (state.activeTempoRamp != null ||
        state.bpmSource == BpmSource.tempoRamp) {
      return;
    }
    // Another song came in before the debounce ran out.
    if (_pendingTempo?.activeSong?.id != state.activeSong?.id) _flushTempo();
    _tempoSaveDebounce?.cancel();
    _pendingTempo = null;
    final song = state.activeSong;
    // Playing a setlist is a gig or rehearsal: a tempo nudge there is for
    // tonight, not a new tempo for the song in every setlist and for every
    // bandmate. The explicit ⋮ "Save to …" item still saves it.
    if (!canEditSource || song == null || state.loadedSetlist != null) return;
    if (state.bpm == (song.ourBPM ?? song.originalBPM)) return;
    _pendingTempo = state;
    _tempoSaveDebounce = Timer(const Duration(seconds: 2), _flushTempo);
  }

  /// Writes the pending tempo now.
  void _flushTempo() {
    _tempoSaveDebounce?.cancel();
    final pending = _pendingTempo;
    if (pending == null) return;
    _pendingTempo = null;
    // Not at once: no provider may change while the tree is being torn down.
    scheduleMicrotask(() {
      final live = _container.read(metronomeProvider);
      // Meter changes made since are part of the save, unless the metronome
      // has moved on to another song or tempo.
      final same =
          live.activeSong?.id == pending.activeSong!.id &&
          live.bpm == pending.bpm;
      unawaited(_saveMetronomeToSong(same ? live : pending, silent: true));
    });
  }

  @override
  void deactivate() {
    _flushTempo();
    WidgetsBinding.instance.addPostFrameCallback((_) => _stopSafely());
    super.deactivate();
  }

  void _stopSafely() {
    try {
      _metronome.stop();
    } on Object {
      // The provider (or its Ref) may already be disposed along with its
      // enclosing ProviderScope during teardown; stopping is then a no-op.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The system may end the app before the debounce does.
    if (state != AppLifecycleState.resumed &&
        state != AppLifecycleState.inactive) {
      _flushTempo();
    }
    // Android plays from a foreground service so a concert survives screen-off;
    // stopping here only desyncs the UI from the still-running native engine.
    if (!kIsWeb &&
        defaultTargetPlatform != TargetPlatform.android &&
        (state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached ||
            state == AppLifecycleState.hidden)) {
      _stopSafely();
    }
  }

  /// If the previous playback was ended by the system, say so and open the
  /// fix sheet again (even if the first-run sheet was already seen).
  Future<void> _showCutOffNoticeIfNeeded() async {
    try {
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
      final power = PowerReliability();
      if (!await power.lastRunEndedUnexpectedly() || !mounted) return;
      await showReliabilitySheet(
        context,
        power: power,
        notice: "Last time playback was cut off: your phone's battery manager stopped FlowGroove in the background.",
      );
    } catch (_) {
      // Guidance only; never interrupt the metronome.
    }
  }

  Future<void> _showPowerSetupIfNeeded() async {
    try {
      if (_reliabilityChecked ||
          kIsWeb ||
          defaultTargetPlatform != TargetPlatform.android ||
          ref.read(_activeMidiBackingProvider) == null) {
        return;
      }
      _reliabilityChecked = true;
      final power = PowerReliability();
      if (await power.setupSeen() || !mounted) return;
      await power.markSetupSeen();
      if (!mounted) return;
      await showReliabilitySheet(context, power: power);
    } catch (_) {
      // Optional setup must never interrupt playback on older hosts.
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(metronomeProvider);
    final metronome = ref.watch(metronomeProvider.notifier);
    if (state.activeSong != null) {
      // Pads and live sessions read the loaded copy; pick up section edits.
      void sync(AsyncValue<List<Song>>? _, AsyncValue<List<Song>> next) {
        final active = ref.read(metronomeProvider).activeSong;
        final songs = next.value;
        if (active == null || songs == null) return;
        final updated = withFreshSections(active, songs);
        if (updated != null) metronome.replaceActiveSong(updated);
      }

      final bandId = state.sourceBandId;
      if (bandId == null) {
        ref.listen(songsProvider, sync);
      } else {
        ref.listen(bandSongsProvider(bandId), sync);
      }
    }
    var canEditSource = false;
    if (state.activeSong != null) {
      final userId = ref.watch(firebaseAuthProvider).currentUser?.uid;
      if (state.sourceBandId == null) {
        canEditSource = userId != null && !ref.watch(isDemoUserProvider);
      } else {
        // Canonical band permission (adminUids/editorUids — the same arrays
        // the Firestore rules read), not the ad-hoc members[].role parse
        // that silently defaulted to 'viewer' on docs without roles.
        canEditSource = ref.watch(canEditBandProvider(state.sourceBandId!));
      }
    }

    // A new song needs an account that may write, not a loaded song. It goes
    // to the band only for someone who may edit that band's songs.
    final canCreate = ref.watch(canEditProvider);
    final newSongBandId =
        state.sourceBandId != null &&
            ref.watch(canEditBandProvider(state.sourceBandId!))
        ? state.sourceBandId
        : null;

    // Auto-persist a changed tempo to the loaded song (band-aware, debounced)
    // — a tapped or typed tempo used to evaporate unless the user found the
    // ⋮ "Save to …" item.
    ref.listen(metronomeProvider.select((s) => s.bpm), (prev, next) {
      _scheduleTempoAutoSave(canEditSource);
    });

    ref.listen(metronomeProvider.select((s) => s.isPlaying), (prev, next) {
      if (prev != true && next) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_showPowerSetupIfNeeded());
        });
      }
    });

    return ScreenWakelock(
      controller: ref.watch(wakelockProvider),
      isPlaying: state.isPlaying,
      // From the notifier: in a live session it knows the beat that everyone
      // plays.
      onWebResume: () => ref
          .read(metronomePlaybackClientProvider)
          .resetPhase(ref.read(metronomeProvider.notifier).playbackConfig),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: ToolScreenScaffold(
          title: 'Metronome',
          menuItems: _buildMenuItems(
            context,
            metronome,
            state,
            canEditSource: canEditSource,
            canCreate: canCreate,
            newSongBandId: newSongBandId,
          ),
          mainWidget: MetronomeKeyboardShortcuts(
            child: _MetronomePerformanceSurface(
              bottomInset: MediaQuery.paddingOf(context).bottom,
            ),
          ),
        ),
      ),
    );
  }

  /// Builds items for the bottom-bar Menu sheet.
  ///
  /// Sound / Count-in / Ramp live here instead of on the main screen, so the
  /// metronome stays clean (Mono Pulse: "main window stays clean"). Their
  /// current values are folded into the row labels; Haptics is a live toggle
  /// (`trailing` switch rebuilds in-sheet via Riverpod and does not close the
  /// sheet, so several settings can be flipped in one visit).
  List<AppMenuItem> _buildMenuItems(
    BuildContext context,
    MetronomeNotifier metronome,
    MetronomeState state, {
    required bool canEditSource,
    required bool canCreate,
    required String? newSongBandId,
  }) {
    return [
      // Concert Mode — full-screen stage view (Mono Pulse).
      AppMenuItem(
        icon: Icons.theaters_outlined,
        label: 'Concert Mode',
        onTap: () => Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            builder: (_) => const ConcertModeScreen(),
            fullscreenDialog: true,
          ),
        ),
      ),
      AppMenuItem(
        icon: Icons.graphic_eq,
        label: 'Sound: Click',
        onTap: () => showSoundSheet(context),
      ),
      AppMenuItem(
        icon: Icons.timer_outlined,
        label: state.countInBars > 0
            ? 'Count-in: ${state.countInBars} bars'
            : 'Count-in: Off',
        onTap: () => showCountInSheet(context),
      ),
      AppMenuItem(
        icon: Icons.trending_up,
        label: state.activeTempoRamp != null ? 'Ramp: On' : 'Ramp: Off',
        onTap: () => showRampSheet(context),
      ),
      AppMenuItem(
        icon: state.hapticsEnabled ? Icons.vibration : Icons.mobile_off,
        label: 'Haptics',
        onTap: metronome.toggleHaptics,
        trailing: Consumer(
          builder: (context, ref, _) {
            final enabled = ref.watch(
              metronomeProvider.select((s) => s.hapticsEnabled),
            );
            return Switch(
              value: enabled,
              onChanged: (_) =>
                  ref.read(metronomeProvider.notifier).toggleHaptics(),
            );
          },
        ),
      ),
      // Save to Song (only shown when song is loaded). When the user lacks
      // the band role, tapping explains why instead of a silent grey row.
      if (state.activeSong != null) ...[
        AppMenuItem(
          icon: Icons.edit_outlined,
          label: 'Edit Song',
          onTap: canEditSource
              ? () => _navigateToEditSong(context, state)
              : () => _showErrorSnackBar(
                  context,
                  'Only band editors can change this song',
                ),
        ),
        AppMenuItem(
          icon: Icons.save_outlined,
          label: "Save to '${state.activeSong!.title}'",
          onTap: canEditSource
              ? () => _saveMetronomeToSong(state)
              : () => _showErrorSnackBar(
                  context,
                  'Only band editors can save to this song',
                ),
        ),
      ],
      AppMenuItem(
        icon: Icons.add_circle_outline,
        label: 'Save New Song',
        onTap: canCreate
            ? () => _navigateToSaveSong(context, state, newSongBandId)
            : null,
      ),
    ];
  }

  /// Save [from]'s tempo and meter to its song. [silent] is the debounced
  /// auto-save path: no success toast, errors still surface. It may run after
  /// the screen is gone, so it reads through [_container], not `ref`.
  Future<void> _saveMetronomeToSong(
    MetronomeState from, {
    bool silent = false,
  }) async {
    if (_container.read(isDemoUserProvider)) return;
    if (!silent) {
      _tempoSaveDebounce?.cancel();
      _pendingTempo = null;
    }

    void report(String message, {required bool error}) {
      if (!mounted) {
        // The auto-save often ends after the user has left: the root
        // messenger keeps the failure visible instead of dropping it.
        showGlobalSnackBar(message, error: error);
      } else if (error) {
        _showErrorSnackBar(context, message);
      } else {
        _showSuccessSnackBar(context, message);
      }
    }

    final song = from.activeSong;
    if (song == null) {
      if (!silent) report('No song loaded', error: true);
      return;
    }
    final user = _container.read(firebaseAuthProvider).currentUser;
    if (user == null) {
      if (!silent) report('Not signed in', error: true);
      return;
    }

    final updatedSong = song.copyWith(
      accentBeats: from.accentBeats,
      regularBeats: from.regularBeats,
      beatModes: from.beatModes,
      ourBPM: from.bpm,
      updatedAt: DateTime.now(),
    );
    if (_container.read(metronomeProvider).activeSong?.id == song.id) {
      _metronome.replaceActiveSong(updatedSong);
    }

    final repository = _container.read(songRepositoryProvider);
    final bandId = from.sourceBandId;
    final result = await _container
        .read(savesProvider.notifier)
        .save(
          account: user.uid,
          id: 'tempo-${song.id}',
          what: 'Tempo of "${song.title}"',
          text: '${from.bpm} BPM',
          write: () async {
            final toWrite = await _rebaseOnLatest(
              repository,
              updatedSong,
              bandId: bandId,
              uid: user.uid,
            );
            await (bandId != null
                ? repository.updateBandSong(toWrite, bandId)
                : repository.updateSong(toWrite, uid: user.uid));
          },
        );
    if (result.state == SaveState.notSaved) {
      report(result.message, error: true);
      return;
    }
    if (result.state == SaveState.synced) {
      await _refreshSavedRevision(
        repository,
        updatedSong,
        bandId: bandId,
        uid: user.uid,
      );
    }
    if (silent) return;
    report(
      result.state == SaveState.synced
          ? "Saved metronome settings to '${updatedSong.title}'"
          : result.message,
      error: false,
    );
  }

  /// The song as stored now, with only this screen's fields (tempo, meter,
  /// beat grid) applied on top.
  ///
  /// The save writes a whole song document. [updated] is the copy that was
  /// loaded into the metronome, possibly long ago, so writing it as is put
  /// back the notes, sections, links and key from that moment and erased
  /// whatever a bandmate (or this user on another device) saved since.
  Future<Song> _rebaseOnLatest(
    SongRepository repository,
    Song updated, {
    required String? bandId,
    required String uid,
  }) async {
    try {
      final latest = await _latest(repository, updated.id, bandId, uid);
      if (latest == null) return updated;
      return latest.copyWith(
        accentBeats: updated.accentBeats,
        regularBeats: updated.regularBeats,
        beatModes: updated.beatModes,
        ourBPM: updated.ourBPM,
        updatedAt: updated.updatedAt,
      );
    } on Object {
      return updated;
    }
  }

  /// The stored song: from the server, or from the list on this phone when the
  /// server does not answer in time. Until this ends nothing is stored.
  Future<Song?> _latest(
    SongRepository repository,
    String id,
    String? bandId,
    String uid,
  ) async {
    List<Song> songs;
    try {
      songs =
          await (bandId != null
                  ? repository.getBandSongs(bandId)
                  : repository.getSongs(uid))
              .timeout(const Duration(seconds: 3));
    } on Object {
      final onPhone = bandId != null
          ? bandSongsProvider(bandId)
          : songsProvider;
      songs = _container.exists(onPhone)
          ? _container.read(onPhone).value ?? const []
          : const [];
    }
    return songs.where((song) => song.id == id).firstOrNull;
  }

  /// A save writes a new commit; the loaded copy must carry its id or the next
  /// save (any later tempo change) is rejected as "changed in another session".
  Future<void> _refreshSavedRevision(
    SongRepository repository,
    Song saved, {
    required String? bandId,
    required String uid,
  }) async {
    try {
      final fresh = await _latest(repository, saved.id, bandId, uid);
      final active = _container.read(metronomeProvider).activeSong;
      if (fresh == null || active == null || active.id != saved.id) return;
      _metronome.replaceActiveSong(
        active.copyWith(
          latestCommitId: fresh.latestCommitId,
          libraryBaseRevision: fresh.libraryBaseRevision,
        ),
      );
    } on Object {
      // Best effort: the next save surfaces a real conflict honestly.
    }
  }

  void _showSuccessSnackBar(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: MonoPulseColors.accentOrange,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
        ),
      ),
    );
  }

  void _showErrorSnackBar(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: MonoPulseColors.error,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MonoPulseRadius.medium),
        ),
      ),
    );
  }

  void _navigateToSaveSong(
    BuildContext context,
    MetronomeState state,
    String? bandId,
  ) {
    context.goAddSong(
      bandId: bandId,
      initialFormData: SongFormData(
        ourBpm: state.bpm.toString(),
        accentBeats: state.accentBeats,
        regularBeats: state.regularBeats,
        beatModes: state.beatModes.map(List.of).toList(growable: false),
      ),
    );
  }

  void _navigateToEditSong(BuildContext context, MetronomeState state) {
    final song = state.activeSong;
    if (song == null) return;
    // A setlist can play the song in its own key/BPM (P1-4): the queued copy
    // carries those, so the editor must load the stored song by id instead.
    final gigCopy =
        state.loadedSetlist?.effectiveItems.any(
          (item) => item.songId == song.id && item.hasGigOverride,
        ) ??
        false;

    context.pushNamed(
      'song',
      pathParameters: {'id': song.id},
      queryParameters: {'tab': 'edit', 'bandId': ?state.sourceBandId},
      extra: gigCopy
          ? null
          : (state.sourceBandId == null
                ? song
                : {'song': song, 'bandId': state.sourceBandId}),
    );
  }
}

final _activeMidiBackingProvider = Provider<SongLabEntry?>((ref) {
  // Native iOS keeps the old path; Android and web use the shared transport.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) return null;
  final state = ref.watch(_songContext);
  final song = state.activeSong;
  if (song == null || ref.watch(authStateProvider).value == null) return null;
  final entries = ref
      .watch(labEntriesProvider((song.id, state.sourceBandId)))
      .value;
  final hidden = ref.watch(midiHiddenProvider);
  for (final entry in entries ?? <SongLabEntry>[]) {
    if (entry.type == LabEntryType.midi &&
        entry.midiSong?.fileUrl != null &&
        !hidden.contains(entry.id)) {
      return entry;
    }
  }
  return null;
});

/// Adaptive metronome layout (Mono Pulse audit A6).
///
/// Portrait: a centered, max-width, scrollable column — phone fills the width,
/// web/tablet centers with gutters. Landscape: the dial moves to the left and
/// the beat map / transport / tools / library stack on the right, so the dial
/// no longer clips under the app bar on short heights.
class _MetronomePerformanceSurface extends ConsumerWidget {
  const _MetronomePerformanceSurface({required this.bottomInset});

  final double bottomInset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(_activeMidiBackingProvider) != null) {
      return const _MetronomeSongLibrary();
    }
    return OrientationBuilder(
      builder: (context, orientation) => orientation == Orientation.landscape
          ? _MetronomeLandscape(bottomInset: bottomInset)
          : _MetronomePortrait(bottomInset: bottomInset),
    );
  }
}

class _MetronomePortrait extends StatelessWidget {
  const _MetronomePortrait({required this.bottomInset});

  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final horizontalPadding = MediaQuery.sizeOf(context).width < 375
        ? MonoPulseSpacing.md
        : MonoPulseSpacing.lg;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            MonoPulseSpacing.sm,
            horizontalPadding,
            bottomInset + MonoPulseSpacing.md,
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TimeSignatureBlock(),
              SizedBox(height: MonoPulseSpacing.sm),
              TempoControlCluster(),
              SizedBox(height: MonoPulseSpacing.md),
              _MetronomeTransport(),
              SizedBox(height: MonoPulseSpacing.md),
              _MetronomeSongLibrary(),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetronomeLandscape extends StatelessWidget {
  const _MetronomeLandscape({required this.bottomInset});

  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: MonoPulseSpacing.lg,
        vertical: MonoPulseSpacing.sm,
      ),
      child: Row(
        children: [
          // Left: the dial, scaled to fit the available height.
          const Expanded(
            child: Center(
              child: SingleChildScrollView(child: TempoControlCluster()),
            ),
          ),
          const SizedBox(width: MonoPulseSpacing.xl),
          // Right: beat map, transport, tools, library.
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: bottomInset),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TimeSignatureBlock(),
                  SizedBox(height: MonoPulseSpacing.sm),
                  _MetronomeTransport(),
                  SizedBox(height: MonoPulseSpacing.md),
                  _MetronomeSongLibrary(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Backing tracks without a song. A class of its own, so that the every-button
/// test tells it from the menu sheet.
class _PickSongFirstSheet extends StatelessWidget {
  const _PickSongFirstSheet();

  @override
  Widget build(BuildContext context) => const SafeArea(
    child: ListTile(
      title: Text(
        'Pick a song first, then add a MIDI file or drum pattern to it',
      ),
    ),
  );
}

class _MetronomeSongLibrary extends ConsumerWidget {
  const _MetronomeSongLibrary();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(_songContext);
    final active = ref.watch(drumActiveProvider);

    void onPressed() {
      showAppSheet<void>(
        context: context,
        builder: (_) => state.activeSong == null
            ? const _PickSongFirstSheet()
            : BackingSheet(
                songId: state.activeSong!.id,
                bandId: state.sourceBandId,
              ),
      );
    }

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [SongLibraryBlock(), LiveHostBar(hasBacking: false)],
      );
    }

    final entry = ref.watch(_activeMidiBackingProvider);
    final backingButton = Tooltip(
      message: 'Backing tracks',
      child: active == null
          ? CustomButton(
              icon: Icons.album_outlined,
              label: 'Backing tracks',
              onPressed: onPressed,
              variant: ButtonVariant.outline,
            )
          : FilledButton.icon(
              icon: const Icon(Icons.album_outlined),
              label: Text('Drums · $active'),
              onPressed: onPressed,
            ),
    );
    if (entry != null) {
      return LaunchpadView(
        key: ValueKey(entry.id),
        entry: entry,
        sections: state.activeSong!.sections,
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TimeSignatureBlock(),
            const SizedBox(height: MonoPulseSpacing.sm),
            const TempoControlCluster(),
            const SizedBox(height: MonoPulseSpacing.md),
            const SongLibraryBlock(),
            const SizedBox(height: MonoPulseSpacing.md),
            backingButton,
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SongLibraryBlock(),
        const LiveHostBar(hasBacking: false),
        const SizedBox(height: MonoPulseSpacing.sm),
        backingButton,
      ],
    );
  }
}

class _MetronomeTransport extends ConsumerWidget {
  const _MetronomeTransport();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(_transportState);
    final metronome = ref.read(metronomeProvider.notifier);
    final hasSetlist = state.loadedSetlist != null;

    return ToolTransportBar(
      isPlaying: state.isPlaying,
      onPlayPause: metronome.toggle,
      showNavigation: hasSetlist,
      onPrevious: state.canGoToPreviousSetlistSong
          ? metronome.previousSetlistSong
          : null,
      onNext: state.canGoToNextSetlistSong ? metronome.nextSetlistSong : null,
      margin: EdgeInsets.zero,
    );
  }
}

// The two providers below hold the few metronome fields their widgets read.
// The whole state changes on every click tick, which rebuilt the song block,
// the launchpad under it and the transport row up to 12 times a second. Kept
// at the end of the file: design specs anchor to line numbers above.
final _songContext = Provider(
  (ref) => ref.watch(
    metronomeProvider.select(
      (m) => (activeSong: m.activeSong, sourceBandId: m.sourceBandId),
    ),
  ),
);

final _transportState = Provider(
  (ref) => ref.watch(
    metronomeProvider.select(
      (m) => (
        loadedSetlist: m.loadedSetlist,
        isPlaying: m.isPlaying,
        canGoToPreviousSetlistSong: m.canGoToPreviousSetlistSong,
        canGoToNextSetlistSong: m.canGoToNextSetlistSong,
      ),
    ),
  ),
);
