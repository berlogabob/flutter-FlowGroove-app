import '../models/canonical_song.dart';

/// Repository interface for canonical song data access
///
/// Read-only: the catalog is written on the server, not by the app.
///
/// Usage:
/// ```dart
/// final repo = CanonicalSongRepository();
/// final song = await repo.getById('song-id');
/// final results = await repo.search(query: 'bohemian');
/// ```
abstract class CanonicalSongRepository {
  /// Get a canonical song by ID
  ///
  /// Returns `null` if not found.
  Future<CanonicalSong?> getById(String id);

  /// Search canonical songs by query
  ///
  /// [query] - Search query (title, artist, or both)
  /// [limit] - Maximum results to return (default: 20)
  ///
  /// Returns list of matching songs sorted by relevance.
  Future<List<CanonicalSong>> search({required String query, int limit = 20});
}
