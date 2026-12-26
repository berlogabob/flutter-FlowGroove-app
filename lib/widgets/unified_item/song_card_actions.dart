import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/api_error.dart';
import '../../models/band.dart';
import '../../models/song.dart';
import '../../models/tuner_launch_context.dart';
import '../../models/user_error.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/metronome_provider.dart';
import '../../providers/permissions_provider.dart';
import '../../screens/songs/components/paste_list/paste_list_flow.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/snackbar.dart';
import '../app_sheet.dart';
import '../confirmation_dialog.dart';
import 'unified_item_model.dart';

/// Which action is pinned on song cards ('practice' default). Persisted.
class SongQuickActionNotifier extends Notifier<String> {
  static const prefsKey = 'songs.quick_action';

  @override
  String build() {
    unawaited(_load());
    return 'practice';
  }

  Future<void> _load() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(prefsKey);
      if (saved != null) state = saved;
    } catch (_) {
      // No prefs backend (first run / tests) — the default stands.
    }
  }

  Future<void> set(String action) async {
    state = action;
    try {
      await (await SharedPreferences.getInstance()).setString(prefsKey, action);
    } catch (_) {
      // Persisting is best-effort; the in-memory choice still applies.
    }
  }
}

/// Provider for the pinned song-card quick action.
final songQuickActionProvider =
    NotifierProvider<SongQuickActionNotifier, String>(
      SongQuickActionNotifier.new,
    );

/// The song-card action set (pinned quick action + overflow menu) shared by
/// every screen that renders songs as unified item cards, so the cards behave
/// identically in the personal and band libraries.
/// Quick-action picker sheet — shared by the song-card overflow and the
/// Settings screen (#129).
Future<void> showQuickActionPicker(BuildContext context, WidgetRef ref) async {
  final current = ref.read(songQuickActionProvider);
  final choice = await showAppSheet<String>(
    context: context,
    builder: (context) => SafeArea(
      child: RadioGroup<String>(
        groupValue: current,
        onChanged: (v) => Navigator.pop(context, v),
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('Quick action'),
              subtitle: Text('Sets what the pinned button on song cards does'),
            ),
            for (final MapEntry(:key, :value)
                in SongCardActions.quickActions.entries)
              RadioListTile<String>(
                value: key,
                title: Text(value.$1),
                secondary: Icon(value.$2),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice != null && choice != current) {
    await ref.read(songQuickActionProvider.notifier).set(choice);
    if (!context.mounted) return;
    final (label, _) = SongCardActions.quickActions[choice]!;
    showAppSnackBar(context, 'Quick action set to $label');
  }
}

mixin SongCardActions<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// Band the songs on this screen belong to; null in the personal library.
  /// Drives where the metronome/tuner persist song changes.
  String? get songActionsBandId => null;

  /// Pinned-quick-action catalog: key → (label, icon).
  /// 'sheet' was removed when tapping the card started opening the Song Page
  /// (its Sheet tab IS the performance sheet) — a saved 'sheet' pref falls
  /// back to 'practice' via the availability check below.
  static const quickActions = <String, (String, IconData)>{
    // av_timer (matches Setlists' metronome action) — not Icons.speed, which is
    // the BPM badge on the same card and read as a duplicate icon. F-010.
    'practice': ('Metronome', Icons.av_timer),
    'tuner': ('Open in Tuner', Icons.tune),
    'spotify': ('Play on Spotify', Icons.play_circle_fill),
    'band': ('Add to band…', Icons.add_to_queue),
  };

  /// Bands the current user may add songs to: band-song create requires the
  /// editor/admin role per Firestore rules, so viewers' bands are excluded
  /// from every "Add to band…" surface instead of failing at save time.
  List<Band> editableBands(List<Band> bands) {
    // appUser (not the raw Firebase user): same uid, and reading it here —
    // including from lazily-built list items — never boots a Firebase stream.
    final uid = ref.read(appUserProvider).value?.uid;
    if (uid == null) return const [];
    return [
      for (final band in bands)
        if (band.adminUids.contains(uid) || band.editorUids.contains(uid)) band,
    ];
  }

  bool _quickActionAvailable(String key, Song song, List<Band> bands) =>
      switch (key) {
        'spotify' => song.spotifyUrl != null,
        'band' => bands.isNotEmpty,
        'practice' || 'tuner' => true,
        // Unknown/retired keys (e.g. a persisted 'sheet') → fall back.
        _ => false,
      };

  void _runQuickAction(String key, Song song, List<Band> bands) {
    switch (key) {
      case 'tuner':
        openInTuner(song);
      case 'spotify':
        unawaited(openSpotify(song));
      case 'band':
        unawaited(pickBandAndAdd(song, bands));
      default:
        openInMetronome(song);
    }
  }

  List<UnifiedItemAction> buildSongActions(
    Song song, {
    required List<Band> bands,
    VoidCallback? onDelete,
  }) {
    // ponytail: chosen action missing on this song (no sheet/Spotify/bands)
    // falls back to Practice rather than an empty slot.
    final targetBands = editableBands(bands);
    var quick = ref.watch(songQuickActionProvider);
    if (!_quickActionAvailable(quick, song, targetBands)) quick = 'practice';
    final (quickLabel, quickIcon) = quickActions[quick]!;
    return [
      IconAction(
        icon: quickIcon,
        tooltip: quickLabel,
        semanticLabel: '$quickLabel for ${song.title}',
        color: MonoPulseColors.accentOrange,
        onPressed: () => _runQuickAction(quick, song, targetBands),
      ),
      // Tools only: content views (performance sheet, Lab) are tabs on the
      // Song Page the card tap opens, so they no longer live in this menu.
      OverflowMenuAction(
        semanticLabel: 'More actions for ${song.title}',
        entries: [
          ('Metronome', Icons.av_timer, () => openInMetronome(song)),
          if (song.spotifyUrl != null)
            (
              'Play on Spotify',
              Icons.play_circle_fill,
              () => openSpotify(song),
            ),
          ('Open in Tuner', Icons.tune, () => openInTuner(song)),
          if (bands.isNotEmpty)
            (
              'Add to band…',
              Icons.add_to_queue,
              () => unawaited(pickBandAndAdd(song, bands)),
            ),
          (
            'Quick action…',
            Icons.push_pin_outlined,
            () {
              unawaited(pickQuickAction());
            },
          ),
          if (onDelete != null) ('Delete', Icons.delete_outline, onDelete),
        ],
        destructiveLast: onDelete != null,
      ),
    ];
  }

  /// Let the user choose which action is pinned on song cards.
  Future<void> pickQuickAction() => showQuickActionPicker(context, ref);

  /// One "Add to band…" entry instead of one per band — opens a picker.
  /// Only bands the user can actually write to are offered.
  Future<void> pickBandAndAdd(Song song, List<Band> bands) async {
    final all = _batch;
    final targetBands = editableBands(bands);
    if (targetBands.isEmpty) return _explainNoEditableBand(bands);
    final uid = ref.read(appUserProvider).value?.uid;
    final currentBandId = songActionsBandId;
    final bandId = await showAppSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MonoPulseSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: MonoPulseSpacing.xs,
                children: [
                  Text(
                    'Add to band…',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  Text(
                    all == null
                        ? 'Choose the band to save "${song.title}" to'
                        : 'Choose the band to save ${all.length} songs to',
                    style: MonoPulseTypography.bodyMedium.copyWith(
                      color: context.mp.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: MonoPulseSpacing.lg),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final band in targetBands)
                    ListTile(
                      leading: const Icon(Icons.groups),
                      title: Text(band.name),
                      subtitle: Text(
                        '${band.memberUids.length} '
                        '${band.memberUids.length == 1 ? 'member' : 'members'}'
                        // Admins are implied; only the narrower role is named.
                        '${band.adminUids.contains(uid) ? '' : " · You're editor"}',
                      ),
                      trailing: band.id == currentBandId
                          ? const Icon(Icons.check)
                          : null,
                      // The songs on this screen are already in it.
                      enabled: band.id != currentBandId,
                      onTap: () => Navigator.pop(context, band.id),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (bandId == null || !mounted) return;
    await _addAllToBand(all ?? [song], bandId, batch: all != null);
  }

  /// The band's songs, or none when they cannot be loaded now.
  Future<List<Song>> _songsIn(String bandId) async {
    final subscription = ref.listenManual(bandSongsProvider(bandId), (_, _) {});
    try {
      return await ref
          .read(bandSongsProvider(bandId).future)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return const [];
    } finally {
      subscription.close();
    }
  }

  /// Asks before putting a song in a band that has it already.
  Future<void> _addAllToBand(
    List<Song> songs,
    String bandId, {
    required bool batch,
  }) async {
    final inBand = {
      for (final song in await _songsIn(bandId)) ...[
        song.id,
        ?song.originalSongId,
      ],
    };
    if (!mounted) return;
    var picked = songs;
    final there = [
      for (final song in songs)
        if (inBand.contains(song.originalSongId ?? song.id)) song,
    ];
    if (there.isNotEmpty) {
      final again = await ConfirmationDialog.showConfirmDialog(
        context,
        title: 'Already in the band',
        message: batch
            ? '${there.length} of ${songs.length} songs are already in the '
                  'band. Add them again?'
            : '"${there.single.title}" is already in the band. Add it again?',
        confirmLabel: 'Add again',
        cancelLabel: batch ? 'Skip' : 'Cancel',
      );
      if (!mounted || (!again && !batch)) return;
      if (!again) {
        picked = [
          for (final song in songs)
            if (!there.contains(song)) song,
        ];
      }
    }
    // All at once: without a connection each one waits by itself.
    final acks = await Future.wait([
      for (final song in picked) _addToBand(song, bandId),
    ]);
    final added = acks.nonNulls.length;
    if (!mounted || (!batch && added == 0)) return;
    final onPhone = acks.contains(WriteAck.queued) ? savedOnPhone : '';
    showAppSnackBar(
      context,
      batch
          ? 'Added $added of ${songs.length} songs to the band$onPhone'
          : 'Added "${songs.single.title}" to band$onPhone',
    );
  }

  /// Null when the song was not added; the reason has been shown.
  Future<WriteAck?> _addToBand(Song song, String bandId) async {
    final user = ref.read(currentUserProvider).value;
    if (user == null) return null;

    try {
      return await awaitOneOfMany(
        ref
            .read(songRepositoryProvider)
            .addSongToBand(
              song: song,
              bandId: bandId,
              contributorId: user.uid,
              contributorName: user.displayName,
            ),
        what: 'Could not add "${song.title}" to the band.',
      );
    } on ApiError catch (e) {
      if (mounted) showAppSnackBar(context, e.message);
    } catch (e, stackTrace) {
      final error = ApiError.fromException(e, stackTrace: stackTrace);
      if (mounted) showAppSnackBar(context, error.message);
    }
    return null;
  }

  Future<void> openSpotify(Song song) async {
    // No canLaunchUrl first: Android 11+ answers false for web links.
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(song.spotifyUrl!),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      // A broken address, or nothing to open it with.
    }
    if (!opened && mounted) {
      showAppSnackBar(context, "Couldn't open Spotify", error: true);
    }
  }

  void openInMetronome(Song song) {
    final metronome = ref.read(metronomeProvider.notifier);
    if (ref.read(metronomeProvider).isPlaying) {
      metronome.stop();
    }
    metronome.loadSongTempo(song, sourceBandId: songActionsBandId);
    context.pushNamed('metronome');
  }

  void openInTuner(Song song) {
    final user = ref.read(currentUserProvider).asData?.value;
    final bandId = songActionsBandId;
    bool canSave() {
      if (!mounted || user == null) return false;
      final auth = ref.read(currentUserProvider);
      final appUser = ref.read(appUserProvider);
      if (auth.isLoading ||
          auth.hasError ||
          appUser.isLoading ||
          appUser.hasError ||
          auth.asData?.value?.uid != user.uid ||
          appUser.asData?.value?.uid != user.uid ||
          !ref.read(canEditProvider)) {
        return false;
      }
      if (bandId == null) return true;
      final bands = ref.read(bandsProvider);
      return !bands.isLoading &&
          !bands.hasError &&
          ref.read(canEditBandProvider(bandId));
    }

    // Offstage library Consumers pause streams while the tuner route is open.
    final container = ProviderScope.containerOf(context, listen: false);
    final authority = [
      container.listen(currentUserProvider, (_, _) {}),
      container.listen(appUserProvider, (_, _) {}),
      if (bandId != null) container.listen(bandsProvider, (_, _) {}),
    ];
    unawaited(
      context
          .pushNamed<void>(
            'tuner',
            extra: TunerLaunchContext(
              song: song,
              bandId: bandId,
              inferBandId: false,
              saveSong: !canSave()
                  ? null
                  : (updatedSong) async {
                      if (!canSave() || updatedSong.id != song.id) {
                        throw UserStateError(
                          'Check your permissions before linking this song',
                        );
                      }
                      // Only the preset: [updatedSong] is the copy from when
                      // the tuner was opened. Band songs are copies — save to
                      // the band copy, not the personal library.
                      await ref
                          .read(songRepositoryProvider)
                          .updateSongFields(
                            song.id,
                            fields: {
                              'defaultTuningPresetId':
                                  updatedSong.defaultTuningPresetId,
                            },
                            uid: user!.uid,
                            bandId: bandId,
                          );
                      if (bandId == null && mounted) {
                        ref.invalidate(songsProvider);
                      }
                    },
            ),
          )
          .whenComplete(() {
            for (final subscription in authority) {
              subscription.close();
            }
          }),
    );
  }

  /// "Paste a list": review pasted lines, then add them to this library
  /// (personal, or the band's when [songActionsBandId] is set).
  Future<void> pasteSongList() async {
    final bandId = songActionsBandId;
    final library =
        (bandId == null
                ? ref.read(songsProvider)
                : ref.read(bandSongsProvider(bandId)))
            .value ??
        const <Song>[];
    var onPhone = false;
    final added = await pasteSongs(
      context: context,
      ref: ref,
      library: library,
      bandId: bandId,
      onQueued: () => onPhone = true,
    );
    if (added == null || !mounted) return;
    showAppSnackBar(context, songsAddedMessage(added.length, onPhone: onPhone));
  }

  /// A viewer in every band (UX audit P1-11): "Add to band…" stays in the
  /// menu and says why it can't add, instead of doing nothing.
  void _explainNoEditableBand(List<Band> bands) {
    if (bands.isEmpty) return;
    showAppSnackBar(
      context,
      'Only band editors can add songs. Ask a band admin to make you an '
      'editor.',
    );
  }

  /// Songs for a batch "Add to band" (Songs list selection, UX audit P3-11);
  /// read by [pickBandAndAdd] while it runs.
  List<Song>? _batch;

  /// Adds every song in [songs] to one band picked in the same sheet.
  Future<void> pickBandAndAddAll(List<Song> songs, List<Band> bands) async {
    if (songs.isEmpty) return;
    _batch = songs;
    try {
      await pickBandAndAdd(songs.first, bands);
    } finally {
      _batch = null;
    }
  }
}
