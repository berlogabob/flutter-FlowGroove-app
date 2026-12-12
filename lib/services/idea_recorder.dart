import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../models/audio_region.dart';
import '../models/song_lab.dart';
import '../providers/auth/auth_provider.dart';
import '../providers/data/data_providers.dart';
import '../providers/permissions_provider.dart';
import '../screens/songs/components/lab_recording_sheet.dart';
import '../services/analytics_service.dart';
import '../services/audio/audio_note_edit.dart';
import '../utils/snackbar.dart';

/// The virtual song id holding unlinked audio ideas (#145). The parent doc
/// is never created, so it can't surface in the library; the deployed
/// Firestore/Storage rules already cover the path (plain songId wildcards).
const ideaInboxSongId = '_inbox';
const _uuid = Uuid();

/// Cue points of a converted file become its regions (they're lost from the
/// AAC copy, and the setup wizard reads markers from the stored file).
List<AudioRegion> _regionsFromMarkers(LabRecordingResult result) {
  final durationMs = result.durationMs;
  if (durationMs == null || result.markers.isEmpty) return const [];
  final markers = [
    for (final m in result.markers)
      AudioRegion(
        id: '',
        name: m.name,
        // A marker at the very start names the first region.
        startMs: m.ms < minRegionMs ? 0 : m.ms,
        endMs: 0,
      ),
  ];
  final regions = regionsFromCuts(
    [for (final m in markers) m.startMs],
    durationMs: durationMs,
    newId: _uuid.v4,
    keepNamesFrom: markers,
  );
  return regions.length > 1 ? regions : const [];
}

const _accessChanged =
    'Recording stopped because access changed. Please try again.';

bool _hasAuthority(WidgetRef ref, String? uid, String? bandId) {
  final user = ref.read(appUserProvider);
  final bands = bandId == null ? null : ref.read(bandsProvider);
  return uid != null &&
      uid.isNotEmpty &&
      !user.isLoading &&
      !user.hasError &&
      user.asData?.value?.uid == uid &&
      !ref.read(isDemoUserProvider) &&
      (bandId == null ||
          (!bands!.isLoading &&
              !bands.hasError &&
              ref.read(canEditBandProvider(bandId))));
}

/// One capture path for everywhere a mic button lives (#69/#145): opens the
/// recording sheet, uploads, and saves a `recording` Lab entry — under a song
/// when [songId] is given, else into the ideas inbox to be linked later.
Future<void> captureIdea(
  BuildContext context,
  WidgetRef ref, {
  String? songId,
  String? bandId,
  bool autoStart = false,
}) async {
  final uid = ref.read(appUserProvider).asData?.value?.uid;
  final targetSongId = songId ?? ideaInboxSongId;
  final targetBandId = bandId;
  bool authorized() {
    if (!context.mounted) return false;
    if (_hasAuthority(ref, uid, targetBandId)) return true;
    showAppSnackBar(context, _accessChanged);
    return false;
  }

  if (!authorized()) return;
  final result = await showModalBottomSheet<LabRecordingResult>(
    context: context,
    isScrollControlled: true,
    builder: (_) => LabRecordingSheet(autoStart: autoStart),
  );
  if (result == null || !authorized()) return;
  final parts = result.parts.isEmpty ? [result] : result.parts;
  final multiple = result.parts.isNotEmpty;

  Future<void> uploadPart(int index) async {
    if (!authorized()) return;
    final result = parts[index];
    final partLabel = 'part ${index + 1} of ${parts.length}';
    if (multiple) showAppSnackBar(context, 'Uploading $partLabel…');
    final entryId = _uuid.v4();
    final String url;
    try {
      url = await ref
          .read(storageServiceProvider)
          .uploadLabAudio(
            result.bytes,
            bandId: targetBandId,
            songId: targetSongId,
            entryId: entryId,
            ext: result.ext,
            contentType: switch (result.ext) {
              'aac' => 'audio/aac',
              'wav' => 'audio/wav',
              'mp3' => 'audio/mpeg',
              'ogg' => 'audio/ogg',
              _ => 'audio/mp4',
            },
          );
    } catch (e) {
      if (context.mounted && authorized()) {
        showAppSnackBar(
          context,
          multiple
              ? "Couldn't upload $partLabel (${result.title ?? 'Part ${index + 1}'}). Earlier saved parts are kept."
              : e.toString().contains('larger than')
              ? 'File is too big (100MB max)'
              : "Couldn't upload the recording",
        );
      }
      return;
    }
    if (!authorized()) return;
    final now = DateTime.now();
    final entry = SongLabEntry(
      id: entryId,
      songId: targetSongId,
      bandId: targetBandId,
      type: LabEntryType.recording,
      title: result.title,
      body: result.notes,
      authorId: uid!,
      createdAt: now,
      updatedAt: now,
      attachmentIds: [url],
      peaks: result.peaks,
      peaksRms: result.peaksRms,
      regions: _regionsFromMarkers(result),
    );
    // Offline Firestore writes can stay pending indefinitely.
    const confirmationTimeout = Duration(seconds: 10);
    var busy = false;

    Future<void> saved() async {
      unawaited(
        AnalyticsService.logLabEntryAdded(type: LabEntryType.recording.name),
      );
      if (!multiple && songId == null) {
        showAppSnackBar(
          context,
          'Saved — link it to a song from the Recorder list',
        );
      }
      if (index + 1 < parts.length) {
        await uploadPart(index + 1);
      }
      if (index + 1 >= parts.length && multiple && context.mounted) {
        showAppSnackBar(context, 'Saved ${parts.length} parts');
      }
    }

    Future<void> attempt({bool reconcileOnly = false}) async {
      if (busy || !authorized()) return;
      busy = true;
      try {
        if (!reconcileOnly) {
          var written = false;
          try {
            await ref
                .read(labRepositoryProvider)
                .saveEntry(entry, bandId: targetBandId)
                .timeout(confirmationTimeout);
            written = true;
          } catch (_) {
            if (!authorized()) return;
          }
          if (!authorized()) return;
          if (written) {
            await saved();
            return;
          }
        }
        // A thrown/timed-out write may still have committed. Keep its audio and
        // identity, and never infer absence from cache or a failed server read.
        final SongLabEntry? confirmed;
        try {
          confirmed = await ref
              .read(labRepositoryProvider)
              .readEntryFromServer(targetSongId, entryId, bandId: targetBandId)
              .timeout(confirmationTimeout);
        } catch (_) {
          if (!context.mounted || !authorized()) return;
          showAppSnackBar(
            context,
            multiple
                ? '$partLabel not confirmed — check connection. Earlier saved parts are kept.'
                : 'Not confirmed — check connection',
            actionLabel: 'Retry',
            onAction: () => unawaited(attempt(reconcileOnly: true)),
          );
          return;
        }
        if (!context.mounted || !authorized()) return;
        if (confirmed != null) {
          await saved();
        } else {
          showAppSnackBar(
            context,
            multiple
                ? '$partLabel uploaded but not saved yet. Earlier saved parts are kept.'
                : 'Recording uploaded but not saved yet',
            actionLabel: 'Retry',
            onAction: () => unawaited(attempt()),
          );
        }
      } finally {
        busy = false;
      }
    }

    await attempt();
  }

  await uploadPart(0);
}

/// Links an inbox idea to a song: same entry (and id) written under the
/// target song, then removed from the inbox.
///
/// Everything made on the take so far travels with it: regions (named parts,
/// skipped edges), timestamp notes, the tempo grid and tags. Building a fresh
/// entry from a handful of fields used to drop them, so trimming or
/// commenting before linking was silently undone.
///
/// A personal song keeps the audio where it is (`// ponytail: the object
/// stays under _inbox; its URL keeps working`). A band song gets its own copy
/// of the audio under the band's storage path, so bandmates can trim, split
/// and delete it like any band recording; the personal object is deleted once
/// the band entry is saved.
Future<void> linkIdeaToSong(
  WidgetRef ref,
  SongLabEntry idea, {
  required String songId,
  String? bandId,
}) async {
  final uid = ref.read(appUserProvider).asData?.value?.uid;
  if (!_hasAuthority(ref, uid, bandId) || idea.authorId != uid) {
    throw StateError(_accessChanged);
  }
  final repo = ref.read(labRepositoryProvider);
  final personalUrl = idea.attachmentIds.firstOrNull;
  var attachments = idea.attachmentIds;
  if (bandId != null && personalUrl != null) {
    final bytes = await ref.read(audioBytesFetcherProvider)(personalUrl);
    if (!_hasAuthority(ref, uid, bandId)) throw StateError(_accessChanged);
    final ext = audioExtensionOf(personalUrl);
    final bandUrl = await ref
        .read(storageServiceProvider)
        .uploadLabAudio(
          bytes,
          bandId: bandId,
          songId: songId,
          entryId: idea.id,
          ext: ext.isEmpty ? 'm4a' : ext,
          contentType: audioMimeOf(ext),
        );
    attachments = [bandUrl, ...idea.attachmentIds.skip(1)];
  }
  await repo.saveEntry(
    linkedEntry(
      idea,
      songId: songId,
      bandId: bandId,
      attachmentIds: attachments,
    ),
    bandId: bandId,
  );
  if (!_hasAuthority(ref, uid, bandId)) throw StateError(_accessChanged);
  await repo.deleteEntry(ideaInboxSongId, idea.id);
  if (bandId != null && personalUrl != null) {
    try {
      final pending = ref.read(pendingStorageDeletesProvider);
      await pending.enqueue(personalUrl);
      unawaited(pending.flush(personalUrl));
    } catch (_) {
      // A failed deletion stays queued for the next sweep.
    }
  }
}

/// [idea] moved under [songId] (and [bandId]), every edit made on it kept.
SongLabEntry linkedEntry(
  SongLabEntry idea, {
  required String songId,
  String? bandId,
  List<String>? attachmentIds,
}) => SongLabEntry(
  id: idea.id,
  songId: songId,
  bandId: bandId,
  type: idea.type,
  title: idea.title,
  body: idea.body,
  sectionId: idea.sectionId,
  versionId: idea.versionId,
  status: idea.status,
  tags: idea.tags,
  authorId: idea.authorId,
  visibility: idea.visibility,
  createdAt: idea.createdAt,
  updatedAt: DateTime.now(),
  attachmentIds: attachmentIds ?? idea.attachmentIds,
  peaks: idea.peaks,
  peaksRms: idea.peaksRms,
  midi: idea.midi,
  midiSong: idea.midiSong,
  grid: idea.grid,
  regions: idea.regions,
  notes: idea.notes,
);
