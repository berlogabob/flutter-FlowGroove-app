import 'package:hive/hive.dart';

import 'event_share_service.dart';

/// Clears the event copies and the legacy per-user Hive caches on logout.
///
/// The Hive cache-first data layer was removed in #91 (Firestore's built-in
/// offline persistence covers offline reads), so of those all that remains is
/// deleting the boxes older app versions left on disk.
class CacheService {
  static const _legacyBoxPrefixes = ['songs_', 'bands_', 'setlists_'];

  /// Clears all cached data for a user (on logout).
  Future<void> clearAllUserCache(String uid) async {
    try {
      await EventShareService.clearCopies(uid);
    } catch (e) {
      // Ignore errors when clearing cache
    }
    for (final prefix in _legacyBoxPrefixes) {
      try {
        final boxName = '$prefix$uid';
        if (await Hive.boxExists(boxName)) {
          await Hive.deleteBoxFromDisk(boxName);
        }
      } catch (e) {
        // Ignore errors when clearing cache
      }
    }
  }
}
