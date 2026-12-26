import 'dart:async';

import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flowgroove/repositories/song_repository.dart';
import 'package:flowgroove/services/canonical_song_function_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records what the song form writes. A write waits for [gate] when set, and a
/// library read for [readGate]; [onWrite] and [readError] make them fail.
class FakeSongRepository extends Fake implements SongRepository {
  final writes = <Song>[];
  List<Song> library = [];

  /// What the lists on this phone show; null while they load.
  List<Song>? onPhone;
  int reads = 0;
  Completer<void>? gate;
  Completer<void>? readGate;
  Exception? readError;
  void Function(Song song)? onWrite;

  Future<void> _write(Song song) async {
    writes.add(song);
    await gate?.future;
    onWrite?.call(song);
  }

  Future<List<Song>> _read() async {
    reads++;
    await readGate?.future;
    if (readError case final error?) throw error;
    return library;
  }

  @override
  Future<void> saveSong(Song song, {String? uid}) => _write(song);
  @override
  Future<void> updateSong(Song song, {String? uid}) => _write(song);
  @override
  Future<void> saveBandSong(Song song, String bandId) => _write(song);
  @override
  Future<void> updateBandSong(Song song, String bandId) => _write(song);
  @override
  Future<void> saveSongEdit(
    Song edited, {
    required Song original,
    String? uid,
    String? bandId,
  }) => _write(edited);
  @override
  Future<List<Song>> getSongs(String uid) => _read();
  @override
  Future<List<Song>> getBandSongs(String bandId) => _read();
  @override
  Stream<List<Song>> watchSongs(String uid) => _watch();
  @override
  Stream<List<Song>> watchBandSongs(String bandId) => _watch();

  Stream<List<Song>> _watch() =>
      onPhone == null ? const Stream.empty() : Stream.value(onPhone!);
}

/// Answers every catalog request with [id], after [gate] when set.
class FakeCatalogService extends Fake implements CanonicalSongFunctionService {
  FakeCatalogService(this.id);
  final String id;
  Completer<void>? gate;
  Exception? error;

  @override
  Future<EnsureCanonicalSongResult> ensureFromSuggestion(
    SongSuggestion suggestion,
  ) async {
    await gate?.future;
    if (error case final e?) throw e;
    return EnsureCanonicalSongResult(canonicalSongId: id, canonicalRevision: 1);
  }
}
