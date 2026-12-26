import '../models/band.dart';

/// Repository interface for Band data operations.
///
/// Defines the contract for band-related CRUD operations,
/// abstracting away the underlying data source (Firestore, cache, etc.).
///
/// This interface enables:
/// - Testability through dependency injection
/// - Swappable data sources
/// - Clear separation of concerns
abstract class BandRepository {
  /// Saves a band reference to the user's collection.
  Future<void> saveBand(Band band, {String? uid});

  /// Deletes a band reference from the user's collection.
  Future<void> deleteBand(String bandId, {String? uid});

  /// Watches bands for a user in real-time.
  Stream<List<Band>> watchBands(String uid);

  /// Saves a band to the global 'bands' collection.
  Future<void> saveBandToGlobal(Band band);

  /// Saves what [edited] changed since [original] in the band's name,
  /// description, tags, picture and invite code, on top of the newest stored
  /// copy; never the members. Use this for every edit of a stored band.
  ///
  /// A name or description someone else changed meanwhile is not replaced at
  /// first: that is an `EditClash`, and saving again replaces it.
  Future<void> saveBandEdit(Band edited, {required Band original, String? uid});

  /// Writes a band to BOTH the global `bands/{id}` collection and the user's
  /// `users/{uid}/bands/{id}` reference in a single atomic batch (one round
  /// trip) instead of two sequential `set` calls — used on band create/edit.
  Future<void> saveBandBatch(Band band, {String? uid});

  /// Gets a band by invite code from global collection.
  Future<Band?> getBandByInviteCode(String code);

  /// Checks if invite code is already taken.
  Future<bool> isInviteCodeTaken(String code);

  /// Adds user reference to a band (for joining).
  Future<void> addUserToBand(String bandId, {String? userId});

  /// Removes user reference from a band (for leaving).
  Future<void> removeUserFromBand(String bandId, {String? userId});
}
