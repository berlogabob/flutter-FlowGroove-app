import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/event_access.dart';
import '../../models/gig_override.dart';
import '../../models/lineup.dart';
import '../../models/setlist.dart';
import '../../models/song.dart';
import '../../providers/auth/auth_provider.dart';
import '../../providers/data/data_providers.dart';
import '../../providers/data/metronome_provider.dart';
import '../../providers/permissions_provider.dart';
import '../../repositories/setlist_repository.dart';
import '../../services/export/pdf_service.dart';
import '../../services/export/setlist_export_sheet.dart';
import '../../services/export/setlist_share.dart';
import '../../theme/mono_pulse_theme.dart';
import '../../utils/confirmed_write.dart';
import '../../utils/ics_export.dart';
import '../../utils/setlist_actions.dart';
import '../../utils/snackbar.dart';
import '../../utils/user_message.dart';
import '../../widgets/app_menu_sheet.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/error_banner.dart';
import '../../widgets/event_suggestions_inbox.dart';
import '../../widgets/live/live_now_card.dart';
import '../../widgets/loading_indicator.dart';
import '../../widgets/menu_items_scope.dart';
import '../../widgets/setlist_break_row.dart';
import '../../widgets/setlist_song_row.dart';
import '../concert_mode_screen.dart';
import 'both_changed_message.dart';
import 'create_setlist_screen.dart' show SetlistStorageScope;
import 'event_kit_editor_screen.dart';
import 'gig_override_sheet.dart';
import '../../services/analytics_service.dart';

/// Read-only detail view for a setlist (P1-7 fix).
///
/// Reached by tapping a setlist card on the Setlists tab. Previously a tap
/// opened `CreateSetlistScreen` directly in edit mode ('Edit Setlist', drag
/// handles, Save Changes) — one accidental tap away from an edit, and a dead
/// end for read-only members. This screen shows the setlist's songs without
/// any edit affordances; 'Edit' (app bar action, hidden for read-only users)
/// is now a deliberate, separate step.
class SetlistViewScreen extends ConsumerWidget {
  const SetlistViewScreen({
    required this.setlist,
    super.key,
    this.bandId,
    this.storageScope = SetlistStorageScope.personal,
  });

  /// The setlist to display. Null while `SetlistRouteResolver` (in
  /// app_router.dart) is still resolving the live setlist and has no
  /// navigation-time snapshot to fall back to.
  final Setlist? setlist;
  final String? bandId;
  final SetlistStorageScope storageScope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final setlist = this.setlist;
    if (setlist == null) {
      return const Scaffold(body: Center(child: LoadingIndicator()));
    }

    // Band setlists need the band editor/admin role (rules enforce the
    // adminUids/editorUids arrays); the app-wide gate only filters demo users
    // and would show Edit/Event-kit to plain band viewers.
    final canEdit = bandId == null
        ? ref.watch(canEditProvider)
        : ref.watch(canEditBandProvider(bandId!));

    // Event-kit access is NOT band membership. A claimed sound engineer has
    // rules permission to write the stage plot while being no kind of band
    // editor, so gating the entry on canEdit hid the door the rules already
    // opened. Members keep every area, exactly as before.
    final eventPerms = bandId == null
        ? null
        : ref.watch(eventPermissionsProvider((bandId!, setlist.id)));
    // Loading is the third answer: treat unknown as "not a member" so the
    // inbox does not flash a members-only query for a guest on every open.
    final isMember = bandId == null || (eventPerms?.isMember ?? false);
    final canOpenEventKit = bandId == null
        ? canEdit
        : (eventPerms?.isMember ?? false) ||
              canViewArea(eventPerms?.access ?? const {}, EventArea.stage) ||
              canViewArea(eventPerms?.access ?? const {}, EventArea.rider);
    // A guest's copy is already hydrated from the scoped event payload by
    // SetlistRouteResolver — one owner for "which Setlist". This screen only
    // decides which songs, and setlistSongsProvider routes a guest to the same
    // payload rather than to the band's song collection.
    final activeSongId = ref.watch(metronomeProvider).activeSong?.id;
    final songsAsync = bandId == null
        ? ref.watch(songsProvider)
        : ref.watch(setlistSongsProvider((bandId!, setlist.id)));

    // Event Kit reads the LIVE setlist (the constructor arg is a
    // navigation-time snapshot; the editor autosaves, and this keeps the
    // summary current after popping back). A guest has no live stream — their
    // copy is a snapshot by design — and the streams below simply yield
    // nothing for them, so the passed-in setlist stands.
    final liveSetlist =
        (bandId == null
                ? ref.watch(setlistsProvider).value
                : ref.watch(bandSetlistsProvider(bandId!)).value)
            ?.where((s) => s.id == setlist.id)
            .firstOrNull ??
        setlist;

    // Publishes into the shell's bottom bar (this is a pushed branch child):
    // the title slot shows the setlist name (bar becomes [← Back] [name] [⋮]);
    // Open in Metronome / Share / Export to PDF — read actions for everyone —
    // and the editor-only Edit / Event kit live in the Menu sheet.
    return MenuScopePublisher(
      data: MenuScopeData(
        title: setlist.name,
        items: [
          AppMenuItem(
            icon: Icons.av_timer,
            label: 'Open in Metronome',
            onTap: () => _openInMetronome(context, ref, liveSetlist),
          ),
          AppMenuItem(
            icon: Icons.theaters_outlined,
            label: 'Concert mode',
            onTap: () => _openConcertMode(context, ref, liveSetlist),
          ),
          AppMenuItem(
            icon: Icons.share_outlined,
            label: 'Share',
            onTap: () => _share(context, ref, liveSetlist),
          ),
          AppMenuItem(
            icon: Icons.picture_as_pdf_outlined,
            label: 'Export to PDF',
            onTap: () => _exportPdf(context, ref, liveSetlist),
          ),
          if (liveSetlist.eventDateTime != null)
            AppMenuItem(
              icon: Icons.calendar_month,
              label: 'Add to calendar',
              onTap: () => _addToCalendar(context, liveSetlist),
            ),
          if (canEdit)
            AppMenuItem(
              icon: Icons.edit_outlined,
              label: 'Edit Setlist',
              // Carry the scope through: the editor decides which collection to
              // save to from these, and without them a band setlist is written
              // to the personal one — where the list then hides it, because it
              // filters out entries with a bandId. The save looks like it
              // worked and the edit is simply gone.
              onTap: () => context.pushNamed(
                'edit-setlist',
                pathParameters: {'id': setlist.id},
                queryParameters: {
                  'bandId': ?bandId,
                  'scope': storageScope.name,
                },
                extra: setlist,
              ),
            ),
          if (canOpenEventKit)
            AppMenuItem(
              icon: Icons.theater_comedy_outlined,
              label: 'Event kit',
              onTap: () => _openEventKit(
                context,
                liveSetlist,
                eventPerms?.access ??
                    {for (final a in EventArea.all) a: EventAccessLevel.edit},
                isMember: eventPerms?.isMember ?? true,
                ownerUid: bandId == null
                    ? ref.read(currentUserProvider).value?.uid
                    : null,
              ),
            ),
        ],
      ),
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: songsAsync.when(
            data: (songs) => _buildBody(
              context,
              ref,
              liveSetlist,
              songs,
              activeSongId: activeSongId,
              canEdit: canEdit,
              isMember: isMember,
              ownerUid: bandId == null
                  ? ref.watch(currentUserProvider).value?.uid
                  : null,
            ),
            loading: () => const LoadingIndicator(),
            // A failed songs load shouldn't block the setlist details from
            // showing; song rows just fall back to "unavailable".
            error: (_, _) => _buildBody(
              context,
              ref,
              liveSetlist,
              const [],
              activeSongId: activeSongId,
              canEdit: canEdit,
              isMember: isMember,
              loadFailed: true,
              ownerUid: bandId == null
                  ? ref.watch(currentUserProvider).value?.uid
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addToCalendar(BuildContext context, Setlist live) async {
    if (!await shareGigIcs(live) && context.mounted) {
      showAppSnackBar(context, 'Could not create calendar file');
    }
  }

  void _openEventKit(
    BuildContext context,
    Setlist live,
    Map<String, String> access, {
    required bool isMember,
    String? ownerUid,
  }) {
    // rootNavigator: cover the shell so its bottom bar doesn't stack under the
    // editor's own bar (the double-bar bug).
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => EventKitEditorScreen(
          setlist: live,
          bandId: bandId,
          access: access,
          isMember: isMember,
          ownerUid: ownerUid,
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    Setlist setlist,
    List<Song> allSongs, {
    required String? activeSongId,
    required bool canEdit,
    required bool isMember,
    String? ownerUid,
    bool loadFailed = false,
  }) {
    final songsById = {for (final song in allSongs) song.id: song};
    final items = setlist.effectiveItems;
    final lineup = peopleById(setlist.eventKit?.people ?? const []);

    // What guests asked for. Band-side only — the rules make the subcollection
    // members-only, and a guest sees their own through the event payload. It
    // renders nothing when there is nothing to answer.
    final inbox = isMember && (bandId != null || ownerUid != null)
        ? EventSuggestionsInbox(
            bandId: bandId,
            ownerUid: ownerUid,
            setlistId: setlist.id,
            canResolve: canEdit,
          )
        : const SizedBox.shrink();
    // Join live, when someone in the band hosts this event right now.
    final liveNow = bandId != null
        ? LiveNowCard(setlistId: setlist.id)
        : const SizedBox.shrink();
    // A guest without a network reads the copy kept on this device.
    final guestEvent =
        bandId != null &&
            isEventGuestOf(ref.watch(bandsProvider).value, bandId!) == true
        ? eventViewProvider((bandId!, setlist.id))
        : null;
    final copyNote = guestEvent == null
        ? null
        : ref.watch(guestEvent).value?.copyNote;
    final copyBanner = copyNote == null
        ? const SizedBox.shrink()
        : ErrorBanner(
            message: copyNote,
            style: ErrorBannerStyle.inline,
            onRetry: () => ref.invalidate(guestEvent!),
            showRetry: true,
          );

    if (items.isEmpty && (setlist.eventKit?.isEmpty ?? true)) {
      return ListView(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        children: [
          copyBanner,
          liveNow,
          if (bandId == null) inbox,
          const EmptyState(
            icon: Icons.music_note,
            message: 'No songs in this setlist',
          ),
        ],
      );
    }

    // Number songs per section — the counter resets after each break, matching
    // a real printed setlist where each section restarts at 1.
    var songNumber = 0;
    final numbers = <int>[];
    for (final item in items) {
      if (item.isBreak) {
        numbers.add(-1);
        songNumber = 0;
      } else {
        numbers.add(songNumber++);
      }
    }

    final hasNotice =
        loadFailed ||
        items.any(
          (item) => !item.isBreak && !songsById.containsKey(item.songId),
        );
    return ListView.builder(
      padding: const EdgeInsets.all(MonoPulseSpacing.lg),
      // Leading inbox and, when needed, an unavailable-songs notice.
      itemCount: items.length + 1 + (hasNotice ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == 0) {
          // The screen a musician opens at the gig: its main action is a
          // visible button, not a row behind Menu. The bar keeps the name.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              copyBanner,
              liveNow,
              inbox,
              if (items.any((item) => !item.isBreak))
                Padding(
                  padding: const EdgeInsets.only(bottom: MonoPulseSpacing.md),
                  child: FilledButton.icon(
                    onPressed: () => _openInMetronome(context, ref, setlist),
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Perform'),
                  ),
                ),
            ],
          );
        }
        if (hasNotice && index == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: MonoPulseSpacing.xs),
                child: Text(
                  loadFailed
                      ? 'Could not load songs. Try again later.'
                      : 'Some songs are unavailable in the current library.',
                ),
              ),
              if (!loadFailed && canEdit)
                Padding(
                  padding: const EdgeInsets.only(bottom: MonoPulseSpacing.md),
                  child: TextButton(
                    onPressed: () => context.pushNamed(
                      'edit-setlist',
                      pathParameters: {'id': setlist.id},
                      queryParameters: {
                        'bandId': ?bandId,
                        'scope': storageScope.name,
                      },
                      extra: setlist,
                    ),
                    child: const Text(
                      'Use Menu → Edit Setlist to review these entries.',
                    ),
                  ),
                )
              else
                const SizedBox(height: MonoPulseSpacing.md),
            ],
          );
        }
        final itemIndex = index - 1 - (hasNotice ? 1 : 0);
        final item = items[itemIndex];
        if (item.isBreak) {
          return SetlistBreakRow(
            breakType: item.breakType,
            label: item.breakLabel,
          );
        }
        final stored = songsById[item.songId];
        // As this gig plays it: the entry's own key/BPM over the song's.
        final song = stored == null ? null : item.applyGigOverride(stored);
        return SetlistSongRow(
          index: numbers[itemIndex],
          song: song,
          savedTitle: item.songTitle,
          savedArtist: item.songArtist,
          loadFailed: loadFailed,
          performers: performerLabel(item.performerIds, lineup),
          trailing: song == null
              ? null
              : _badgesFor(
                  context,
                  ref,
                  song,
                  overridden: item.hasGigOverride,
                  onEditGig: canEdit && !loadFailed
                      ? () => _editGigOverride(context, ref, setlist, item)
                      : null,
                ),
          isCurrent: song?.id == activeSongId,
          onTap: song == null ? null : () => _openSong(context, song),
        );
      },
    );
  }

  /// Key/BPM badges shown when the row's song resolves. Mirrors the
  /// editable rows in `CreateSetlistScreen`.
  Widget _badgesFor(
    BuildContext context,
    WidgetRef ref,
    Song song, {
    required bool overridden,
    VoidCallback? onEditGig,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          button: true,
          label: 'Play ${song.title}',
          child: Material(
            color: MonoPulseColors.accentOrange,
            child: InkWell(
              onTap: () {
                ref
                    .read(metronomeProvider.notifier)
                    .loadSongTempo(song, sourceBandId: bandId);
                context.pushNamed('metronome');
              },
              child: const SizedBox(
                width: 48,
                height: 48,
                child: Icon(Icons.play_arrow, color: MonoPulseColors.charcoal),
              ),
            ),
          ),
        ),
        const SizedBox(width: MonoPulseSpacing.sm),
        SetlistKeyBpmSlots(
          songKey: song.ourKey,
          bpm: song.ourBPM,
          overridden: overridden,
          onTap: onEditGig,
        ),
      ],
    );
  }

  /// Per-gig key/BPM for one entry (UX audit P1-4): the sheet starts from the
  /// stored song, and the result is written onto the setlist entry only.
  Future<void> _editGigOverride(
    BuildContext context,
    WidgetRef ref,
    Setlist setlist,
    SetlistItem item,
  ) async {
    Song? song;
    await _withSongs(context, ref, setlist, (songs) async {
      song = songs.where((s) => s.id == item.songId).firstOrNull;
    });
    final found = song;
    if (found == null || !context.mounted) return;
    final result = await showGigOverrideSheet(
      context: context,
      song: found,
      keyOverride: item.keyOverride,
      bpmOverride: item.bpmOverride,
    );
    if (result == null || !context.mounted) return;
    if (result.key == item.keyOverride && result.bpm == item.bpmOverride) {
      return;
    }
    // The setlist as it was when the sheet opened: only the difference is
    // saved, so what a bandmate did behind the sheet stays.
    await _saveGigOverride(
      context,
      repository: ref.read(setlistRepositoryProvider),
      uid: ref.read(currentUserProvider).value?.uid,
      original: setlist.copyWith(bandId: bandId),
      item: item,
      songTitle: found.title,
      key: result.key,
      bpm: result.bpm,
    );
  }

  /// Writes one entry's gig key and BPM and says where the change is. Undo is
  /// the same save with the values it had before.
  Future<void> _saveGigOverride(
    BuildContext context, {
    required SetlistRepository repository,
    required String? uid,
    required Setlist original,
    required SetlistItem item,
    required String songTitle,
    required String? key,
    required int? bpm,
    bool isUndo = false,
  }) async {
    final edited = original.withItemGigOverride(item.id, key: key, bpm: bpm);
    final write = repository.saveSetlistEdit(
      edited,
      original: original,
      uid: uid,
    );
    final ack = await awaitSetlistWrite(
      context,
      write,
      failed: 'Could not save.',
    );
    if (ack == null) return;
    var bothChangedFields = const <String>{};
    if (ack == WriteAck.confirmed) {
      final (:saved, :bothChanged) = await write;
      if (saved.effectiveItems.every((i) => i.id != item.id)) {
        if (!context.mounted) return;
        showAppSnackBar(
          context,
          '$songTitle was removed from the setlist meanwhile.',
        );
        return;
      }
      bothChangedFields = bothChanged;
    }
    unawaited(
      AnalyticsService.logGigOverrideSet(
        isBand: bandId != null,
        hasKey: key != null,
        hasBpm: bpm != null,
      ),
    );
    if (!context.mounted) return;
    final said = bothChangedFields.isNotEmpty
        ? '$songTitle: ${bothChangedMessage(bothChangedFields)}'
        : key == null && bpm == null
        ? "$songTitle: back to the song's key and BPM"
        : '$songTitle: key and BPM set for this gig';
    showAppSnackBar(
      context,
      '$said${savedNote(ack)}',
      actionLabel: isUndo ? null : 'Undo',
      analyticsAction: isUndo ? null : 'gig_override',
      onAction: isUndo
          ? null
          : () => _saveGigOverride(
              context,
              repository: repository,
              uid: uid,
              original: edited,
              item: item,
              songTitle: songTitle,
              key: item.keyOverride,
              bpm: item.bpmOverride,
              isUndo: true,
            ),
    );
  }

  /// Opens the tapped song's Song Page on the Sheet tab (explicit — the
  /// page defaults to Edit, but on a setlist you usually want to play it),
  /// band-scoped when this is a band setlist (bandId targets the band's
  /// copy — see BandSongsScreen).
  void _openSong(BuildContext context, Song song) {
    context.pushNamed(
      'song',
      pathParameters: {'id': song.id},
      queryParameters: {'tab': 'sheet', 'bandId': ?bandId},
      extra: bandId == null ? song : {'song': song, 'bandId': bandId},
    );
  }

  /// The setlist's songs in `songIds` order. The band-songs provider is
  /// autoDispose, so awaiting `.future` (rather than a cold `.value` read)
  /// avoids the "disposed during loading" empty result (#80).
  Future<List<Song>> _resolveSongs(WidgetRef ref, Setlist setlist) async {
    // Same split as the build method: a guest has no access to the band's song
    // collection, so their copies come from the scoped event payload.
    final List<Song> allSongs;
    if (bandId == null) {
      allSongs = await ref.read(songsProvider.future);
    } else if (isEventGuestOf(ref.read(bandsProvider).value, bandId!) == true) {
      allSongs = await ref.read(
        eventGuestSongsProvider((bandId!, setlist.id)).future,
      );
    } else {
      allSongs = await ref.read(bandSongsProvider(bandId!).future);
    }
    final songsById = {for (final song in allSongs) song.id: song};
    return setlist.songIds
        .map((id) => songsById[id])
        .whereType<Song>()
        .toList();
  }

  Future<void> _withSongs(
    BuildContext context,
    WidgetRef ref,
    Setlist setlist,
    Future<void> Function(List<Song> songs) use,
  ) => withSetlistSongs(
    context,
    load: () => _resolveSongs(ref, setlist),
    reload: () {
      if (bandId == null) {
        ref.invalidate(songsProvider);
      } else {
        ref.invalidate(bandSongsProvider(bandId!));
        ref.invalidate(eventGuestSongsProvider((bandId!, setlist.id)));
      }
    },
    use: use,
  );

  /// Mirrors `SetlistsListScreen._openInMetronome`: loads the current songs,
  /// hands them to the metronome queue, and pushes the metronome screen.
  Future<void> _openInMetronome(
    BuildContext context,
    WidgetRef ref,
    Setlist setlist,
  ) async {
    await _withSongs(context, ref, setlist, (songs) async {
      if (!context.mounted) return;
      final loaded = ref
          .read(metronomeProvider.notifier)
          .loadSetlistQueue(
            setlist,
            availableSongs: songs,
            sourceBandId: bandId,
          );
      if (!loaded) {
        showAppSnackBar(
          context,
          'This setlist is empty or has unavailable songs.',
        );
        return;
      }
      unawaited(
        AnalyticsService.logSetlistPerformed(
          isBand: bandId != null,
          songCount: songs.length,
        ),
      );
      await context.pushNamed('metronome');
    });
  }

  Future<void> _openConcertMode(
    BuildContext context,
    WidgetRef ref,
    Setlist setlist,
  ) async {
    await _withSongs(context, ref, setlist, (songs) async {
      if (!context.mounted) return;
      final loaded = ref
          .read(metronomeProvider.notifier)
          .loadSetlistQueue(
            setlist,
            availableSongs: songs,
            sourceBandId: bandId,
          );
      if (!loaded) {
        showAppSnackBar(
          context,
          'This setlist is empty or has unavailable songs.',
        );
        return;
      }
      await Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute<void>(
          builder: (_) => const ConcertModeScreen(),
          fullscreenDialog: true,
        ),
      );
    });
  }

  Future<void> _share(
    BuildContext context,
    WidgetRef ref,
    Setlist setlist,
  ) async {
    await _withSongs(context, ref, setlist, (songs) async {
      if (!context.mounted) return;
      shareSetlistLinks(context, setlist, songs);
    });
  }

  Future<void> _exportPdf(
    BuildContext context,
    WidgetRef ref,
    Setlist setlist,
  ) async {
    final choice = await pickSetlistPdfExport(context, setlist);
    if (choice == null || !context.mounted) return;
    await _withSongs(context, ref, setlist, (songs) async {
      try {
        await PdfService.exportSetlist(
          setlist,
          songs,
          layout: choice.layout,
          performerId: choice.performerId,
        );
      } catch (e, stack) {
        if (!context.mounted) return;
        showAppSnackBar(
          context,
          userMessage(e, what: 'Could not export the PDF.', stackTrace: stack),
        );
      }
    });
  }
}
