import 'package:flowgroove/models/event_kit.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/repositories/setlist_repository.dart';
import 'package:flowgroove/services/firestore_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Forwards edits to a (mock) FirestoreService, so screen tests can check
/// every setlist save in one place, whichever way the screen sends it.
class SetlistRepositoryOverService extends Fake implements SetlistRepository {
  SetlistRepositoryOverService(this.service);

  final FirestoreService service;

  @override
  Future<SetlistEditResult> saveSetlistEdit(
    Setlist edited, {
    required Setlist original,
    String? uid,
  }) async {
    if (edited.bandId.isEmpty) {
      await service.saveSetlist(edited, uid: uid);
    } else {
      await service.saveBandSetlist(edited, edited.bandId);
    }
    return (saved: edited, bothChanged: const <String>{});
  }

  @override
  Future<EventKitEditResult> editEventKitArea({
    required String setlistId,
    required String area,
    required EventKit before,
    required EventKit after,
    String? bandId,
    String? uid,
  }) async {
    await service.updateEventKitArea(
      setlistId: setlistId,
      area: area,
      value: after.toJson()[area],
      bandId: bandId,
      uid: uid,
    );
    return (value: null, bothChanged: const <String>{});
  }
}
