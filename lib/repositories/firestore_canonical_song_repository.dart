import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/canonical_song.dart';
import 'canonical_song_repository.dart';

/// Firestore implementation of [CanonicalSongRepository]
///
/// Provides Firestore-based data access for canonical songs.
/// Includes query optimization, error handling, and data validation.
class FirestoreCanonicalSongRepository implements CanonicalSongRepository {
  FirestoreCanonicalSongRepository({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;
  final FirebaseFirestore _firestore;
  final String _collectionName = 'canonical_songs';

  CollectionReference<Map<String, dynamic>> get _collection =>
      _firestore.collection(_collectionName);

  @override
  Future<CanonicalSong?> getById(String id) async {
    try {
      final doc = await _collection.doc(id).get();

      if (!doc.exists) return null;

      return CanonicalSong.fromJson(doc.data()!);
    } catch (e) {
      throw RepositoryException(
        'Failed to get canonical song by ID: $id',
        originalError: e,
      );
    }
  }

  @override
  Future<List<CanonicalSong>> search({
    required String query,
    int limit = 20,
  }) async {
    try {
      // Normalize query
      final normalizedQuery = query.toLowerCase().trim();

      // Use prefix search on normalized title
      final snapshot = await _collection
          .where('normalizedTitle', isGreaterThanOrEqualTo: normalizedQuery)
          .where(
            'normalizedTitle',
            isLessThanOrEqualTo: '$normalizedQuery\uf8ff',
          )
          .limit(limit)
          .get();

      return snapshot.docs
          .map((doc) => CanonicalSong.fromJson(doc.data()))
          .toList();
    } catch (e) {
      throw RepositoryException(
        'Failed to search canonical songs: $query',
        originalError: e,
      );
    }
  }
}

/// Exception thrown by repository operations
class RepositoryException implements Exception {
  const RepositoryException(this.message, {this.originalError});
  final String message;
  final dynamic originalError;

  @override
  String toString() {
    if (originalError != null) {
      return 'RepositoryException: $message - Original: $originalError';
    }
    return 'RepositoryException: $message';
  }
}
