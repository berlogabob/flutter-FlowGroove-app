/// What the setlist pages share: a write or a song load always ends in a
/// message, also with no connection.
library;

import 'package:material_ui/material_ui.dart';

import '../models/setlist.dart';
import '../models/song.dart';
import 'confirmed_write.dart';
import 'snackbar.dart';
import 'user_message.dart';

/// Shows [message], also when the page that started the work is gone.
void _say(BuildContext context, String message, {bool error = false}) {
  if (context.mounted) {
    showAppSnackBar(context, message, error: error);
  } else {
    showGlobalSnackBar(message, error: error);
  }
}

/// Waits up to [deadline] for [write]. Null when it was refused, which is said
/// here; a refusal that comes later is said then.
Future<WriteAck?> awaitSetlistWrite(
  BuildContext context,
  Future<void> write, {
  required String failed,
  // Shorter only where [write] is in Firestore's queue at once.
  Duration deadline = const Duration(seconds: 10),
}) async {
  try {
    return await awaitServerAck(
      write,
      deadline: deadline,
      onLate: (error, stack) {
        if (error == null) return;
        showGlobalSnackBar(
          userMessage(error, what: failed, stackTrace: stack),
          error: true,
        );
      },
    );
  } catch (e, stack) {
    final message = userMessage(e, what: failed, stackTrace: stack);
    if (context.mounted) _say(context, message, error: true);
    return null;
  }
}

String savedNote(WriteAck ack) =>
    ack == WriteAck.queued ? ', saved on this phone' : '';

/// Deletes [setlist] and offers Undo. [delete] and [restore] must not use the
/// page's `ref`: Undo can be tapped after the page is gone.
Future<void> deleteSetlistWithUndo(
  BuildContext context,
  Setlist setlist, {
  required Future<void> Function() delete,
  required Future<void> Function() restore,
}) async {
  final name = 'Setlist "${setlist.name}"';
  // Short: offline, the Undo must not be long in coming.
  const soon = Duration(seconds: 2);
  final deleted = await awaitSetlistWrite(
    context,
    delete(),
    failed: 'Could not delete the setlist.',
    deadline: soon,
  );
  if (deleted == null || !context.mounted) return;
  showAppSnackBar(
    context,
    '$name deleted${savedNote(deleted)}',
    actionLabel: 'Undo',
    analyticsAction: 'setlist_delete',
    onAction: () async {
      final restored = await awaitSetlistWrite(
        context,
        restore(),
        failed: 'Could not restore the setlist.',
        deadline: soon,
      );
      if (restored == null) return;
      final message = '$name restored${savedNote(restored)}';
      if (context.mounted) {
        showAppSnackBar(context, message);
      } else {
        showGlobalSnackBar(message);
      }
    },
  );
}

/// Loads a setlist's songs and hands them to [use]. A failed load is said,
/// with Retry, which calls [reload] first.
Future<void> withSetlistSongs(
  BuildContext context, {
  required Future<List<Song>> Function() load,
  required VoidCallback reload,
  required Future<void> Function(List<Song> songs) use,
}) async {
  final List<Song> songs;
  try {
    // A failing provider keeps retrying, and its future waits with it.
    songs = await load().timeout(const Duration(seconds: 10));
  } catch (e, stack) {
    if (!context.mounted) return;
    showAppSnackBar(
      context,
      userMessage(e, what: 'Could not load songs.', stackTrace: stack),
      error: true,
      actionLabel: 'Retry',
      onAction: () {
        if (!context.mounted) return;
        reload();
        withSetlistSongs(context, load: load, reload: reload, use: use);
      },
    );
    return;
  }
  if (context.mounted) await use(songs);
}
