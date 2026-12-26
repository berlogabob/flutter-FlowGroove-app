import 'dart:async';

import 'package:uuid/uuid.dart';

import '../../models/song_lab.dart';
import '../../repositories/firestore_lab_repository.dart';
import '../../repositories/firestore_timeout.dart' show WriteStillWaiting;
import '../../services/audio/audio_note_edit.dart';
import '../../services/save_state.dart';

/// Saves the edits of one open recording. For the user they are one thing:
/// saved, on this phone, or not saved, see [Saves].
class EntrySaver {
  EntrySaver(
    this._lab,
    SongLabEntry opened, {
    required this._saves,
    required this.account,
    this.bandId,
  }) : _edits = LabEntryEdits(opened),
       _latest = opened;

  final FirestoreLabRepository _lab;
  final LabEntryEdits _edits;
  final Saves _saves;
  final String account;
  final String? bandId;

  final _id = const Uuid().v4();
  SongLabEntry _latest;

  /// Edits the server has not answered yet.
  final _open = <Future<void>>{};

  /// Sends only this edit: a band mate may have the same recording open.
  /// Never throws; [Saves] keeps an edit that was refused, also after the
  /// page is closed.
  Future<SaveResult> save(SongLabEntry updated) {
    _latest = updated;
    final title = updated.title ?? '';
    return _saves.save(
      account: account,
      id: _id,
      what: title.isEmpty ? 'Your recording' : 'Recording "$title"',
      text: _asText(updated),
      write: () {
        final write = _edits.save(_lab, _latest, bandId: bandId);
        _open.add(write);
        unawaited(_answered(write).then((_) => _open.remove(write)));
        // An earlier edit that is refused now is not part of this one.
        return allWrites([..._open]);
      },
    );
  }

  /// Ends when the server has taken [updated]; throws when it did not.
  Future<void> saveConfirmed(SongLabEntry updated) async {
    await _edits.save(_lab, updated, bandId: bandId);
    _latest = updated;
    // It carried what was refused before.
    await _saves.remove(UnsavedText(id: _id, what: '', text: ''));
  }

  /// A drawing made from the sound, not an edit: nobody is told.
  Future<void> savePeaks(SongLabEntry updated) =>
      _edits.save(_lab, updated, bandId: bandId);

  /// A title still in its field when the page closes.
  void saveTitleAtClose(SongLabEntry entry, String title) {
    if (title == (entry.title ?? '')) return;
    unawaited(save(entry.copyWith(title: title)));
  }

  static Future<void> _answered(Future<void> write) async {
    try {
      await write;
    } on WriteStillWaiting catch (e) {
      await _answered(e.write);
    } catch (_) {}
  }

  static String _asText(SongLabEntry entry) => [
    if ((entry.title ?? '').isNotEmpty) entry.title!,
    if (entry.grid case final grid?) '${grid.bpm.round()} BPM',
    for (final region in entry.regions)
      '${formatTimestamp(region.startMs)} ${region.name}'.trimRight(),
    for (final note in entryNotes(entry))
      '${formatTimestamp(note.ms)} ${note.text}',
  ].join('\n');
}
