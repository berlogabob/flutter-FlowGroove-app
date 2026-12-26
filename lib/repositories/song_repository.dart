import '../models/song.dart';

/// Repository interface for Song data operations.
///
/// Defines the contract for song-related CRUD operations,
/// abstracting away the underlying data source (Firestore, cache, etc.).
///
/// This interface enables:
/// - Testability through dependency injection
/// - Swappable data sources
/// - Clear separation of concerns
///
/// Without a connection a write waits on the device and its future with it:
/// screens wait through `awaitServerAck`, which says "queued" after 10 s.
abstract class SongRepository {
  /// Saves a song to the user's personal collection.
  Future<void> saveSong(Song song, {String? uid});

  /// Deletes a song from the user's personal collection.
  Future<void> deleteSong(String songId, {String? uid});

  /// Updates a song in the user's personal collection. Writes every field: for
  /// an edit use [saveSongEdit].
  Future<void> updateSong(Song song, {String? uid});

  /// Saves what [edited] changed since [original], and nothing else, on top of
  /// the newest stored copy. When someone else changed the same text or value
  /// meanwhile nothing is written and an `EditClash` is thrown.
  ///
  /// The song is in the band [bandId], or in the library of [uid].
  Future<void> saveSongEdit(
    Song edited, {
    required Song original,
    String? uid,
    String? bandId,
  });

  /// Changes only [fields] (names in `SongDeltaField`, values as in
  /// [Song.toJson]) of a stored song and adds [addTags] to its tags. The rest
  /// stays as it is stored now, so no copy of the song is needed to save.
  ///
  /// The song is in the band [bandId], or in the library of [uid]. True when
  /// there is no connection and the change waits on the device to be sent.
  Future<bool> updateSongFields(
    String songId, {
    Map<String, dynamic> fields = const {},
    List<String> addTags = const [],
    String? uid,
    String? bandId,
  });

  /// Reverts a linked personal v2 song back to its canonical defaults.
  Future<void> revertSongToCanonical(Song song, {String? uid});

  /// Watches songs for a user in real-time.
  Stream<List<Song>> watchSongs(String uid);

  /// Adds a song to a band's song collection.
  Future<void> addSongToBand({
    required Song song,
    required String bandId,
    String? contributorId,
    String? contributorName,
  });

  /// Add an existing song to a band by song ID.
  Future<void> addSongToBandById(String songId, String bandId);

  /// Saves a song to a band's collection.
  Future<void> saveBandSong(Song song, String bandId);

  /// Watches songs for a specific band.
  Stream<List<Song>> watchBandSongs(String bandId);

  /// Deletes a song from a band's collection.
  Future<void> deleteBandSong(String bandId, String songId);

  /// Updates a song in a band's collection.
  Future<void> updateBandSong(Song song, String bandId);

  /// Reverts a linked band v2 song back to its canonical defaults.
  Future<void> revertBandSongToCanonical(Song song, String bandId);

  /// Get all songs for a user
  Future<List<Song>> getSongs(String uid);

  /// Get all songs for a band
  Future<List<Song>> getBandSongs(String bandId);
}
