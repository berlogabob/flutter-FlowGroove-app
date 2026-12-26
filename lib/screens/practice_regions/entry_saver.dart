import 'dart:async';

import '../../models/song_lab.dart';
import '../../repositories/firestore_lab_repository.dart';
import '../../utils/confirmed_write.dart';

/// Saves the edits of one open recording.
class EntrySaver {
  EntrySaver(this._lab, SongLabEntry opened, {this.bandId})
    : _edits = LabEntryEdits(opened);

  final FirestoreLabRepository _lab;
  final LabEntryEdits _edits;
  final String? bandId;

  /// Sends only this edit: a band mate may have the same recording open.
  /// Still queued is not a failure, unless the edit must be [confirmed].
  Future<void> save(SongLabEntry updated, {bool confirmed = false}) async {
    final write = _edits.save(_lab, updated, bandId: bandId);
    if (confirmed) {
      await write;
    } else {
      await awaitServerAck(write);
    }
  }

  /// A title still in its field when the page closes. Nobody is left to hear
  /// about a failure.
  void saveTitleAtClose(SongLabEntry entry, String title) {
    if (title == (entry.title ?? '')) return;
    final named = entry.copyWith(title: title);
    final saved = _lab.saveChanges(entry, named, bandId: bandId);
    unawaited(saved.catchError((Object _) {}));
  }
}
