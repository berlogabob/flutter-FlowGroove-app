import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:json_annotation/json_annotation.dart';

import 'band.dart';
import 'event_kit.dart';
import 'setlist_assignment.dart';

part 'setlist.g.dart';

// Sentinel value to detect if a parameter was passed to copyWith
const Object _sentinel = _Sentinel();

class _Sentinel {
  const _Sentinel();
  @override
  String toString() => '_sentinel';
}

/// An ordered entry in a setlist: either a song (`type == 'song'`, carries a
/// [songId]) or a break/section divider (`type == 'break'`, carries a
/// [breakType] + optional [breakLabel] instead of a song). Breaks visually
/// divide a set (guest sets, an intermission, an encore/backup pool) the way a
/// real gig setlist does.
class SetlistItem {
  const SetlistItem({
    required this.id,
    this.songId = '',
    this.songTitle,
    this.songArtist,
    this.tuningPresetId,
    this.type = itemTypeSong,
    this.breakType,
    this.breakLabel,
    this.performerIds = const [],
    this.keyOverride,
    this.bpmOverride,
  });

  /// A break/divider entry. [breakType] is a SetlistBreakType id; [label] is
  /// an optional custom name (e.g. "EUSTACE"), falling back to the type's
  /// default label when null/empty.
  factory SetlistItem.breakItem({
    required String id,
    required String breakType,
    String? label,
  }) => SetlistItem(
    id: id,
    type: itemTypeBreak,
    breakType: breakType,
    breakLabel: label,
  );

  factory SetlistItem.fromJson(Map<String, dynamic> json) => SetlistItem(
    id: json['id'] as String? ?? '',
    songId: json['songId'] as String? ?? '',
    songTitle: json['songTitle'] as String?,
    songArtist: json['songArtist'] as String?,
    tuningPresetId: json['tuningPresetId'] as String?,
    type: json['type'] as String? ?? itemTypeSong,
    breakType: json['breakType'] as String?,
    breakLabel: json['breakLabel'] as String?,
    performerIds:
        (json['performerIds'] as List?)?.whereType<String>().toList() ??
        const [],
    keyOverride: json['keyOverride'] as String?,
    bpmOverride: (json['bpmOverride'] as num?)?.toInt(),
  );

  static const String itemTypeSong = 'song';
  static const String itemTypeBreak = 'break';

  final String id;
  final String songId;
  final String? songTitle;
  final String? songArtist;
  final String? tuningPresetId;

  /// `'song'` or `'break'`.
  final String type;

  /// For break items: a SetlistBreakType id. Null for songs.
  final String? breakType;

  /// For break items: optional custom label (e.g. a guest name). Null for songs.
  final String? breakLabel;

  /// Who plays this song — `EventPerson.id`s from the setlist's Event Kit
  /// roster. Empty means "everyone / not specified".
  final List<String> performerIds;

  /// This gig's key for the song (UX audit P1-4), in place of the song's own
  /// `ourKey`. Null: play it in the song's key. The song is not changed.
  final String? keyOverride;

  /// This gig's tempo for the song, in place of the song's `ourBPM`. Null: the
  /// song's tempo.
  final int? bpmOverride;

  bool get isBreak => type == itemTypeBreak;

  /// Whether this gig plays the song in another key or tempo.
  bool get hasGigOverride => keyOverride != null || bpmOverride != null;

  SetlistItem copyWith({
    String? id,
    String? songId,
    String? songTitle,
    String? songArtist,
    String? tuningPresetId,
    String? type,
    String? breakType,
    String? breakLabel,
    List<String>? performerIds,
    String? keyOverride,
    int? bpmOverride,
    bool clearTuningPreset = false,
    bool clearBreakLabel = false,
    bool clearKeyOverride = false,
    bool clearBpmOverride = false,
  }) {
    return SetlistItem(
      id: id ?? this.id,
      songId: songId ?? this.songId,
      songTitle: songTitle ?? this.songTitle,
      songArtist: songArtist ?? this.songArtist,
      tuningPresetId: clearTuningPreset
          ? null
          : (tuningPresetId ?? this.tuningPresetId),
      type: type ?? this.type,
      breakType: breakType ?? this.breakType,
      // Without the explicit clear, erasing a custom label would silently
      // restore the old one — a null here can't be told from "unchanged".
      breakLabel: clearBreakLabel ? null : (breakLabel ?? this.breakLabel),
      performerIds: performerIds ?? this.performerIds,
      keyOverride: clearKeyOverride ? null : (keyOverride ?? this.keyOverride),
      bpmOverride: clearBpmOverride ? null : (bpmOverride ?? this.bpmOverride),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'songId': songId,
    if (songTitle != null) 'songTitle': songTitle,
    if (songArtist != null) 'songArtist': songArtist,
    if (tuningPresetId != null) 'tuningPresetId': tuningPresetId,
    if (type != itemTypeSong) 'type': type,
    if (breakType != null) 'breakType': breakType,
    if (breakLabel != null) 'breakLabel': breakLabel,
    if (performerIds.isNotEmpty) 'performerIds': performerIds,
    if (keyOverride != null) 'keyOverride': keyOverride,
    if (bpmOverride != null) 'bpmOverride': bpmOverride,
  };
}

@JsonSerializable()
class Setlist {
  Setlist({
    required this.id,
    required this.bandId,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.description,
    this.eventDateTime,
    this.eventLocation,
    this.songIds = const [],
    this.items = const [],
    this.totalDuration,
    this.assignments = const {},
    this.eventKit,
    this.ownerUid,
  });

  factory Setlist.fromJson(Map<String, dynamic> json) =>
      _$SetlistFromJson(json);

  @JsonKey(defaultValue: '')
  final String id;
  @JsonKey(defaultValue: '')
  final String bandId;

  /// Personal event scope carried by invites and scoped event views.
  @JsonKey(includeIfNull: false)
  final String? ownerUid;
  @JsonKey(defaultValue: '')
  final String name;
  final String? description;
  @JsonKey(fromJson: _parseTimestamp, toJson: _dateTimeToJson)
  final DateTime? eventDateTime;
  final String? eventLocation;
  @JsonKey(defaultValue: [])
  final List<String> songIds;
  @JsonKey(defaultValue: [], fromJson: _itemsFromJson, toJson: _itemsToJson)
  final List<SetlistItem> items;
  final int? totalDuration;
  @JsonKey(
    defaultValue: {},
    fromJson: _assignmentsFromJson,
    toJson: _assignmentsToJson,
  )
  final Map<String, SetlistAssignment> assignments;

  /// Event Kit (#52): stage plot, crew/guests, rider — inline map, nullable
  /// for every pre-existing doc.
  @JsonKey(fromJson: _eventKitFromJson, toJson: _eventKitToJson)
  final EventKit? eventKit;

  @JsonKey(fromJson: _parseDateTime, toJson: _dateTimeToJson)
  final DateTime createdAt;
  @JsonKey(fromJson: _parseDateTime, toJson: _dateTimeToJson)
  final DateTime updatedAt;

  Setlist copyWith({
    String? id,
    String? bandId,
    Object? ownerUid = _sentinel,
    String? name,
    Object? description = _sentinel,
    Object? eventDateTime = _sentinel,
    Object? eventLocation = _sentinel,
    List<String>? songIds,
    List<SetlistItem>? items,
    Object? totalDuration = _sentinel,
    Map<String, SetlistAssignment>? assignments,
    Object? eventKit = _sentinel,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return Setlist(
      id: id ?? this.id,
      bandId: bandId ?? this.bandId,
      ownerUid: ownerUid == _sentinel ? this.ownerUid : ownerUid as String?,
      name: name ?? this.name,
      description: description == _sentinel
          ? this.description
          : description as String?,
      eventDateTime: eventDateTime == _sentinel
          ? this.eventDateTime
          : eventDateTime as DateTime?,
      eventLocation: eventLocation == _sentinel
          ? this.eventLocation
          : eventLocation as String?,
      songIds: songIds ?? this.songIds,
      items: items ?? this.items,
      totalDuration: totalDuration == _sentinel
          ? this.totalDuration
          : totalDuration as int?,
      assignments: assignments ?? this.assignments,
      eventKit: eventKit == _sentinel ? this.eventKit : eventKit as EventKit?,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    final json = _$SetlistToJson(this);
    final syncedItems = effectiveItems;
    json['items'] = _itemsToJson(syncedItems);
    // songIds mirrors song items only — break dividers are not songs.
    json['songIds'] = syncedItems
        .where((item) => !item.isBreak && item.songId.isNotEmpty)
        .map((item) => item.songId)
        .toList();
    return json;
  }

  /// The document body for a normal setlist save.
  ///
  /// Deliberately DROPS `eventKit`. The band saves the whole setlist from the
  /// setlist form while a sound engineer may be dragging amps around the stage
  /// plot; a full-document write would erase their work (and theirs would erase
  /// the running order). `eventKit` is written only through dotted field paths
  /// from its own editor — see `FirestoreService.updateEventKitArea`.
  ///
  /// Grants are not here at all: they live in
  /// `bands/{b}/setlists/{s}/grants/{uid}`, out of every client's reach,
  /// precisely so that no save from any app build can destroy them.
  Map<String, dynamic> toJsonForSave() => toJson()..remove('eventKit');

  /// The save-body fields of this setlist that differ from [original], plus
  /// `updatedAt`. An edit form writes these instead of the whole document,
  /// so a bandmate's change to a field this user did not touch (say the
  /// running order, while this user fixes the venue) survives the save.
  ///
  /// See also [rebasedOn].
  Map<String, dynamic> changedFieldsSince(Setlist original) {
    final before = original.toJsonForSave();
    final after = toJsonForSave();
    final changed = <String, dynamic>{
      for (final entry in after.entries)
        if (!jsonEquals(entry.value, before[entry.key])) entry.key: entry.value,
    };
    changed['updatedAt'] = after['updatedAt'];
    return changed;
  }

  /// This edit (everything that differs from [original]) applied on top of
  /// [latest], the newest stored copy. Fields this edit did not touch come
  /// from [latest], so saving the result does not undo a bandmate's change.
  Setlist rebasedOn(Setlist latest, {required Setlist original}) {
    if (identical(latest, original)) return this;
    final rebased = Setlist.fromJson({
      ...latest.toJson(),
      ...changedFieldsSince(original),
    });
    final base = original.effectiveItems;
    final theirs = latest.effectiveItems;
    final ours = effectiveItems;
    // Both sides changed the running order: merge it item by item instead of
    // letting this edit replace the bandmate's whole list.
    if (_itemsEqual(ours, base) || _itemsEqual(theirs, base)) return rebased;
    final merged = mergeItems(base: base, ours: ours, theirs: theirs);
    return rebased.copyWith(
      items: merged,
      songIds: [
        for (final i in merged)
          if (!i.isBreak && i.songId.isNotEmpty) i.songId,
      ],
    );
  }

  /// Three-way merge of a running order: [base] is the list both editors
  /// started from, [ours] this edit, [theirs] the newest stored copy.
  ///
  /// - An item either side removed stays removed.
  /// - An item either side added is kept, next to the item it followed there.
  ///   A song both sides added is kept once.
  /// - An item both sides kept is merged field by field: what this edit changed
  ///   (performers, label) from here, everything else (their tempo) from there.
  /// - The order is this edit's if it reordered the shared items, else theirs.
  static List<SetlistItem> mergeItems({
    required List<SetlistItem> base,
    required List<SetlistItem> ours,
    required List<SetlistItem> theirs,
  }) {
    final baseById = {for (final i in base) i.id: i};
    final oursById = {for (final i in ours) i.id: i};
    final theirsById = {for (final i in theirs) i.id: i};

    bool removed(String id) =>
        baseById.containsKey(id) &&
        (!oursById.containsKey(id) || !theirsById.containsKey(id));

    SetlistItem pick(String id) {
      final mine = oursById[id];
      final other = theirsById[id];
      final was = baseById[id];
      if (mine == null) return other!;
      if (other == null) return mine;
      if (was == null) return mine;
      return SetlistItem.fromJson(
        mergeFields(
          base: was.toJson(),
          ours: mine.toJson(),
          theirs: other.toJson(),
        ),
      );
    }

    List<String> sharedOrder(List<SetlistItem> list) => [
      for (final i in list)
        if (baseById.containsKey(i.id) && !removed(i.id)) i.id,
    ];
    final weReordered = !listEquals(sharedOrder(ours), sharedOrder(base));
    final primary = weReordered ? ours : theirs;
    final secondary = weReordered ? theirs : ours;

    final result = <String>[
      for (final i in primary)
        if (!removed(i.id)) i.id,
    ];
    final addedSongs = {
      for (final i in primary)
        if (!baseById.containsKey(i.id) && !i.isBreak && i.songId.isNotEmpty)
          i.songId,
    };
    String? anchor;
    for (final item in secondary) {
      final isNew = !baseById.containsKey(item.id);
      if (isNew && !result.contains(item.id)) {
        final duplicateSong =
            !item.isBreak &&
            item.songId.isNotEmpty &&
            addedSongs.contains(item.songId);
        if (!duplicateSong) {
          final at = anchor == null ? 0 : result.indexOf(anchor) + 1;
          result.insert(at, item.id);
          anchor = item.id;
        }
        continue;
      }
      if (result.contains(item.id)) anchor = item.id;
    }
    return [for (final id in result) pick(id)];
  }

  /// What this edit and [latest] BOTH changed since [original], to different
  /// values, in words for the user ("venue", "tempo"). [rebasedOn] keeps this
  /// edit's value for these; everything else survives from both sides.
  Set<String> conflictsWith(Setlist latest, {required Setlist original}) {
    final before = original.toJsonForSave();
    final mine = toJsonForSave();
    final other = latest.toJsonForSave();
    final oursById = {for (final i in effectiveItems) i.id: i.toJson()};
    final theirsById = {
      for (final i in latest.effectiveItems) i.id: i.toJson(),
    };
    bool clash(
      Map<String, dynamic> base,
      Map<String, dynamic> ours,
      Map<String, dynamic> theirs,
      String key,
    ) =>
        !jsonEquals(ours[key], base[key]) &&
        !jsonEquals(theirs[key], base[key]) &&
        !jsonEquals(ours[key], theirs[key]);

    final shared = [
      for (final i in original.effectiveItems)
        if (oursById.containsKey(i.id) && theirsById.containsKey(i.id)) i,
    ];
    final sharedIds = {for (final i in shared) i.id};
    Map<String, dynamic> order(Iterable<String> ids) => {
      'order': ids.where(sharedIds.contains).toList(),
    };
    return {
      for (final MapEntry(:key, :value) in _fieldWords.entries)
        if (clash(before, mine, other, key)) value,
      for (final item in shared)
        for (final MapEntry(:key, :value) in _itemFieldWords.entries)
          if (clash(
            item.toJson(),
            oursById[item.id]!,
            theirsById[item.id]!,
            key,
          ))
            value,
      if (clash(
        order(sharedIds),
        order(oursById.keys),
        order(theirsById.keys),
        'order',
      ))
        'song order',
    };
  }

  static const _fieldWords = {
    'name': 'name',
    'description': 'description',
    'eventDateTime': 'date',
    'eventLocation': 'venue',
    'totalDuration': 'duration',
    'assignments': 'assignments',
  };

  // The saved title/artist are refreshed from the library, not typed here.
  static const _itemFieldWords = {
    'songId': 'songs',
    'tuningPresetId': 'tuning',
    'breakType': 'break',
    'breakLabel': 'break',
    'performerIds': 'performers',
    'keyOverride': 'key',
    'bpmOverride': 'tempo',
  };

  static bool _itemEquals(SetlistItem a, SetlistItem b) =>
      jsonEquals(a.toJson(), b.toJson());

  static bool _itemsEqual(List<SetlistItem> a, List<SetlistItem> b) =>
      a.length == b.length &&
      Iterable<int>.generate(a.length).every((i) => _itemEquals(a[i], b[i]));

  List<SetlistItem> get effectiveItems {
    if (items.isNotEmpty) return items;
    return List.generate(
      songIds.length,
      (index) => SetlistItem(
        id: 'legacy-$index-${songIds[index]}',
        songId: songIds[index],
      ),
    );
  }

  String? tuningPresetIdForItem(String itemId) {
    for (final item in effectiveItems) {
      if (item.id == itemId) return item.tuningPresetId;
    }
    return null;
  }

  Setlist withItemTuningPreset(String itemId, String? presetId) {
    // copyWith, not a fresh SetlistItem: a rebuilt item used to drop the
    // break type/label and the performers. songIds is rebuilt in toJson().
    final updatedItems = effectiveItems
        .map(
          (item) => item.id == itemId
              ? item.copyWith(
                  tuningPresetId: presetId,
                  clearTuningPreset: presetId == null,
                )
              : item,
        )
        .toList();
    return copyWith(items: updatedItems, updatedAt: DateTime.now());
  }

  /// This setlist with the gig key/BPM of item [itemId] set (UX audit P1-4).
  /// A null [key] or [bpm] goes back to the song's own value.
  Setlist withItemGigOverride(String itemId, {String? key, int? bpm}) {
    final updatedItems = effectiveItems
        .map(
          (item) => item.id == itemId
              ? item.copyWith(
                  keyOverride: key,
                  bpmOverride: bpm,
                  clearKeyOverride: key == null,
                  clearBpmOverride: bpm == null,
                )
              : item,
        )
        .toList();
    return copyWith(items: updatedItems, updatedAt: DateTime.now());
  }

  String get formattedEventDate {
    if (eventDateTime == null) return '';
    return '${eventDateTime!.day.toString().padLeft(2, '0')}.${eventDateTime!.month.toString().padLeft(2, '0')}.${eventDateTime!.year}';
  }

  /// Get list of participants for this setlist based on band members and assignments.
  ///
  /// Returns a list of participant info including their role for this setlist.
  List<Map<String, String>> getParticipants(List<BandMember> bandMembers) {
    final participants = <Map<String, String>>[];

    for (final member in bandMembers) {
      final participant = <String, String>{
        'uid': member.uid,
        'name': member.displayName ?? member.email ?? 'Unknown',
        'role': member.role,
      };
      participants.add(participant);
    }

    return participants;
  }
}

DateTime _parseDateTime(dynamic value) {
  if (value == null) return DateTime.now();
  if (value is DateTime) return value;
  if (value is Timestamp) return value.toDate();
  try {
    if (value.runtimeType.toString() == 'Timestamp') {
      return (value as dynamic).toDate() as DateTime;
    }
  } catch (_) {}
  if (value is String) {
    try {
      return DateTime.parse(value);
    } catch (_) {}
  }
  if (value is int) {
    return DateTime.fromMillisecondsSinceEpoch(value);
  }
  debugPrint(
    '⚠️ Invalid date format in Setlist: $value (${value.runtimeType})',
  );
  return DateTime.now();
}

DateTime? _parseTimestamp(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is Timestamp) return value.toDate();
  try {
    if (value.runtimeType.toString() == 'Timestamp') {
      return (value as dynamic).toDate() as DateTime;
    }
  } catch (_) {}
  if (value is String) {
    try {
      return DateTime.parse(value);
    } catch (_) {
      return null;
    }
  }
  if (value is int) {
    return DateTime.fromMillisecondsSinceEpoch(value);
  }
  return null;
}

String? _dateTimeToJson(DateTime? value) => value?.toIso8601String();

Map<String, SetlistAssignment> _assignmentsFromJson(dynamic value) {
  if (value == null) return {};
  if (value is Map) {
    final result = <String, SetlistAssignment>{};
    for (final entry in value.entries) {
      final key = entry.key.toString();
      if (entry.value is Map<dynamic, dynamic>) {
        final mapValue = entry.value as Map<dynamic, dynamic>;
        result[key] = SetlistAssignment.fromJson(
          Map<String, dynamic>.from(mapValue),
        );
      } else {
        result[key] = SetlistAssignment(oderId: key);
      }
    }
    return result;
  }
  return {};
}

Map<String, dynamic> _assignmentsToJson(Map<String, SetlistAssignment> value) {
  return value.map((key, val) => MapEntry(key, val.toJson()));
}

List<SetlistItem> _itemsFromJson(dynamic value) {
  if (value is! List) return const [];
  return value
      .whereType<Map<dynamic, dynamic>>()
      .map((item) => SetlistItem.fromJson(Map<String, dynamic>.from(item)))
      // Keep song items that resolve to a songId, plus break/divider items.
      .where((item) => item.songId.isNotEmpty || item.isBreak)
      .toList();
}

List<Map<String, dynamic>> _itemsToJson(List<SetlistItem> value) {
  return value.map((item) => item.toJson()).toList();
}

EventKit? _eventKitFromJson(dynamic value) =>
    value is Map ? EventKit.fromJson(Map<String, dynamic>.from(value)) : null;

Map<String, dynamic>? _eventKitToJson(EventKit? kit) => kit?.toJson();

/// Three-way merge of one JSON object: [theirs] with only the fields that
/// [ours] changed since [base] put on top. A field cleared in [ours] is
/// removed. Fields this build does not know stay as they are in [theirs].
Map<String, dynamic> mergeFields({
  required Map<String, dynamic> base,
  required Map<String, dynamic> ours,
  required Map<String, dynamic> theirs,
}) {
  final merged = {...theirs};
  for (final key in {...base.keys, ...ours.keys}) {
    if (jsonEquals(ours[key], base[key])) continue;
    if (ours.containsKey(key)) {
      merged[key] = ours[key];
    } else {
      merged.remove(key);
    }
  }
  return merged;
}

/// Deep equality of two decoded JSON values.
bool jsonEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !jsonEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!jsonEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}
