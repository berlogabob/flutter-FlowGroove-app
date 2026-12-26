import 'package:flowgroove/models/band.dart';
import 'package:flowgroove/models/event_kit.dart';
import 'package:flowgroove/models/event_suggestion.dart';
import 'package:flowgroove/models/setlist.dart';
import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/repositories/repositories.dart';
import 'package:flutter_test/flutter_test.dart';

/// Mock SongRepository for testing.
///
/// Provides in-memory storage for song operations,
/// enabling unit tests without Firebase dependencies.
class MockSongRepository implements SongRepository {
  final _songs = <String, Song>{};
  final _bandSongs = <String, Map<String, Song>>{};

  @override
  Future<void> saveSong(Song song, {String? uid}) async {
    _songs[song.id] = song;
  }

  @override
  Future<void> deleteSong(String songId, {String? uid}) async {
    _songs.remove(songId);
  }

  @override
  Future<void> updateSong(Song song, {String? uid}) async {
    if (!_songs.containsKey(song.id)) {
      throw Exception('Song not found');
    }
    _songs[song.id] = song;
  }

  @override
  Future<bool> updateSongFields(
    String songId, {
    Map<String, dynamic> fields = const {},
    List<String> addTags = const [],
    String? uid,
    String? bandId,
  }) async {
    final songs = bandId == null ? _songs : _bandSongs[bandId];
    final song = songs?[songId];
    if (song == null) throw Exception('Song not found');
    songs![songId] = Song.fromJson({
      ...song.toJson(),
      ...fields,
      'tags': {...song.tags, ...addTags}.toList(),
    });
    return false;
  }

  @override
  Future<void> revertSongToCanonical(Song song, {String? uid}) async {
    if (!_songs.containsKey(song.id)) {
      throw Exception('Song not found');
    }
    _songs[song.id] = song;
  }

  @override
  Stream<List<Song>> watchSongs(String uid) {
    return Stream.value(_songs.values.toList());
  }

  @override
  Future<void> addSongToBand({
    required Song song,
    required String bandId,
    String? contributorId,
    String? contributorName,
  }) async {
    _bandSongs.putIfAbsent(bandId, () => {});
    final now = DateTime.now();
    _bandSongs[bandId]![song.id] = song.copyWith(
      bandId: bandId,
      originalOwnerId: song.originalOwnerId ?? contributorId ?? 'test-user',
      originalSongId: song.originalSongId ?? song.id,
      contributedBy: contributorName ?? 'Test User',
      isCopy: true,
      contributedAt: now,
      updatedAt: now,
    );
  }

  @override
  Future<void> addSongToBandById(String songId, String bandId) async {
    final song = _songs[songId];
    if (song == null) {
      throw Exception('Song not found');
    }
    await addSongToBand(song: song, bandId: bandId);
  }

  @override
  Future<void> saveBandSong(Song song, String bandId) async {
    _bandSongs.putIfAbsent(bandId, () => {});
    _bandSongs[bandId]![song.id] = song;
  }

  @override
  Stream<List<Song>> watchBandSongs(String bandId) {
    final songs = _bandSongs[bandId]?.values.toList() ?? [];
    return Stream.value(songs);
  }

  @override
  Future<void> deleteBandSong(String bandId, String songId) async {
    _bandSongs[bandId]?.remove(songId);
  }

  @override
  Future<void> updateBandSong(Song song, String bandId) async {
    if (_bandSongs[bandId]?[song.id] == null) {
      throw Exception('Song not found in band');
    }
    _bandSongs[bandId]![song.id] = song;
  }

  @override
  Future<void> saveSongEdit(
    Song edited, {
    required Song original,
    String? uid,
    String? bandId,
  }) => bandId != null
      ? updateBandSong(edited, bandId)
      : updateSong(edited, uid: uid);

  @override
  Future<void> revertBandSongToCanonical(Song song, String bandId) async {
    if (_bandSongs[bandId]?[song.id] == null) {
      throw Exception('Song not found in band');
    }
    _bandSongs[bandId]![song.id] = song;
  }

  /// Helper method to get songs for testing.
  List<Song> get songs => _songs.values.toList();

  /// Helper method to get band songs for testing.
  @override
  Future<List<Song>> getSongs(String uid) async {
    return _songs.values.toList();
  }

  @override
  Future<List<Song>> getBandSongs(String bandId) async {
    return _bandSongs[bandId]?.values.toList() ?? [];
  }
}

/// Mock BandRepository for testing.
class MockBandRepository implements BandRepository {
  final _bands = <String, Band>{};
  final _userBands = <String, Set<String>>{};

  @override
  Future<void> saveBand(Band band, {String? uid}) async {
    _bands[band.id] = band;
    if (uid != null) {
      _userBands.putIfAbsent(uid, () => {});
      _userBands[uid]!.add(band.id);
    }
  }

  @override
  Future<void> deleteBand(String bandId, {String? uid}) async {
    _bands.remove(bandId);
    if (uid != null) {
      _userBands[uid]?.remove(bandId);
    }
  }

  @override
  Future<void> saveBandBatch(Band band, {String? uid}) async {
    // The real one is a single atomic batch across the global band document
    // and the user's reference; in memory that is just both writes.
    _bands[band.id] = band;
    if (uid != null) {
      _userBands.putIfAbsent(uid, () => {});
      _userBands[uid]!.add(band.id);
    }
  }

  @override
  Stream<List<Band>> watchBands(String uid) {
    final bandIds = _userBands[uid] ?? {};
    final bands = bandIds.map((id) => _bands[id]!).whereType<Band>().toList();
    return Stream.value(bands);
  }

  @override
  Future<void> saveBandToGlobal(Band band) async {
    _bands[band.id] = band;
  }

  @override
  Future<void> saveBandEdit(
    Band edited, {
    required Band original,
    String? uid,
  }) async {
    if (_bands.containsKey(edited.id)) _bands[edited.id] = edited;
  }

  @override
  Future<Band?> getBandByInviteCode(String code) async {
    try {
      return _bands.values.firstWhere((band) => band.inviteCode == code);
    } on StateError {
      return null;
    }
  }

  @override
  Future<bool> isInviteCodeTaken(String code) async {
    return _bands.values.any((band) => band.inviteCode == code);
  }

  @override
  Future<void> addUserToBand(String bandId, {String? userId}) async {
    if (userId == null) return;
    _userBands.putIfAbsent(userId, () => {});
    _userBands[userId]!.add(bandId);
  }

  @override
  Future<void> removeUserFromBand(String bandId, {String? userId}) async {
    if (userId == null) return;
    _userBands[userId]?.remove(bandId);
  }

  /// Helper method to get bands for testing.
  List<Band> get bands => _bands.values.toList();
}

/// Mock SetlistRepository for testing.
class MockSetlistRepository implements SetlistRepository {
  final _setlists = <String, Setlist>{};
  final _bandSetlists = <String, Map<String, Setlist>>{};

  @override
  Future<void> saveSetlist(Setlist setlist, {String? uid}) async {
    _setlists[setlist.id] = setlist;
  }

  @override
  Future<void> deleteSetlist(String setlistId, {String? uid}) async {
    _setlists.remove(setlistId);
  }

  @override
  Stream<List<Setlist>> watchSetlists(String uid) {
    return Stream.value(_setlists.values.toList());
  }

  @override
  Future<void> saveBandSetlist(Setlist setlist, String bandId) async {
    _bandSetlists.putIfAbsent(bandId, () => {});
    _bandSetlists[bandId]![setlist.id] = setlist.copyWith(bandId: bandId);
  }

  @override
  Future<SetlistEditResult> saveSetlistEdit(
    Setlist edited, {
    required Setlist original,
    String? uid,
  }) async {
    if (edited.bandId.isEmpty) {
      await saveSetlist(edited, uid: uid);
    } else {
      await saveBandSetlist(edited, edited.bandId);
    }
    return (saved: edited, bothChanged: const <String>{});
  }

  @override
  Future<void> deleteBandSetlist(String bandId, String setlistId) async {
    _bandSetlists[bandId]?.remove(setlistId);
  }

  @override
  Stream<List<Setlist>> watchBandSetlists(String bandId) {
    return Stream.value(_bandSetlists[bandId]?.values.toList() ?? []);
  }

  /// uid -> the events they were invited to as a guest, mirroring
  /// `users/{uid}/eventInvites`. Server-written in production, so tests seed it
  /// directly rather than deriving it from a setlist field — there is no longer
  /// any grant on the setlist document to derive from.
  final Map<String, List<Setlist>> eventInvites = {};

  @override
  Stream<List<Setlist>> watchGuestEvents(String uid) =>
      Stream.value(eventInvites[uid] ?? const []);

  /// Suggestions seeded per (bandId, setlistId), mirroring the subcollection.
  final suggestions = <String, List<EventSuggestion>>{};

  @override
  Stream<List<EventSuggestion>> watchSetlistSuggestions(
    String? bandId,
    String setlistId, {
    String? ownerUid,
  }) => Stream.value(suggestions['$bandId/$setlistId'] ?? const []);

  /// Event-kit area writes, in order: (setlistId, area, value, bandId).
  final eventKitWrites =
      <({String setlistId, String area, Object? value, String? bandId})>[];

  @override
  Future<void> updateEventKitArea({
    required String setlistId,
    required String area,
    required Object? value,
    String? bandId,
    String? uid,
  }) async {
    eventKitWrites.add((
      setlistId: setlistId,
      area: area,
      value: value,
      bandId: bandId,
    ));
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
    await updateEventKitArea(
      setlistId: setlistId,
      area: area,
      value: after.toJson()[area],
      bandId: bandId,
      uid: uid,
    );
    return (value: null, bothChanged: const <String>{});
  }

  /// Helper method to get setlists for testing.
  List<Setlist> get setlists => _setlists.values.toList();

  /// Helper method to get band setlists for testing.
  List<Setlist> getBandSetlists(String bandId) =>
      _bandSetlists[bandId]?.values.toList() ?? [];
}
