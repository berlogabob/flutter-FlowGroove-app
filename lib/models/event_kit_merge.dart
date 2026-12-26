import 'dart:convert';

import 'event_kit.dart';
import 'setlist.dart' show jsonEquals, mergeFields;

/// One area of the event kit after a change was put on top of a newer copy.
///
/// `value` is the whole area. `zones` are the stage zones that changed (null
/// for the other areas), so a save can leave every other zone alone.
/// `bothChanged` names, for the user, what the newer copy had changed too.
typedef EventKitAreaMerge = ({
  Object value,
  Set<String>? zones,
  Set<String> bothChanged,
});

/// Puts the difference between [before] and [after] in [area] (`stage`,
/// `rider` or `people`) on top of [current], the event kit as stored now.
/// Entries are matched one by one, so an entry someone else added, changed or
/// removed stays that way.
EventKitAreaMerge mergeEventKitArea(
  String area, {
  required EventKit before,
  required EventKit after,
  required Map<String, dynamic> current,
}) {
  final base = before.toJson()[area];
  final ours = after.toJson()[area];
  final theirs = current[area];
  final bothChanged = <String>{};
  if (area != 'stage') {
    return (
      value: mergeEntries(
        base: _entries(base),
        ours: _entries(ours),
        theirs: _entries(theirs),
        idOf: area == 'people' ? _personId : _riderId,
        onBothChanged: (field) => bothChanged.add(_personWords[field] ?? field),
      ),
      zones: null,
      bothChanged: bothChanged,
    );
  }
  final stage = {if (theirs is Map) ...Map<String, dynamic>.from(theirs)};
  final zones = <String>{};
  for (final zone in stageZoneIds) {
    final was = _entries((base as Map)[zone]);
    final now = _entries((ours as Map)[zone]);
    if (jsonEquals(was, now)) continue;
    zones.add(zone);
    final merged = mergeEntries(
      base: was,
      ours: now,
      theirs: _entries(stage[zone]),
      idOf: _placementId,
    );
    if (merged.isEmpty) {
      stage.remove(zone);
    } else {
      stage[zone] = merged;
    }
  }
  return (value: stage, zones: zones, bothChanged: bothChanged);
}

/// Three-way merge of a list whose entries are told apart by [idOf] (equal
/// ids: by their order). An entry either side removed stays removed, one
/// either side added is kept, one both kept is merged field by field.
/// [onBothChanged] gets each field both sides set to a different value.
List<Map<String, dynamic>> mergeEntries({
  required List<Map<String, dynamic>> base,
  required List<Map<String, dynamic>> ours,
  required List<Map<String, dynamic>> theirs,
  required String Function(Map<String, dynamic> entry) idOf,
  void Function(String field)? onBothChanged,
}) {
  Map<String, Map<String, dynamic>> byId(List<Map<String, dynamic>> entries) {
    final seen = <String, int>{};
    return {
      for (final entry in entries)
        '${seen.update(idOf(entry), (n) => n + 1, ifAbsent: () => 0)}'
                ':${idOf(entry)}':
            entry,
    };
  }

  final was = byId(base);
  final mine = byId(ours);
  final other = byId(theirs);

  Map<String, dynamic> merge(String id, Map<String, dynamic> their) {
    final my = mine[id];
    if (my == null) return their;
    final old = was[id];
    if (old != null && onBothChanged != null) {
      for (final field in {...old.keys, ...my.keys}) {
        if (!jsonEquals(my[field], old[field]) &&
            !jsonEquals(their[field], old[field]) &&
            !jsonEquals(my[field], their[field])) {
          onBothChanged(field);
        }
      }
    }
    return mergeFields(base: old ?? const {}, ours: my, theirs: their);
  }

  return [
    for (final MapEntry(key: id, value: their) in other.entries)
      if (mine.containsKey(id) || !was.containsKey(id)) merge(id, their),
    for (final MapEntry(key: id, value: my) in mine.entries)
      if (!other.containsKey(id) && !was.containsKey(id)) my,
  ];
}

List<Map<String, dynamic>> _entries(Object? value) => [
  if (value is List)
    for (final entry in value)
      if (entry is Map) Map<String, dynamic>.from(entry),
];

// As EventPerson.fromJson: cards saved before ids existed go by name.
String _personId(Map<String, dynamic> p) => '${p['id'] ?? p['name']}';
String _riderId(Map<String, dynamic> r) => '${r['label']}';
String _placementId(Map<String, dynamic> p) =>
    jsonEncode([p['kind'], p['uid'], p['label'], p['brand']]);

const _personWords = {
  'canSuggest': 'access',
  'uid': 'account',
  'done': 'rider item',
};
