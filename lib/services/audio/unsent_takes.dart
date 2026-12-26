/// Recordings that are not saved yet. A take is written here before its upload
/// and removed once its Lab entry is saved, so a lost connection, a refused
/// request or a restart cannot lose it. Not a queue: nothing is sent unless the
/// person asks.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../models/audio_region.dart';
import '../../models/song_lab.dart';

/// One take and everything its Lab entry will need.
class UnsentTake {
  const UnsentTake({
    required this.id,
    required this.uid,
    required this.songId,
    required this.ext,
    required this.createdAt,
    this.bandId,
    this.title,
    this.notes,
    this.peaks = const [],
    this.peaksRms = false,
    this.regions = const [],
    this.url,
  });

  factory UnsentTake.fromJson(Map<String, dynamic> json) => UnsentTake(
    id: json['id'] as String,
    uid: json['uid'] as String,
    songId: json['songId'] as String,
    ext: json['ext'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    bandId: json['bandId'] as String?,
    title: json['title'] as String?,
    notes: json['notes'] as String?,
    peaks: [for (final peak in json['peaks'] as List) peak as int],
    peaksRms: json['peaksRms'] as bool,
    regions: [
      for (final region in json['regions'] as List)
        AudioRegion.fromJson(region as Map<String, dynamic>),
    ],
    url: json['url'] as String?,
  );

  /// The id of the Lab entry to be, so sending twice writes one entry.
  final String id;
  final String uid;
  final String songId;
  final String? bandId;
  final String ext;
  final DateTime createdAt;
  final String? title;
  final String? notes;
  final List<int> peaks;
  final bool peaksRms;
  final List<AudioRegion> regions;

  /// Set once the audio is uploaded and only the entry is left to save.
  final String? url;

  Map<String, dynamic> toJson() => {
    'id': id,
    'uid': uid,
    'songId': songId,
    'ext': ext,
    'createdAt': createdAt.toIso8601String(),
    'bandId': bandId,
    'title': title,
    'notes': notes,
    'peaks': peaks,
    'peaksRms': peaksRms,
    'regions': [for (final region in regions) region.toJson()],
    'url': url,
  };

  UnsentTake uploadedTo(String url) =>
      UnsentTake.fromJson({...toJson(), 'url': url});

  SongLabEntry entry(String url) => SongLabEntry(
    id: id,
    songId: songId,
    bandId: bandId,
    type: LabEntryType.recording,
    title: title,
    body: notes,
    authorId: uid,
    createdAt: createdAt,
    updatedAt: createdAt,
    attachmentIds: [url],
    peaks: peaks,
    peaksRms: peaksRms,
    regions: regions,
  );
}

/// Each take is an audio file and a JSON file in the app's own storage. Where
/// there is no disk (web), or it cannot be written, the take is held in memory.
class UnsentTakes extends ChangeNotifier {
  UnsentTakes({Future<Directory?> Function()? directory})
    : _directory = directory ?? _appDirectory;

  final Future<Directory?> Function() _directory;
  final _memory = <String, ({UnsentTake take, Uint8List bytes})>{};
  final _sending = <String>{};

  /// Takes the recording sheet still holds, which are not offered yet.
  final _live = <String>{};

  static Future<Directory?> _appDirectory() async => kIsWeb
      ? null
      : Directory(
          '${(await getApplicationSupportDirectory()).path}/unsent_takes',
        );

  Future<Directory?> _disk() async {
    try {
      return await _directory();
    } catch (e) {
      debugPrint('[UnsentTakes] no storage folder: $e');
      return null;
    }
  }

  static File _details(Directory dir, String id) =>
      File('${dir.path}/$id.json');

  static File _audio(Directory dir, UnsentTake take) {
    final safe = RegExp(r'^[a-zA-Z0-9]{1,8}$').hasMatch(take.ext);
    return File('${dir.path}/${take.id}.${safe ? take.ext : 'audio'}');
  }

  /// Written whole or not at all: a half-written file must not replace one.
  static Future<void> _write(File file, List<int> bytes) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);
  }

  /// A take about to be recorded, written while it comes in.
  TakeDraft draft(UnsentTake take) {
    _live.add(take.id);
    return TakeDraft._(this, take);
  }

  void _offer(String id) {
    if (_live.remove(id)) notifyListeners();
  }

  Future<void> keep(UnsentTake take, Uint8List bytes) async {
    final dir = await _disk();
    try {
      if (dir == null) throw const FileSystemException('no disk');
      await dir.create(recursive: true);
      await _write(_audio(dir, take), bytes);
      // Last: a take exists once its details do.
      await _write(
        _details(dir, take.id),
        utf8.encode(jsonEncode(take.toJson())),
      );
    } catch (e) {
      debugPrint('[UnsentTakes] held in memory: $e');
      _memory[take.id] = (take: take, bytes: bytes);
    }
    notifyListeners();
  }

  /// Records a change to a kept take, such as its upload.
  Future<void> update(UnsentTake take) async {
    final held = _memory[take.id];
    if (held != null) {
      _memory[take.id] = (take: take, bytes: held.bytes);
    } else {
      try {
        final dir = await _disk();
        if (dir != null) {
          await _write(
            _details(dir, take.id),
            utf8.encode(jsonEncode(take.toJson())),
          );
        }
      } catch (e) {
        // The take is still there; a retry uploads it again.
        debugPrint('[UnsentTakes] update failed: $e');
      }
    }
    notifyListeners();
  }

  /// This account's takes, newest first.
  Future<List<UnsentTake>> of(String uid) async {
    final takes = [for (final held in _memory.values) held.take];
    try {
      final dir = await _disk();
      if (dir != null && await dir.exists()) {
        await for (final file in dir.list()) {
          if (file is! File || !file.path.endsWith('.json')) continue;
          try {
            final take = UnsentTake.fromJson(
              jsonDecode(await file.readAsString()) as Map<String, dynamic>,
            );
            if (await _audio(dir, take).exists()) takes.add(take);
          } catch (e) {
            debugPrint('[UnsentTakes] unreadable take: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('[UnsentTakes] list failed: $e');
    }
    return takes
        .where((take) => take.uid == uid && !_live.contains(take.id))
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<Uint8List?> bytesOf(UnsentTake take) async {
    final held = _memory[take.id];
    if (held != null) return held.bytes;
    try {
      final dir = await _disk();
      return dir == null ? null : await _audio(dir, take).readAsBytes();
    } catch (e) {
      debugPrint('[UnsentTakes] read failed: $e');
      return null;
    }
  }

  Future<void> remove(String id) async {
    if (_memory.remove(id) == null) {
      try {
        final dir = await _disk();
        if (dir != null && await dir.exists()) {
          // Details first, then the audio and anything half written.
          final details = _details(dir, id);
          if (await details.exists()) await details.delete();
          await for (final file in dir.list()) {
            if (file.uri.pathSegments.last.startsWith('$id.')) {
              await file.delete();
            }
          }
        }
      } catch (e) {
        debugPrint('[UnsentTakes] remove failed: $e');
      }
    }
    notifyListeners();
  }

  bool isSending(String id) => _sending.contains(id);

  /// Marks takes as being sent. False when one of them already is, so the same
  /// take never goes out twice at once.
  bool claim(List<String> ids) {
    if (ids.any(_sending.contains)) return false;
    _sending.addAll(ids);
    notifyListeners();
    return true;
  }

  void release(List<String> ids) {
    _sending.removeAll(ids);
    notifyListeners();
  }
}

/// A take on its way to the disk piece by piece, so that a crash leaves
/// everything played until then. Where there is no disk it does nothing.
class TakeDraft {
  TakeDraft._(this._store, this._take);

  final UnsentTakes _store;
  final UnsentTake _take;
  Future<void> _writes = Future.value();
  RandomAccessFile? _file;
  bool _closed = false;

  void add(Uint8List chunk) {
    if (!_closed) _writes = _writes.then((_) => _append(chunk));
  }

  Future<void> _append(Uint8List chunk) async {
    try {
      final file = _file;
      if (file != null) {
        await file.writeFrom(chunk);
        return;
      }
      final dir = await _store._disk();
      if (dir == null) {
        _closed = true;
        return;
      }
      await dir.create(recursive: true);
      _file = await UnsentTakes._audio(dir, _take).open(mode: FileMode.write);
      await _file!.writeFrom(chunk);
      await UnsentTakes._write(
        UnsentTakes._details(dir, _take.id),
        utf8.encode(jsonEncode(_take.toJson())),
      );
    } catch (e) {
      // The recording itself goes on in memory.
      debugPrint('[TakeDraft] not written: $e');
      _closed = true;
    }
  }

  /// Ends the writing. The take is offered on the Recorder page from now on,
  /// or with [discard] deleted.
  Future<void> close({bool discard = false}) async {
    _closed = true;
    await _writes;
    try {
      final file = _file;
      _file = null;
      await file?.close();
    } catch (e) {
      debugPrint('[TakeDraft] close failed: $e');
    }
    if (discard) {
      await _store.remove(_take.id);
    } else {
      _store._offer(_take.id);
    }
  }
}

final unsentTakesProvider = Provider<UnsentTakes>((ref) => UnsentTakes());
