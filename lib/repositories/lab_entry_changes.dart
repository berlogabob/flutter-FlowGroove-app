/// What an edit changed on a Song Lab entry, put on top of the entry as it is
/// stored now: two people can edit one recording or MIDI song, and neither
/// save may carry the other's part back to how it was.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../models/audio_region.dart' show minEdgeMs, minRegionMs;
import '../models/song_lab.dart';
import '../services/audio/audio_note_edit.dart'
    show bodyWithoutMarkers, entryNotes;

typedef _Json = Map<String, dynamic>;

/// The stored fields to write for the edit from [before] to [after]; a null
/// value removes the field and `midiSong.x` is a field inside `midiSong`.
/// Empty when nothing changed.
///
/// Regions, notes and tracks are lists that are stored whole, so they need
/// [stored], the entry as it is now; without it, [before] stands in.
Map<String, Object?> labEntryUpdate(
  SongLabEntry before,
  SongLabEntry after, {
  Map<String, dynamic>? stored,
}) {
  final a = before.toJson();
  final b = after.toJson();
  final now = stored ?? a;
  // Times in another file mean something else: nothing to merge with.
  final newFile = !_same(before.attachmentIds, after.attachmentIds);
  const special = {'updatedAt', 'regions', 'notes', 'midiSong'};
  final update = <String, Object?>{
    for (final key in {...a.keys, ...b.keys})
      if (!special.contains(key) && !_same(a[key] ?? '', b[key] ?? ''))
        key: b[key],
  };

  if (!_same(a['regions'], b['regions'])) {
    update['regions'] = newFile
        ? b['regions']
        : _mergeRegions(
            _list(a['regions']),
            _list(b['regions']),
            _list(now['regions']),
          );
  }

  final oldNotes = entryNotes(before);
  final newNotes = entryNotes(after);
  if (!_same(a['notes'], b['notes']) ||
      !_same(_notesJson(oldNotes), _notesJson(newNotes))) {
    final notes = newFile
        ? newNotes
        : ({
            // A note has no id: its time and text are what it is.
            for (final note in entryNotes(SongLabEntry.fromJson(now)))
              if (!oldNotes.contains(note) || newNotes.contains(note)) note,
            for (final note in newNotes)
              if (!oldNotes.contains(note)) note,
          }.toList()..sort((x, y) => x.ms.compareTo(y.ms)));
    update['notes'] = notes.isEmpty ? null : _notesJson(notes);
    // Notes used to be lines of the body; the rest of it is not this edit's.
    if ((after.body ?? '') == bodyWithoutMarkers(before.body)) {
      final body = now['body'] as String? ?? '';
      final text = bodyWithoutMarkers(body);
      update.remove('body');
      if (text != body) update['body'] = text;
    }
  }

  final oldMidi = a['midiSong'] as _Json?;
  final newMidi = b['midiSong'] as _Json?;
  if (oldMidi == null || newMidi == null || now['midiSong'] is! Map) {
    if (!_same(oldMidi, newMidi)) update['midiSong'] = newMidi;
  } else {
    for (final key in {...oldMidi.keys, ...newMidi.keys}) {
      if (_same(oldMidi[key], newMidi[key])) continue;
      update['midiSong.$key'] = key == 'tracks'
          ? _mergeTracks(
              _list(oldMidi[key]),
              _list(newMidi[key]),
              _list((now['midiSong'] as Map)[key]),
            )
          : newMidi[key];
    }
  }

  if (update.isNotEmpty) update['updatedAt'] = b['updatedAt'];
  return update;
}

/// Whether [update] holds something that is only right on top of the entry as
/// it is stored now: a merged list, or times inside its audio file.
bool labUpdateNeedsStored(Map<String, Object?> update) => const {
  'regions',
  'notes',
  'midiSong.tracks',
  'grid',
  'peaks',
  'peaksRms',
  'attachmentIds',
}.any(update.containsKey);

/// [current] with the edit from [before] to [after] on top.
SongLabEntry mergeLabEntry(
  SongLabEntry before,
  SongLabEntry after,
  SongLabEntry current,
) {
  final json = current.toJson();
  final update = labEntryUpdate(before, after, stored: json);
  if (update.isEmpty) return current;
  update.forEach((key, value) {
    final path = key.split('.');
    final map = path.length == 1 ? json : json[path.first] as _Json;
    value == null ? map.remove(path.last) : map[path.last] = value;
  });
  return SongLabEntry.fromJson(json);
}

bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

List<_Json> _list(Object? value) => [
  if (value is List)
    for (final item in value)
      if (item is Map) _Json.from(item),
];

List<_Json> _notesJson(List<AudioMarker> notes) => [
  for (final note in notes) {'ms': note.ms, 'text': note.text},
];

/// [target] with the fields that differ between [before] and [after].
_Json _withChanges(_Json target, _Json before, _Json after) => {
  for (final MapEntry(:key, :value) in target.entries)
    if (after.containsKey(key) || !before.containsKey(key)) key: value,
  for (final MapEntry(:key, :value) in after.entries)
    if (!_same(before[key], value)) key: value,
};

List<_Json> _mergeTracks(
  List<_Json> before,
  List<_Json> after,
  List<_Json> stored,
) {
  (Object?, Object?) id(_Json track) => (track['index'], track['channel']);
  final old = {for (final track in before) id(track): track};
  final edited = {for (final track in after) id(track): track};
  final known = {for (final track in stored) id(track)};
  // A track the editor filled in from the file: only its settings are edits.
  _Json untouched(_Json track) => {
    for (final MapEntry(:key, :value) in track.entries)
      if (!key.endsWith('Override') && key != 'editedNotes') key: value,
    'mute': false,
    'volume': 1.0,
  };
  _Json base(_Json track) => old[id(track)] ?? untouched(track);

  return [
    for (final track in stored)
      if (edited[id(track)] case final mine?)
        _withChanges(track, base(mine), mine)
      else if (!old.containsKey(id(track)))
        track,
    for (final track in after)
      if (!known.contains(id(track)) && !_same(base(track), track)) track,
  ];
}

List<_Json> _mergeRegions(
  List<_Json> before,
  List<_Json> after,
  List<_Json> stored,
) {
  Map<Object?, _Json> byId(List<_Json> regions) => {
    for (final region in regions) region['id']: region,
  };
  final old = byId(before);
  final edited = byId(after);
  final known = byId(stored);
  if (_same(before, stored) ||
      // A new map instead of the old one, as the user confirmed.
      (old.isNotEmpty &&
          edited.isNotEmpty &&
          !edited.keys.any(old.containsKey)) ||
      // Without ids of their own the parts cannot be told apart.
      old.length != before.length ||
      edited.length != after.length ||
      known.length != stored.length) {
    return after;
  }
  return _gapless(
    [
      for (final region in stored)
        if (edited[region['id']] case final mine?)
          _withChanges(region, old[region['id']] ?? const {}, mine)
        else if (!old.containsKey(region['id']))
          region,
      // A part that is gone from [stored] was removed by someone: it stays so.
      for (final region in after)
        if (!known.containsKey(region['id']) && !old.containsKey(region['id']))
          region,
    ],
    after,
    stored,
  );
}

int _start(_Json region) => (region['startMs'] as num?)?.toInt() ?? 0;
int _end(_Json region) => (region['endMs'] as num?)?.toInt() ?? 0;

bool _isGapless(List<_Json> regions) {
  for (var i = 1; i < regions.length; i++) {
    if (_start(regions[i]) != _end(regions[i - 1])) return false;
  }
  return true;
}

/// Two people's cuts in one map: every part runs to the next one's start, and
/// parts too short to play join their neighbour.
List<_Json> _gapless(
  List<_Json> merged,
  List<_Json> after,
  List<_Json> stored,
) {
  final order = List.generate(merged.length, (i) => i)
    ..sort((x, y) {
      final byStart = _start(merged[x]).compareTo(_start(merged[y]));
      return byStart != 0 ? byStart : x.compareTo(y);
    });
  final regions = [for (final i in order) merged[i]];
  final maps = [after, stored].where((map) => map.isNotEmpty).toList();
  if (regions.isEmpty || !maps.every(_isGapless)) return regions;
  final start = maps.map((map) => _start(map.first)).reduce(math.min);
  final end = maps.map((map) => _end(map.last)).reduce(math.max);
  if (_isGapless(regions) &&
      _start(regions.first) == start &&
      _end(regions.last) == end) {
    return regions;
  }

  final kept = <_Json>[];
  for (final (i, region) in regions.indexed) {
    final from = kept.isEmpty ? start : _start(region);
    final to = i + 1 < regions.length ? _start(regions[i + 1]) : end;
    final shortest = region['skip'] == true ? minEdgeMs : minRegionMs;
    if (to - from >= shortest || (kept.isEmpty && i == regions.length - 1)) {
      kept.add({...region, 'startMs': from});
    }
  }
  return [
    for (final (i, region) in kept.indexed)
      {...region, 'endMs': i + 1 < kept.length ? _start(kept[i + 1]) : end},
  ];
}
