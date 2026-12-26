import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderOrFamily;
import 'package:http/http.dart' as http;

import '../../models/band.dart';
import '../../models/event_suggestion.dart';
import '../../models/live_session.dart';
import '../../models/rehearsal.dart';
import '../../models/setlist.dart';
import '../../models/song.dart';
import '../../models/song_lab.dart';
import '../../repositories/live_session_repository.dart';
import '../../repositories/repositories.dart';
import '../../services/band_function_service.dart';
import '../../services/canonical_song_function_service.dart';
import '../../services/event_share_service.dart';
import '../../services/firestore_service.dart';
import '../../services/pending_storage_deletes.dart';
import '../../services/rehearsal_function_service.dart';
import '../../services/storage_service.dart';
import '../auth/auth_provider.dart';

// How a screen waits for a repository's write.
export '../../utils/confirmed_write.dart'
    show WriteAck, allWrites, awaitServerAck;

/// Provider for FirestoreService.
///
/// Usage:
/// ```dart
/// final firestore = ref.read(firestoreProvider);
/// await firestore.saveSong(song, uid: uid);
/// ```
final firestoreProvider = Provider<FirestoreService>((ref) {
  return FirestoreService();
});

/// Provider for StorageService — a seam so screens that upload can be tested
/// without Firebase.
final storageServiceProvider = Provider<StorageService>((ref) {
  return StorageService();
});

/// Queue of audio objects awaiting deletion once their undo window closes.
final pendingStorageDeletesProvider = Provider<PendingStorageDeletes>((ref) {
  return PendingStorageDeletes(storage: ref.watch(storageServiceProvider));
});

/// Fetches the bytes behind a Firebase Storage download URL.
///
/// Plain `http` rather than `Reference.getData()`: on web the SDK is literally
/// `getDownloadURL()` + `http.readBytes` (so there's no CORS advantage), its
/// 10MB default silently returns null for a typical take, and the tokenised URL
/// sidesteps the uid-locked read rule on `lab_audio/user/{uid}/…` that would
/// deny a band member.
final audioBytesFetcherProvider = Provider<Future<Uint8List> Function(String)>((
  ref,
) {
  return (url) => readAudioBytes(Uri.parse(url));
});

/// Reads [url]. No limit on the whole download, a long take on a slow line is
/// fine; it fails when nothing arrives for [stall].
@visibleForTesting
Future<Uint8List> readAudioBytes(
  Uri url, {
  http.Client? client,
  Duration stall = const Duration(seconds: 30),
}) async {
  final http.Client connection = client ?? http.Client();
  try {
    final response = await connection
        .send(http.Request('GET', url))
        .timeout(stall);
    if (response.statusCode >= 400) {
      throw http.ClientException('Status ${response.statusCode}', url);
    }
    return await http.ByteStream(response.stream.timeout(stall)).toBytes();
  } finally {
    connection.close();
  }
}

/// Provider for the SongRepository.
///
/// Usage:
/// ```dart
/// final songRepo = ref.read(songRepositoryProvider);
/// await songRepo.saveSong(song, uid);
/// ```
final songRepositoryProvider = Provider<SongRepository>((ref) {
  return FirestoreSongRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
    auth: ref.watch(firebaseAuthProvider),
  );
});

/// Song Lab (#66): repository + per-song streams. Family key: (songId, bandId
/// — null for personal songs).
final labRepositoryProvider = Provider<FirestoreLabRepository>((ref) {
  return FirestoreLabRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
    auth: ref.watch(firebaseAuthProvider),
  );
});

final labEntriesProvider = StreamProvider.autoDispose
    .family<List<SongLabEntry>, (String, String?)>((ref, key) {
      final (songId, bandId) = key;
      return ref
          .watch(labRepositoryProvider)
          .watchEntries(songId, bandId: bandId);
    });

final labTasksProvider = StreamProvider.autoDispose
    .family<List<SongTask>, (String, String?)>((ref, key) {
      final (songId, bandId) = key;
      return ref
          .watch(labRepositoryProvider)
          .watchTasks(songId, bandId: bandId);
    });

/// One-shot open-task count for a song — the rehearsal "what to prepare"
/// line (#68). Key: (songId, bandId).
final openTaskCountProvider = FutureProvider.autoDispose
    .family<int, (String, String?)>((ref, key) {
      final (songId, bandId) = key;
      return ref
          .watch(labRepositoryProvider)
          .openTaskCount(songId, bandId: bandId);
    });

final labVersionsProvider = StreamProvider.autoDispose
    .family<List<SongVersion>, (String, String?)>((ref, key) {
      final (songId, bandId) = key;
      return ref
          .watch(labRepositoryProvider)
          .watchVersions(songId, bandId: bandId);
    });

/// Provider for the BandRepository.
///
/// Usage:
/// ```dart
/// final bandRepo = ref.read(bandRepositoryProvider);
/// await bandRepo.saveBand(band, uid);
/// ```
final bandRepositoryProvider = Provider<BandRepository>((ref) {
  return FirestoreBandRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
    auth: ref.watch(firebaseAuthProvider),
  );
});

/// Provider for the SetlistRepository.
///
/// Usage:
/// ```dart
/// final setlistRepo = ref.read(setlistRepositoryProvider);
/// await setlistRepo.saveSetlist(setlist, uid);
/// ```
final setlistRepositoryProvider = Provider<SetlistRepository>((ref) {
  return FirestoreSetlistRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
    auth: ref.watch(firebaseAuthProvider),
  );
});

/// Provider for the RehearsalRepository.
final rehearsalRepositoryProvider = Provider<RehearsalRepository>((ref) {
  return FirestoreRehearsalRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
    auth: ref.watch(firebaseAuthProvider),
  );
});

/// Provider for the live-session repository.
final liveSessionRepositoryProvider = Provider<LiveSessionRepository>((ref) {
  return LiveSessionRepository(ref.watch(firebaseFirestoreProvider));
});

/// Provider for the CanonicalSongRepository.
///
/// Canonical songs are global, read-only catalog records used to deduplicate
/// user and band library entries.
final canonicalSongRepositoryProvider = Provider<CanonicalSongRepository>((
  ref,
) {
  return FirestoreCanonicalSongRepository(
    firestore: ref.watch(firebaseFirestoreProvider),
  );
});

/// Callable Cloud Function wrapper for creating/finding canonical songs.
final canonicalSongFunctionServiceProvider =
    Provider<CanonicalSongFunctionService>((ref) {
      return CanonicalSongFunctionService();
    });

/// Callable Cloud Function wrapper for band membership (join) operations.
final bandFunctionServiceProvider = Provider<BandFunctionService>((ref) {
  return BandFunctionService();
});

/// Callable Cloud Function wrapper for rehearsal-plan actions (e.g. remind
/// non-voters).
final rehearsalFunctionServiceProvider = Provider<RehearsalFunctionService>((
  ref,
) {
  return RehearsalFunctionService();
});

// Offline support comes from Firestore's built-in persistence (enabled in
// main.dart), so these providers expose the raw real-time streams. The old
// Hive cache-first wrappers raced the live stream and could re-emit stale
// data after fresh data (#91 phantom items).

/// Whether a load failed, as opposed to still being under way.
extension LoadFailure on AsyncValue<Object?> {
  /// Riverpod retries a failed provider by itself for about 40 seconds and
  /// calls it "loading" all that time, so `when` and `.future` hide the error
  /// for that long. This is true from the first failure on.
  bool get hasFailed => hasError && (!isLoading || retrying);
}

/// Loads a list that failed again, for a Retry button. A list also fails when
/// the account could not be loaded; then that has to be loaded first.
void reloadList(WidgetRef ref, ProviderOrFamily list) {
  if (ref.read(currentUserProvider).hasFailed) {
    ref.invalidate(authStateProvider);
  }
  ref.invalidate(list);
}

/// The signed-in user's own list: loading while the account loads, failed when
/// the account could not be loaded, empty only when nobody is signed in.
Stream<List<T>> _watchForUser<T>(
  Ref ref,
  Stream<List<T>> Function(String uid) watch,
) {
  final account = ref.watch(currentUserProvider);
  if (account.hasFailed) {
    return Stream.error(account.error!, account.stackTrace);
  }
  return account.when(
    data: (user) => user == null ? Stream.value([]) : watch(user.uid),
    // Says nothing until the account is known: the provider then runs again.
    loading: () => Stream.multi((_) {}),
    error: Stream.error,
  );
}

/// Stream provider that watches songs for the current user.
final songsProvider = StreamProvider<List<Song>>(
  (ref) => _watchForUser(
    ref,
    (uid) => ref.watch(songRepositoryProvider).watchSongs(uid),
  ),
);

/// Stream provider that watches bands for the current user.
final bandsProvider = StreamProvider<List<Band>>(
  (ref) => _watchForUser(
    ref,
    (uid) => ref.watch(bandRepositoryProvider).watchBands(uid),
  ),
);

/// The user's bands for a tap that needs them now, or null when they could not
/// be loaded or take longer than ten seconds. [again] is for Retry: it loads
/// them anew and waits for the new answer, not the failure still on record.
Future<List<Band>?> loadBands(WidgetRef ref, {bool again = false}) {
  if (again) {
    reloadList(ref, bandsProvider);
    ref.read(bandsProvider);
  }
  final answer = Completer<List<Band>?>();
  final subscription = ref.listenManual(bandsProvider, (_, bands) {
    if (answer.isCompleted) return;
    if (bands.hasFailed) {
      answer.complete(null);
    } else if (bands.hasValue && !bands.isLoading) {
      answer.complete(bands.value);
    }
  }, fireImmediately: !again);
  return answer.future
      .timeout(const Duration(seconds: 10), onTimeout: () => null)
      .whenComplete(subscription.close);
}

/// Stream provider that watches setlists for the current user.
final setlistsProvider = StreamProvider<List<Setlist>>(
  (ref) => _watchForUser(
    ref,
    (uid) => ref.watch(setlistRepositoryProvider).watchSetlists(uid),
  ),
);

// Per-band family providers are autoDispose: their Firestore listeners close
// when no screen is watching them, so visiting N bands does not leave N
// permanent snapshot listeners open for the whole session.

/// Stream provider that watches shared setlists for a band.
final bandSetlistsProvider = StreamProvider.autoDispose
    .family<List<Setlist>, String>((ref, bandId) {
      final setlistRepo = ref.watch(setlistRepositoryProvider);
      return setlistRepo.watchBandSetlists(bandId);
    });

/// Events the current user is a GUEST on — invited to one event without being
/// in the band (a dep, a sound engineer, a venue contact).
///
/// Separate from [setlistsProvider] and [bandSetlistsProvider] on purpose:
/// neither can see these, because the user is neither the owner nor a member.
final guestEventsProvider = StreamProvider<List<Setlist>>(
  (ref) => _watchForUser(
    ref,
    (uid) => ref.watch(setlistRepositoryProvider).watchGuestEvents(uid),
  ),
);

/// True when the signed-in user is NOT a member of [bandId] — i.e. the only
/// way they can be looking at this band's event is as a guest.
///
/// While the band list is still loading this returns false (assume member):
/// the member path retries harmlessly, whereas guessing "guest" would fire a
/// callable for every member on every setlist open.
/// null while the band list is still loading — the honest third answer.
///
/// This used to collapse "not loaded yet" into "member", which is wrong for a
/// guest in exactly the way that matters: for the moment before the band list
/// arrives they were handed every area at `edit`, so the Event kit door opened
/// onto controls whose writes the rules then refused. Callers must decide what
/// unknown means for them rather than have a false certainty picked for them.
bool? isEventGuestOf(List<Band>? bands, String bandId) {
  if (bands == null) return null;
  return !bands.any((b) => b.id == bandId);
}

/// Suggestions people made about ONE event, newest first.
///
/// Band-side only: the security rules make this subcollection readable by band
/// members alone. A guest sees their own through `getEventView.mySuggestions`,
/// because an anonymous link holder has no uid for a rule to match on.
final setlistSuggestionsProvider = StreamProvider.autoDispose
    .family<List<EventSuggestion>, (String, String)>((ref, key) {
      return ref
          .watch(setlistRepositoryProvider)
          .watchSetlistSuggestions(key.$1, key.$2);
    });

/// Requests on a personal event, visible only to its owner.
final personalSetlistSuggestionsProvider = StreamProvider.autoDispose
    .family<List<EventSuggestion>, (String, String)>((ref, key) {
      return ref
          .watch(setlistRepositoryProvider)
          .watchSetlistSuggestions(null, key.$2, ownerUid: key.$1);
    });

/// Callable wrapper for event sharing.
///
/// A provider rather than a constructor call inside the screen: building it
/// inline is precisely why EventShareScreen had zero tests — there was no seam
/// to put a fake behind.
final eventShareServiceProvider = Provider<EventShareService>((ref) {
  return EventShareService();
});

/// ONE event as a guest is allowed to see it.
///
/// The single read path for anyone who is not a band member. They cannot read
/// the setlist document (a whole-document read would leak the stage plot, the
/// rider and every roster uid regardless of their grant) and they cannot list
/// the band's songs. The server returns exactly their granted areas.
final eventViewProvider = FutureProvider.autoDispose
    .family<EventView, (String, String)>((ref, key) async {
      return ref
          .read(eventShareServiceProvider)
          .getEventView(bandId: key.$1, setlistId: key.$2);
    });

/// The event's songs for a guest, derived from the same single read.
final eventGuestSongsProvider = FutureProvider.autoDispose
    .family<List<Song>, (String, String)>((ref, key) async {
      final view = await ref.watch(eventViewProvider(key).future);
      return [for (final song in view.songs) songFromEventView(song)];
    });

/// Songs for a setlist, whichever way the viewer is entitled to them: the live
/// band stream for a member, the scoped event payload for a guest.
final setlistSongsProvider = Provider.autoDispose
    .family<AsyncValue<List<Song>>, (String, String)>((ref, key) {
      final bands = ref.watch(bandsProvider);
      final isGuest = isEventGuestOf(bands.value, key.$1);
      // Unknown: hold in loading rather than guessing. Guessing "member" fires a
      // band-songs query the rules deny for a guest, which logs a
      // permission-denied on every event a guest opens.
      if (isGuest == null) {
        return bands.hasFailed
            ? AsyncValue.error(bands.error!, bands.stackTrace!)
            : const AsyncValue.loading();
      }
      if (isGuest) return ref.watch(eventGuestSongsProvider(key));
      return ref.watch(bandSongsProvider(key.$1));
    });

/// Stream provider that watches rehearsals for a band.
final bandRehearsalsProvider = StreamProvider.autoDispose
    .family<List<Rehearsal>, String>((ref, bandId) {
      final repo = ref.watch(rehearsalRepositoryProvider);
      return repo.watchRehearsals(bandId);
    });

/// Stream provider that watches a single rehearsal ((bandId, rehearsalId)).
final rehearsalProvider = StreamProvider.autoDispose
    .family<Rehearsal?, (String, String)>((ref, key) {
      final repo = ref.watch(rehearsalRepositoryProvider);
      return repo.watchRehearsal(key.$1, key.$2);
    });

/// Stream provider that watches votes for a rehearsal ((bandId, rehearsalId)).
final rehearsalVotesProvider = StreamProvider.autoDispose
    .family<Map<String, RehearsalVote>, (String, String)>((ref, key) {
      final repo = ref.watch(rehearsalRepositoryProvider);
      return repo.watchVotes(key.$1, key.$2);
    });

/// Stream provider that watches band songs.
final bandSongsProvider = StreamProvider.autoDispose.family<List<Song>, String>(
  (ref, bandId) {
    final songRepo = ref.watch(songRepositoryProvider);
    return songRepo.watchBandSongs(bandId);
  },
);

/// Provider that returns the count of shared setlists for a band.
///
/// autoDispose so it does not pin the autoDispose [bandSetlistsProvider] stream
/// alive after the band screen is gone.
final bandSetlistCountProvider = Provider.autoDispose.family<int, String>((
  ref,
  bandId,
) {
  return ref
          .watch(bandSetlistsProvider(bandId))
          .whenOrNull(data: (setlists) => setlists.length) ??
      0;
});

final liveSessionProvider = StreamProvider.autoDispose
    .family<LiveSession?, String>((ref, id) {
      return ref.watch(liveSessionRepositoryProvider).watch(id);
    });
