import 'dart:convert';
import 'dart:typed_data';

import '../models/midi_song.dart';
import '../models/song_lab.dart';
import '../models/user_error.dart';
import 'audio/midi/midi_song_meta_builder.dart';
import 'audio/midi/smf_parser.dart';
import 'audio/midi/smf_song_parser.dart';

class MidiImportPreview {
  const MidiImportPreview({
    required this.data,
    required this.meta,
    this.drumsCut = false,
  });

  final MidiSongData data;
  final MidiSongMeta meta;

  /// The extra drum pattern saved with the song leaves out later bars.
  final bool drumsCut;
}

MidiImportPreview previewMidiImport(Uint8List bytes, {MidiSongMeta? previous}) {
  final song = parseSmfSong(bytes);
  var drumsCut = false;
  try {
    final pattern = parseDrumSmf(bytes, onCut: () => drumsCut = true);
    // Without a hit in those bars no pattern is saved.
    drumsCut = drumsCut && pattern.hits.isNotEmpty;
  } on FormatException {
    drumsCut = false; // No pattern is saved from such a file.
  }
  return MidiImportPreview(
    data: song,
    meta: buildMidiSongMeta(song, previous: previous),
    drumsCut: drumsCut,
  );
}

/// Uploads the source file and builds an entry for the caller to persist.
Future<SongLabEntry> saveMidiImport({
  required Uint8List bytes,
  required MidiSongMeta meta,
  required String entryId,
  required String songId,
  required String? bandId,
  required String createdBy,
  required String title,
  required Future<String> Function(
    Uint8List bytes, {
    required String? bandId,
    required String songId,
    required String entryId,
    String ext,
    String contentType,
  })
  upload,
}) async {
  if (bytes.length >= 25 * 1024 * 1024) {
    throw const UserException('MIDI file is larger than 25MB');
  }

  Map<String, dynamic>? midi;
  if (meta.tracks.any((track) => track.effectiveRole == MidiRole.drums)) {
    try {
      final pattern = parseDrumSmf(bytes);
      if (pattern.hits.isNotEmpty && pattern.hits.length <= 4000) {
        midi = pattern.toJson();
      }
    } catch (_) {
      // Legacy compatibility must not prevent importing the full song.
    }
  }

  final now = DateTime.now();
  SongLabEntry buildEntry(String? fileUrl) => SongLabEntry(
    id: entryId,
    songId: songId,
    bandId: bandId,
    type: LabEntryType.midi,
    title: title,
    authorId: createdBy,
    createdAt: now,
    updatedAt: now,
    midiSong: meta.copyWith(fileUrl: fileUrl),
    midi: midi,
  );
  final entry = buildEntry(null);
  if (jsonEncode(entry.toJson()).length >= 900000) {
    throw const UserException('MIDI import is too large to save');
  }

  final url = await upload(
    bytes,
    bandId: bandId,
    songId: songId,
    entryId: entryId,
    ext: 'mid',
    contentType: 'audio/midi',
  );
  return buildEntry(url);
}
