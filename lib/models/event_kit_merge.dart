import 'dart:convert';

import '../repositories/doc_patch.dart' show jsonEquals, jsonList, mergeList;
import 'event_kit.dart';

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
      value: mergeList(
        base: jsonList(base),
        ours: jsonList(ours),
        theirs: jsonList(theirs),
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
    final was = jsonList((base as Map)[zone]);
    final now = jsonList((ours as Map)[zone]);
    if (jsonEquals(was, now)) continue;
    zones.add(zone);
    final merged = mergeList(
      base: was,
      ours: now,
      theirs: jsonList(stage[zone]),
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
