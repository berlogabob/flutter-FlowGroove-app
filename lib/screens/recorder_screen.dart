import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/song.dart';
import '../models/song_lab.dart';
import '../providers/auth/auth_provider.dart';
import '../providers/data/data_providers.dart';
import '../providers/permissions_provider.dart';
import '../router/app_router.dart';
import '../services/analytics_service.dart';
import '../services/audio/audio_note_edit.dart' show entryNotes;
import '../services/audio/unsent_takes.dart';
import '../services/idea_recorder.dart';
import '../services/pending_storage_deletes.dart';
import '../theme/mono_pulse_theme.dart';
import '../utils/snackbar.dart';
import '../widgets/app_sheet.dart';
import '../widgets/confirmation_dialog.dart';
import '../widgets/tools/tool_scaffold.dart';
import 'songs/components/lab_recording_sheet.dart';

String? _editableUid(WidgetRef ref) {
  final user = ref.read(appUserProvider);
  if (user.isLoading || user.hasError) return null;
  final value = user.value;
  if (value == null || value.accessRole == 'demo') return null;
  return ref.read(firebaseAuthProvider).currentUser?.uid == value.uid
      ? value.uid
      : null;
}

/// Recorder (#145): the one home for audio captures. Record on top, every
/// unlinked take listed below — play it, link it to a song (it moves into
/// that song's Lab timeline), or delete it. Linked recordings live in their
/// song's Lab, not here.
class RecorderScreen extends ConsumerStatefulWidget {
  const RecorderScreen({this.autoStart = false, super.key});

  /// Open the capture sheet immediately with recording running (the Home
  /// "Audio note" quick action).
  final bool autoStart;

  @override
  ConsumerState<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends ConsumerState<RecorderScreen> {
  @override
  void initState() {
    super.initState();
    AnalyticsService.logToolOpened(tool: 'recorder');
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _editableUid(ref) != null) {
          captureIdea(context, ref, autoStart: true);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appUserProvider);
    ref.watch(firebaseAuthProvider);
    final uid = _editableUid(ref);
    final recordings =
        ref.watch(labEntriesProvider((ideaInboxSongId, null))).asData?.value ??
        const <SongLabEntry>[];
    final songs = _linkTargets(ref);

    return ToolScreenScaffold(
      title: 'Recorder',
      mainWidget: ListView(
        padding: const EdgeInsets.all(MonoPulseSpacing.lg),
        children: [
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: MonoPulseColors.accentOrange,
              padding: const EdgeInsets.symmetric(
                vertical: MonoPulseSpacing.lg,
              ),
            ),
            onPressed: uid == null
                ? null
                : () {
                    if (context.mounted && _editableUid(ref) == uid) {
                      captureIdea(context, ref);
                    }
                  },
            icon: const Icon(Icons.mic),
            label: const Text('Record'),
          ),
          const SizedBox(height: MonoPulseSpacing.lg),
          if (uid != null)
            _UnsentList(
              uid: uid,
              // The screen's own context: the list can scroll out of the tree
              // while a take is on its way.
              onRetry: (take) => retryUnsentTake(context, ref, take),
            ),
          const Padding(
            padding: EdgeInsets.only(bottom: MonoPulseSpacing.sm),
            child: Text('Recordings', style: MonoPulseTypography.titleMedium),
          ),
          if (recordings.isEmpty)
            Text(
              'Hit Record to capture an idea. You can attach recordings '
              'to a song later. Your phone asks for microphone access the '
              'first time you record.',
              style: MonoPulseTypography.bodySmall.copyWith(
                color: context.mp.textSecondary,
              ),
            )
          else
            for (final rec in recordings)
              _RecordingCard(recording: rec, songs: songs),
          const SizedBox(height: 96),
        ],
      ),
    );
  }
}

/// Takes kept on this device because they are not saved yet. Nothing shows
/// while there are none.
class _UnsentList extends ConsumerStatefulWidget {
  const _UnsentList({required this.uid, required this.onRetry});

  final String uid;
  final Future<void> Function(UnsentTake take) onRetry;

  @override
  ConsumerState<_UnsentList> createState() => _UnsentListState();
}

class _UnsentListState extends ConsumerState<_UnsentList> {
  late final UnsentTakes _store = ref.read(unsentTakesProvider);
  List<UnsentTake> _takes = const [];
  int _loads = 0;

  @override
  void initState() {
    super.initState();
    _store.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(_UnsentList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid) _load();
  }

  @override
  void dispose() {
    _store.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final load = ++_loads;
    final takes = await _store.of(widget.uid);
    // A slower, older read must not undo a newer one.
    if (mounted && load == _loads) setState(() => _takes = takes);
  }

  Future<void> _discard(UnsentTake take) async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (_) => const ConfirmationDialog(
        title: 'Discard recording?',
        message: 'This recording is not saved yet.',
        confirmLabel: 'Discard',
        cancelLabel: 'Keep',
      ),
    );
    if (discard == true) await _store.remove(take.id);
  }

  @override
  Widget build(BuildContext context) {
    final takes = _takes.where((take) => take.uid == widget.uid);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final take in takes)
          Card(
            key: ValueKey(take.id),
            margin: const EdgeInsets.only(bottom: MonoPulseSpacing.sm),
            elevation: 0,
            color: Theme.of(context).colorScheme.surface,
            child: ListTile(
              title: Text(
                take.title ??
                    'Take · ${take.createdAt.day}/${take.createdAt.month}',
                style: MonoPulseTypography.titleMedium.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _store.isSending(take.id)
                        ? 'Uploading…'
                        : take.url == null
                        ? 'Not uploaded yet'
                        : 'Not saved yet',
                    style: MonoPulseTypography.bodySmall,
                  ),
                  Wrap(
                    spacing: MonoPulseSpacing.sm,
                    children: [
                      TextButton(
                        onPressed: _store.isSending(take.id)
                            ? null
                            : () => widget.onRetry(take),
                        child: const Text('Retry'),
                      ),
                      TextButton(
                        onPressed: _store.isSending(take.id)
                            ? null
                            : () => _discard(take),
                        child: const Text('Discard'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// One take: same card shape as the song library list.
class _RecordingCard extends ConsumerWidget {
  const _RecordingCard({required this.recording, required this.songs});

  final SongLabEntry recording;
  final List<Song> songs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appUserProvider);
    ref.watch(firebaseAuthProvider);
    final uid = _editableUid(ref);
    final d = recording.createdAt;
    final notes = entryNotes(recording);
    return Card(
      margin: const EdgeInsets.only(bottom: MonoPulseSpacing.sm),
      elevation: 0,
      color: Theme.of(context).colorScheme.surface,
      child: ListTile(
        onTap: () => context.goAudioNote(recording),
        title: Text(
          recording.title ?? 'Take · ${d.day}/${d.month}',
          style: MonoPulseTypography.titleMedium.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${d.day}/${d.month}/${d.year}'
              '${notes.isNotEmpty ? ' · ${notes.length} note${notes.length == 1 ? '' : 's'}' : ''}'
              '${recording.body?.isNotEmpty == true ? ' · ${recording.body}' : ''}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: MonoPulseTypography.bodySmall,
            ),
            if (recording.attachmentIds.isNotEmpty)
              LabAudioPlayer(
                url: recording.attachmentIds.first,
                recordingTitle: recording.title ?? 'Take · ${d.day}/${d.month}',
              ),
          ],
        ),
        trailing: uid == null
            ? null
            : PopupMenuButton<String>(
                tooltip:
                    'Menu for ${recording.title ?? 'Take · ${d.day}/${d.month}'}',
                onSelected: (v) {
                  if (!context.mounted || _editableUid(ref) != uid) return;
                  switch (v) {
                    case 'edit':
                      context.goAudioNote(recording);
                    case 'link':
                      _linkToSong(context, ref);
                    case 'delete':
                      _delete(context, ref);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Open')),
                  PopupMenuItem(value: 'link', child: Text('Link to song…')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
      ),
    );
  }

  Future<void> _linkToSong(BuildContext context, WidgetRef ref) async {
    final uid = _editableUid(ref);
    if (uid == null) return;
    final target = await showAppSheet<Song>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Link recording to song')),
            for (final song in songs)
              ListTile(
                dense: true,
                leading: const Icon(Icons.music_note),
                title: Text(song.title),
                subtitle: Text(_linkSubtitle(ref, song)),
                onTap: () => Navigator.pop(sheetContext, song),
              ),
          ],
        ),
      ),
    );
    if (target == null || !context.mounted || _editableUid(ref) != uid) return;
    final band = target.bandId;
    try {
      await linkIdeaToSong(ref, recording, songId: target.id, bandId: band);
    } catch (_) {
      if (context.mounted) {
        showAppSnackBar(context, "Couldn't link the recording. Try again.");
      }
      return;
    }
    if (context.mounted) {
      showAppSnackBar(
        context,
        band == null
            ? "Linked — see the song's Lab timeline"
            : "Shared with ${_bandName(ref, band)} — see the song's Lab "
                  'timeline',
      );
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final uid = _editableUid(ref);
    if (uid == null) return;
    // The card disappears on deletion; Undo must read the surviving scope.
    final container = ProviderScope.containerOf(context, listen: false);
    final auth = ref.read(firebaseAuthProvider);
    final repo = ref.read(labRepositoryProvider);
    final pending = ref.read(pendingStorageDeletesProvider);
    final messenger = ScaffoldMessenger.of(context);
    // Undo restores the document, and its audio URL only still resolves
    // because the object outlives the snackbar. Queue the object now, delete
    // it when the undo window shuts, and drop it from the queue if Undo wins.
    final url = recording.attachmentIds.isEmpty
        ? null
        : recording.attachmentIds.first;
    try {
      if (url != null) await pending.enqueue(url);
      if (!context.mounted || _editableUid(ref) != uid) {
        if (url != null) await pending.cancel(url);
        return;
      }
      await repo.deleteEntry(ideaInboxSongId, recording.id);
      // A copy still waiting to be sent would bring the deleted take back.
      unawaited(container.read(unsentTakesProvider).remove(recording.id));
    } catch (_) {
      if (url != null) {
        try {
          await pending.cancel(url);
        } catch (_) {
          // shortcut: persistence failure can leave the URL queued; REC-S5 must address recovery.
        }
      }
      if (context.mounted) {
        showAppSnackBar(context, 'Could not delete recording');
      }
      return;
    }
    if (url != null) unawaited(pending.flushAfter(url, undoGracePeriod));
    if (context.mounted) {
      bool canRestore() {
        if (!messenger.mounted) return false;
        final user = container.read(appUserProvider);
        return !user.isLoading &&
            !user.hasError &&
            user.value?.uid == uid &&
            user.value?.accessRole != 'demo' &&
            auth.currentUser?.uid == uid;
      }

      Future<void> undo() async {
        if (!canRestore()) return;
        try {
          if (url != null) await pending.cancel(url);
          if (!canRestore()) return;
          await repo.saveEntry(recording);
        } catch (_) {
          if (messenger.mounted) {
            messenger
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: const Text("Couldn't restore — try again"),
                  backgroundColor: MonoPulseColors.error,
                  persist: false,
                  action: SnackBarAction(label: 'Retry', onPressed: undo),
                ),
              );
          }
        }
      }

      showAppSnackBar(
        context,
        'Recording deleted',
        actionLabel: 'Undo',
        onAction: undo,
      );
    }
  }
}

/// Songs a recording can be linked to: the user's own, then the songs of
/// every band they can edit (each carrying its band's id, which legacy band
/// song documents don't store). Linking to a band song shares the take with
/// the band.
List<Song> _linkTargets(WidgetRef ref) {
  final own = ref.watch(songsProvider).asData?.value ?? const <Song>[];
  final bands = ref.watch(bandsProvider).asData?.value ?? const [];
  final ownIds = {for (final song in own) song.id};
  return [
    // A personal song links personally, whatever bandId it was copied with.
    for (final song in own) song.copyWith(bandId: null),
    for (final band in bands)
      if (ref.watch(canEditBandProvider(band.id)))
        for (final song
            in ref.watch(bandSongsProvider(band.id)).asData?.value ??
                const <Song>[])
          if (!ownIds.contains(song.id)) song.copyWith(bandId: band.id),
  ];
}

String _bandName(WidgetRef ref, String bandId) =>
    ref
        .read(bandsProvider)
        .asData
        ?.value
        .where((b) => b.id == bandId)
        .firstOrNull
        ?.name ??
    'the band';

/// The artist, plus the band for a band song.
String _linkSubtitle(WidgetRef ref, Song song) {
  final band = song.bandId;
  if (band == null || band.isEmpty) return song.artist;
  return '${song.artist} · ${_bandName(ref, band)}';
}
