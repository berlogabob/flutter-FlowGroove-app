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
import '../services/audio/audio_note_recorder.dart';
import '../services/audio/unsent_takes.dart';
import '../utils/confirmed_write.dart';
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
///
/// A finished take is kept on the device before anything else happens to it,
/// and stays in [unsentTakesProvider] until its entry is saved.
Future<void> captureIdea(
  BuildContext context,
  WidgetRef ref, {
  String? songId,
  String? bandId,
  bool autoStart = false,
}) async {
  final uid = ref.read(appUserProvider).asData?.value?.uid;
  // Read now: [ref] may be gone by the time the sheet closes.
  final store = ref.read(unsentTakesProvider);
  if (!context.mounted) return;
  if (!_hasAuthority(ref, uid, bandId)) {
    showAppSnackBar(context, _accessChanged);
    return;
  }
  final drafts = <TakeDraft>[];
  final result = await showLabRecordingSheet(
    context,
    autoStart: autoStart,
    newDraft: () {
      final draft = store.draft(
        UnsentTake(
          id: _uuid.v4(),
          uid: uid!,
          songId: songId ?? ideaInboxSongId,
          bandId: bandId,
          ext: AudioNoteRecorder.extension,
          createdAt: DateTime.now(),
        ),
      );
      drafts.add(draft);
      return draft;
    },
  );
  if (result == null) {
    // The sheet deletes what the person threw away. What is left was cut off
    // with the sheet, so it is offered on the Recorder page.
    for (final draft in drafts) {
      unawaited(draft.close());
    }
    return;
  }
  final parts = result.parts.isEmpty ? [result] : result.parts;
  final takes = [
    for (final part in parts)
      UnsentTake(
        id: _uuid.v4(),
        uid: uid!,
        songId: songId ?? ideaInboxSongId,
        bandId: bandId,
        ext: part.ext,
        createdAt: DateTime.now(),
        title: part.title,
        notes: part.notes,
        peaks: part.peaks,
        peaksRms: part.peaksRms,
        regions: _regionsFromMarkers(part),
      ),
  ];
  final ids = [for (final take in takes) take.id];
  // Claimed before it is listed, so the Recorder page cannot send it as well.
  store.claim(ids);
  try {
    // Every part first: a failure on one must not lose the ones after it.
    for (var i = 0; i < takes.length; i++) {
      await store.keep(takes[i], parts[i].bytes);
    }
    for (final draft in drafts) {
      unawaited(draft.close(discard: true));
    }
    if (!context.mounted) return;
    await _send(context, ref, store, takes, multiple: result.parts.isNotEmpty);
  } finally {
    store.release(ids);
  }
}

/// Sends a take the Recorder page offers again.
Future<void> retryUnsentTake(
  BuildContext context,
  WidgetRef ref,
  UnsentTake take,
) async {
  final store = ref.read(unsentTakesProvider);
  if (!store.claim([take.id])) return;
  try {
    await _send(context, ref, store, [take], multiple: false);
  } finally {
    store.release([take.id]);
  }
}

/// Uploads and saves [takes] in order, stopping at the first that does not get
/// through. The caller has claimed them.
Future<void> _send(
  BuildContext context,
  WidgetRef ref,
  UnsentTakes store,
  List<UnsentTake> takes, {
  required bool multiple,
}) async {
  // Offline Firestore writes can stay pending indefinitely.
  const confirmationTimeout = Duration(seconds: 10);

  Future<void> uploadPart(int index) async {
    var take = takes[index];
    bool authorized() {
      if (!context.mounted) return false;
      if (_hasAuthority(ref, take.uid, take.bandId)) return true;
      showAppSnackBar(context, _accessChanged);
      return false;
    }

    // A Retry on a snackbar, which may outlive the take or race the list.
    Future<void> again(Future<void> Function() run) async {
      final ids = [for (final later in takes.skip(index)) later.id];
      if (!store.claim(ids)) return;
      try {
        if ((await store.of(take.uid)).any((t) => t.id == take.id)) {
          await run();
        }
      } finally {
        store.release(ids);
      }
    }

    if (!authorized()) return;
    final partLabel = 'part ${index + 1} of ${takes.length}';
    final partStart = 'Part ${index + 1} of ${takes.length}';
    // Uploaded on an earlier try, so the entry may already be saved too.
    final uploadedBefore = take.url != null;
    var url = take.url;
    if (url == null) {
      if (multiple) showAppSnackBar(context, 'Uploading $partLabel…');
      try {
        final bytes = await store.bytesOf(take);
        if (bytes == null) throw StateError('The kept audio is unreadable');
        if (!authorized()) return;
        url = await ref
            .read(storageServiceProvider)
            .uploadLabAudio(
              bytes,
              bandId: take.bandId,
              songId: take.songId,
              entryId: take.id,
              ext: take.ext,
              contentType: switch (take.ext) {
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
                ? "Couldn't upload $partLabel (${take.title ?? 'Part ${index + 1}'}). Earlier saved parts are kept."
                : e.toString().contains('larger than')
                ? 'File is too big (100MB max)'
                : "Couldn't upload the recording",
            actionLabel: 'Retry',
            onAction: () => unawaited(again(() => uploadPart(index))),
          );
        }
        return;
      }
      take = takes[index] = take.uploadedTo(url);
      await store.update(take);
    }
    if (!authorized()) return;
    final entry = take.entry(url);

    Future<void> saved() async {
      unawaited(
        AnalyticsService.logLabEntryAdded(type: LabEntryType.recording.name),
      );
      if (!multiple && take.songId == ideaInboxSongId && context.mounted) {
        showAppSnackBar(
          context,
          'Saved — link it to a song from the Recorder list',
        );
      }
      if (index + 1 < takes.length) {
        await uploadPart(index + 1);
      }
      if (index + 1 >= takes.length && multiple && context.mounted) {
        showAppSnackBar(context, 'Saved ${takes.length} parts');
      }
    }

    /// Whether the server has the entry. Null when it cannot be asked.
    Future<bool?> onServer() async {
      try {
        final found = await ref
            .read(labRepositoryProvider)
            .readEntryFromServer(take.songId, take.id, bandId: take.bandId)
            .timeout(confirmationTimeout);
        return found != null;
      } catch (_) {
        return null;
      }
    }

    Future<void> attempt({bool reconcileOnly = false}) async {
      if (!authorized()) return;
      if (!reconcileOnly) {
        var written = false;
        try {
          await ref
              .read(labRepositoryProvider)
              .saveEntry(entry, bandId: take.bandId)
              .timeout(confirmationTimeout);
          written = true;
        } catch (_) {
          if (!authorized()) return;
        }
        // The local copy goes once, and only once, the entry is saved.
        if (written) await store.remove(take.id);
        if (!authorized()) return;
        if (written) {
          await saved();
          return;
        }
      }
      // A thrown/timed-out write may still have committed. Keep its audio and
      // identity, and never infer absence from cache or a failed server read.
      final confirmed = await onServer();
      if (confirmed ?? false) await store.remove(take.id);
      if (!context.mounted || !authorized()) return;
      if (confirmed == null) {
        showAppSnackBar(
          context,
          multiple
              ? '$partStart not confirmed — check connection. Earlier saved parts are kept.'
              : 'Not confirmed — check connection',
          actionLabel: 'Retry',
          onAction: () => unawaited(again(() => attempt(reconcileOnly: true))),
        );
      } else if (confirmed) {
        await saved();
      } else {
        showAppSnackBar(
          context,
          multiple
              ? '$partStart uploaded but not saved yet. Earlier saved parts are kept.'
              : 'Recording uploaded but not saved yet',
          actionLabel: 'Retry',
          onAction: () => unawaited(again(attempt)),
        );
      }
    }

    // Writing again over an entry saved last time would undo later edits.
    if (uploadedBefore) {
      final there = await onServer();
      if (there != false) return attempt(reconcileOnly: true);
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
///
/// [WriteAck.queued]: the server has not answered. The inbox copy stays until
/// it has taken the new one, so a refusal loses nothing; [onLate] then gets the
/// answer, the error or null.
Future<WriteAck> linkIdeaToSong(
  WidgetRef ref,
  SongLabEntry idea, {
  required String songId,
  String? bandId,
  void Function(Object? error)? onLate,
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
  // Read now: the card that asked is gone before the server answers.
  final unsent = ref.read(unsentTakesProvider);
  // Only a band copy leaves a personal file to delete.
  final moved = bandId != null && personalUrl != null;
  final pending = moved ? ref.read(pendingStorageDeletesProvider) : null;

  Future<void> leaveInbox() async {
    await awaitServerAck(
      repo.deleteEntry(ideaInboxSongId, idea.id),
      deadline: _linkDeadline,
    );
    // Saved under the song now: a copy still waiting would put it back.
    unawaited(unsent.remove(idea.id));
    if (pending != null && personalUrl != null) {
      try {
        await pending.enqueue(personalUrl);
        unawaited(pending.flush(personalUrl));
      } catch (_) {
        // A failed deletion stays queued for the next sweep.
      }
    }
  }

  final ack = await awaitServerAck(
    repo.saveEntry(
      linkedEntry(
        idea,
        songId: songId,
        bandId: bandId,
        attachmentIds: attachments,
      ),
      bandId: bandId,
    ),
    deadline: _linkDeadline,
    onLate: (error, _) {
      // After an account switch this reaches no other document: ids are unique.
      if (error == null) {
        unawaited(leaveInbox().catchError((Object _) {}));
      }
      onLate?.call(error);
    },
  );
  if (ack == WriteAck.queued) return ack;
  if (!_hasAuthority(ref, uid, bandId)) throw StateError(_accessChanged);
  await leaveInbox();
  return ack;
}

/// Longer than this and the person is told the change waits on the phone.
const _linkDeadline = Duration(seconds: 1);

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
  rawType: idea.rawType,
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
