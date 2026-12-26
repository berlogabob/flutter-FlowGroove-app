import 'dart:async';
import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/event_access.dart';
import '../models/event_kit.dart';
import '../models/event_suggestion.dart';
import '../models/live_session.dart';
import '../models/section.dart';
import '../models/setlist.dart';
import '../models/song.dart';

/// The event as a [Setlist], for someone who cannot read the setlist document.
///
/// A guest is deliberately denied a direct read — Firestore reads whole
/// documents, so allowing it would hand them the stage plot, the rider and
/// every roster uid whatever their grant said. Everything they see is rebuilt
/// from the scoped payload instead, which is why the running order is empty
/// unless `runningOrder` was granted, and the roster carries names and roles
/// but never uids.
Setlist setlistFromEventView(
  EventView view,
  String? bandId, {
  String? ownerUid,
}) => Setlist(
  id: view.setlistId,
  bandId: bandId ?? '',
  ownerUid: ownerUid,
  name: view.name,
  description: view.description,
  eventDateTime: view.eventDateTime,
  eventLocation: view.eventLocation,
  items: [
    for (final item in view.items)
      SetlistItem(
        id: item['id'] as String? ?? '',
        songId: item['songId'] as String? ?? '',
        type: item['type'] as String? ?? SetlistItem.itemTypeSong,
        breakType: item['breakType'] as String?,
        breakLabel: item['breakLabel'] as String?,
      ),
  ],
  // Reuse EventKit's own parser rather than rebuilding each area by hand — it
  // already filters stage keys to the known zones. An ungranted area arrives
  // null and stays empty; that is the grant working. A GRANTED one must arrive
  // intact, or an area editor opens the editor onto a blank stage plot and
  // overwrites the real one on their first change.
  eventKit: EventKit.fromJson({
    'stage': view.stage ?? const <String, dynamic>{},
    'rider': view.rider ?? const <Map<String, dynamic>>[],
    'people': view.people,
  }),
  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
);

/// A song as it arrived in an [EventView], turned back into a [Song] so the
/// normal setlist widgets can render it.
///
/// Fields the viewer was not granted are simply absent from [map] — the server
/// never sent them — so the resulting Song legitimately has a null key/BPM and
/// no sections. That is a scoped song, not a broken one.
Song songFromEventView(Map<String, dynamic> map) => Song(
  id: map['id'] as String? ?? '',
  title: map['title'] as String? ?? '',
  artist: map['artist'] as String? ?? '',
  // A guest never edits these copies, and the timestamps are not part of the
  // scoped payload, so they only need to be valid.
  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  ourKey: map['ourKey'] as String?,
  ourBPM: (map['ourBPM'] as num?)?.toInt(),
  notes: map['notes'] as String?,
  sections: [
    for (final (index, raw) in (map['sections'] as List? ?? []).indexed)
      if (raw is Map)
        Section(
          // Sections written before ids existed still turn up without one.
          id: raw['id'] as String? ?? 'event-section-$index',
          name: raw['name'] as String? ?? '',
          notes: raw['notes'] as String? ?? '',
          duration: (raw['duration'] as num?)?.toInt() ?? 1,
          chordChart: raw['chordChart'] as String?,
        ),
  ],
);

/// One event as the caller is allowed to see it.
///
/// Every optional field here is null because the SERVER left it out, not
/// because the UI chose to hide it. A wedding couple's [EventView] genuinely
/// has no chord charts in it — that is the point of scoping this server-side.
class EventView {
  const EventView({
    required this.setlistId,
    required this.name,
    required this.access,
    required this.canSuggest,
    this.bandId,
    this.ownerUid,
    this.viewerName = '',
    this.eventDateTime,
    this.eventLocation,
    this.description,
    this.items = const [],
    this.songs = const [],
    this.songsTruncated = false,
    this.suggestionCandidates = const [],
    this.people = const [],
    this.stage,
    this.rider,
    this.mySuggestions = const [],
    this.runningOrderReady = false,
    this.runningOrderItems,
    this.baseFingerprint,
    this.liveSessionId,
    this.copiedAt,
  });

  /// [copiedAt] marks a copy kept on this device. It is for reading only: a
  /// change made on it could overwrite newer work of the band.
  factory EventView.fromMap(Map<String, dynamic> map, {DateTime? copiedAt}) {
    final viewer = _map(map['viewer']);
    final runningOrder = _map(map['runningOrder']);
    final fingerprint = runningOrder['baseFingerprint'];
    final runningItems = _list(runningOrder['items']);
    final isReady =
        runningOrder['ready'] == true &&
        fingerprint is String &&
        RegExp(r'^[0-9a-f]{64}$').hasMatch(fingerprint) &&
        runningOrder['items'] is List;
    return EventView(
      bandId: map['bandId'] as String?,
      ownerUid: map['ownerUid'] as String?,
      setlistId: map['setlistId'] as String? ?? '',
      name: map['name'] as String? ?? '',
      access: sanitizeAccess({
        for (final e in _map(viewer['access']).entries)
          if (e.value is String)
            e.key: copiedAt == null ? e.value as String : EventAccessLevel.view,
      }),
      canSuggest: copiedAt == null && (viewer['canSuggest'] as bool? ?? false),
      viewerName: viewer['name'] as String? ?? '',
      eventDateTime: DateTime.tryParse(map['eventDateTime'] as String? ?? ''),
      eventLocation: map['eventLocation'] as String?,
      description: map['description'] as String?,
      items: _list(map['items']),
      songs: _list(map['songs']),
      songsTruncated: map['songsTruncated'] == true,
      suggestionCandidates: _list(map['suggestionCandidates']),
      people: _list(map['people']),
      stage: map.containsKey('stage') ? _map(map['stage']) : null,
      rider: map.containsKey('rider') ? _list(map['rider']) : null,
      mySuggestions: [
        for (final raw in _list(map['mySuggestions']))
          EventSuggestion.fromJson(raw),
      ],
      runningOrderReady: isReady,
      runningOrderItems: isReady ? runningItems : null,
      baseFingerprint: isReady ? fingerprint : null,
      liveSessionId: copiedAt == null ? map['liveSessionId'] as String? : null,
      copiedAt: copiedAt,
    );
  }

  /// When this copy was made; null when it came from the server just now.
  final DateTime? copiedAt;

  /// What to tell the reader of a copy; null when this is not one.
  String? get copyNote => copiedAt == null
      ? null
      : 'Could not load the latest version. This is your copy from '
            '${DateFormat('d MMM yyyy, HH:mm').format(copiedAt!.toLocal())}.';

  final String? bandId;
  final String? ownerUid;
  final String setlistId;
  final String name;

  /// What this viewer may see and change — drives the UI, but the payload is
  /// already trimmed to match, so a bug here leaks nothing.
  final Map<String, String> access;
  final bool canSuggest;
  final String viewerName;

  final DateTime? eventDateTime;
  final String? eventLocation;
  final String? description;

  /// Running order, including break dividers. Empty when not granted.
  final List<Map<String, dynamic>> items;

  /// Titles only, unless `songDetail` was granted — then key/BPM/sections too.
  final List<Map<String, dynamic>> songs;

  /// The event has more songs than the server sends.
  final bool songsTruncated;
  final List<Map<String, dynamic>> suggestionCandidates;

  /// Names and roles of everyone on the gig. Never uids or grants.
  final List<Map<String, dynamic>> people;

  /// Null means "not shared with you", distinct from an empty stage plot.
  final Map<String, dynamic>? stage;
  final List<Map<String, dynamic>>? rider;

  /// What THIS viewer asked for, and what the band decided.
  ///
  /// Comes back on the payload rather than from the suggestions subcollection:
  /// that collection is members-only, and an anonymous link holder has no uid
  /// for a security rule to match on. Without it "the band decides" is
  /// invisible to the person who asked.
  final List<EventSuggestion> mySuggestions;
  final bool runningOrderReady;
  final List<Map<String, dynamic>>? runningOrderItems;
  final String? baseFingerprint;
  final String? liveSessionId;

  bool canSee(String area) => canViewArea(access, area);
  bool canChange(String area) => canEditArea(access, area);

  static Map<String, dynamic> _map(Object? v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  static List<Map<String, dynamic>> _list(Object? v) => v is List
      ? [
          for (final e in v)
            if (e is Map) Map<String, dynamic>.from(e),
        ]
      : const [];
}

/// Callable wrappers for attaching people to ONE event without band membership.
///
/// Reads go through `getEventView` rather than Firestore because security rules
/// cannot express "only the songs in this setlist" — rules can get() a known
/// path but cannot scan a collection, so granting a guest the band's songs
/// collection would hand them the whole pool.
/// How a callable actually gets invoked. The one seam between these wrappers
/// and Firebase, so a test can assert the name and the arguments a wrapper
/// sends without standing up a mock of the whole Functions SDK.
typedef CallableInvoker = Future<Map<String, dynamic>> Function(
  String name,
  Map<String, dynamic> args,
);

/// Metadata only: raw link tokens, account IDs and hashes are not retained.
class EventShareSummary {
  const EventShareSummary({
    required this.tokenId,
    required this.participantId,
    required this.name,
    required this.role,
    required this.access,
    required this.createdAt,
    required this.expiresAt,
    required this.state,
    this.createdByName = '',
    this.createdByLeft = false,
    this.openCount,
    this.lastOpenedAt,
  });

  final String tokenId;
  final String participantId;
  final String name;
  final String role;
  final String state;
  final Map<String, String> access;
  final DateTime? createdAt;
  final DateTime? expiresAt;

  /// Who made the link; empty when unknown.
  final String createdByName;

  /// That person is not in the band any more.
  final bool createdByLeft;

  /// Null when the server does not count yet.
  final int? openCount;
  final DateTime? lastOpenedAt;
}

class EventSharePage {
  const EventSharePage({required this.shares, required this.nextCursor});
  factory EventSharePage.fromMap(Map<String, dynamic> map) {
    Never invalid() => throw const FormatException('Invalid event share page');
    bool validId(Object? value) =>
        value is String &&
        value.isNotEmpty &&
        value.length <= 128 &&
        !value.contains(RegExp(r'[\\/]'));
    DateTime? date(Object? value) {
      if (value == null) return null;
      if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}T').hasMatch(value)) {
        invalid();
      }
      final parsed = DateTime.tryParse(value);
      if (parsed == null || parsed.toUtc().toIso8601String() != value) {
        invalid();
      }
      return parsed;
    }

    final rows = map['shares'];
    final more = map['hasMore'];
    final cursor = map['nextCursor'];
    if (rows is! List ||
        rows.length > 50 ||
        more is! bool ||
        (more ? !validId(cursor) || rows.isEmpty : cursor != null)) {
      invalid();
    }
    final seen = <String>{};
    final shares = <EventShareSummary>[];
    for (final row in rows) {
      if (row is! Map ||
          !validId(row['tokenId']) ||
          row['participantId'] is! String ||
          row['name'] is! String ||
          row['role'] is! String ||
          row['access'] is! Map ||
          !const [
            'active',
            'revoked',
            'expired',
            'unavailable',
          ].contains(row['state'])) {
        invalid();
      }
      final id = row['tokenId'] as String;
      if (!seen.add(id)) invalid();
      final access = row['access'] as Map;
      if (access.keys.any((k) => k is! String) ||
          access.values.any((v) => v is! String)) {
        invalid();
      }
      shares.add(
        EventShareSummary(
          tokenId: id,
          participantId: row['participantId'] as String,
          name: row['name'] as String,
          role: row['role'] as String,
          access: Map.unmodifiable(
            sanitizeAccess(Map<String, String>.from(access)),
          ),
          createdAt: date(row['createdAt']),
          expiresAt: date(row['expiresAt']),
          state: row['state'] as String,
          createdByName: switch (row['createdByName']) {
            final String name => name,
            _ => '',
          },
          createdByLeft: row['createdByLeft'] == true,
          openCount: switch (row['openCount']) {
            final num count => count.toInt(),
            _ => null,
          },
          lastOpenedAt: DateTime.tryParse('${row['lastOpenedAt']}'),
        ),
      );
    }
    if (more && cursor != shares.last.tokenId) invalid();
    return EventSharePage(
      shares: List.unmodifiable(shares),
      nextCursor: cursor as String?,
    );
  }

  final List<EventShareSummary> shares;
  final String? nextCursor;
  bool get hasMore => nextCursor != null;
}

class EventShareService {
  EventShareService({
    this._functions,
    this._invoker,
    String? Function()? account,
  }) : _account = account ?? _signedInAccount;

  // Resolved on first use, not in the initializer: touching
  // FirebaseFunctions.instance needs an initialized Firebase app, which a unit
  // test supplying its own invoker has no reason to stand up.
  final FirebaseFunctions? _functions;
  final CallableInvoker? _invoker;

  /// Whose copies are used: the signed-in user's id, null when signed out.
  final String? Function() _account;

  static String? _signedInAccount() => FirebaseAuth.instance.currentUser?.uid;

  static final _options = HttpsCallableOptions(
    timeout: const Duration(seconds: 30),
  );

  Future<Map<String, dynamic>> _call(
    String name,
    Map<String, dynamic> args, {
    Set<String> includeNull = const {},
  }) async {
    // Nulls are stripped rather than sent: the callables treat a missing key
    // and an explicit null differently (token vs bandId/setlistId identify the
    // caller), so sending `token: null` alongside a bandId is not the same
    // request as sending no token at all.
    final payload = {
      for (final e in args.entries)
        if (e.value != null || includeNull.contains(e.key)) e.key: e.value,
    };
    final invoker = _invoker;
    if (invoker != null) return invoker(name, payload);
    final result = await (_functions ?? FirebaseFunctions.instance)
        .httpsCallable(name, options: _options)
        .call<Map<String, dynamic>>(payload);
    return Map<String, dynamic>.from(result.data);
  }

  /// Creates a share link for one person on the roster.
  ///
  /// The raw token is returned ONCE and never stored — only its hash is kept
  /// server-side, so this is the only moment the link can be captured.
  Future<String> createShare({
    required String setlistId,
    required String participantId,
    String? bandId,
    String? ownerUid,
  }) async {
    final out = await _call('createEventShare', {
      'bandId': bandId,
      'ownerUid': ownerUid,
      'setlistId': setlistId,
      'participantId': participantId,
    });
    return out['token'] as String? ?? '';
  }

  Future<EventSharePage> listShares({
    required String setlistId,
    String? bandId,
    String? ownerUid,
    String? cursor,
  }) async {
    final out = await _call('listEventShares', {
      'bandId': bandId,
      'ownerUid': ownerUid,
      'setlistId': setlistId,
      'cursor': cursor,
    });
    final page = EventSharePage.fromMap(out);
    if (cursor != null &&
        page.hasMore &&
        page.nextCursor!.compareTo(cursor) <= 0) {
      throw const FormatException('Event share cursor did not advance');
    }
    return page;
  }

  Future<void> revokeShare(String tokenId) =>
      _call('revokeEventShare', {'tokenId': tokenId});

  /// The one read path: a share [token], or a signed-in member/guest asking for
  /// [bandId]/[setlistId].
  ///
  /// When no answer comes, returns the copy of the last answer on this device,
  /// if there is one (see [EventView.copiedAt]). A refusal deletes that copy.
  Future<EventView> getEventView({
    String? token,
    String? bandId,
    String? ownerUid,
    String? setlistId,
  }) async {
    final copies = _copiesKey();
    // Hashed: a link opens the event, so it is not written to the device.
    final link = sha256
        .convert(utf8.encode(jsonEncode([token, bandId, ownerUid, setlistId])))
        .toString();
    final Map<String, dynamic> out;
    try {
      out = await _call('getEventView', {
        'token': token,
        'bandId': bandId,
        'ownerUid': ownerUid,
        'setlistId': setlistId,
      });
    } on FirebaseFunctionsException catch (e) {
      if (_refusals.contains(e.code)) {
        await _saveCopy(copies, link, null);
      } else if (_noAnswer.contains(e.code)) {
        final copy = await _readCopy(copies, link);
        if (copy != null) return copy;
      }
      rethrow;
    }
    final view = EventView.fromMap(out);
    // Not awaited: slow storage must not hold up the event.
    unawaited(_saveCopy(copies, link, out));
    return view;
  }

  /// The server refusing the link itself; see functions/src/events.js.
  static const _refusals = {
    'permission-denied',
    'not-found',
    'invalid-argument',
  };

  /// No network, as each platform reports it: a browser says "internal", an
  /// iPhone may say "unknown".
  static const _noAnswer = {
    'unavailable',
    'deadline-exceeded',
    'internal',
    'unknown',
  };

  /// Enough for the gigs ahead, and small enough for a browser's storage.
  static const _maxCopies = 10;

  static String _keyFor(String? account) => 'event_copies.${account ?? ''}';

  /// Where this account's copies are; null when that cannot be told.
  String? _copiesKey() {
    try {
      return _keyFor(_account());
    } catch (e) {
      debugPrint('No event copies: $e');
      return null;
    }
  }

  /// Erases the copies of [account], for sign-out.
  static Future<void> clearCopies(String account) async =>
      (await SharedPreferences.getInstance()).remove(_keyFor(account));

  static Map<String, dynamic> _decodeCopies(String? raw) {
    if (raw == null) return {};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<EventView?> _readCopy(String? copies, String link) async {
    if (copies == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final copy = _decodeCopies(prefs.getString(copies))[link];
      if (copy is! Map) return null;
      return EventView.fromMap(
        Map<String, dynamic>.from(copy['view'] as Map),
        copiedAt: DateTime.parse(copy['at'] as String),
      );
    } catch (e) {
      debugPrint('Could not read the event copy: $e');
      return null;
    }
  }

  /// Keeps [view] as the newest copy, or deletes the copy when it is null.
  /// Never fails: the event was already read, or refused.
  Future<void> _saveCopy(
    String? copies,
    String link,
    Map<String, dynamic>? view,
  ) async {
    if (copies == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // Someone may have signed out meanwhile; their copies are erased by then.
      if (view != null && _copiesKey() != copies) return;
      final all = _decodeCopies(prefs.getString(copies))..remove(link);
      if (view != null) {
        all[link] = {
          'at': DateTime.now().toUtc().toIso8601String(),
          'view': view,
        };
      }
      while (all.length > _maxCopies) {
        all.remove(all.keys.first);
      }
      await prefs.setString(copies, jsonEncode(all));
    } catch (e) {
      debugPrint('Could not keep the event copy: $e');
    }
  }

  /// Binds a share link to the signed-in account — the link → sign in → edit
  /// path. Afterwards the security rules let them work directly.
  Future<Map<String, dynamic>> claimShare(String token) =>
      _call('claimEventShare', {'token': token});

  /// Live sessions linked to events of the caller's bands, newest first.
  Future<List<BandLiveSession>> myLiveSessions() async {
    final out = await _call('getMyLiveSessions', const {});
    return [
      for (final raw in (out['sessions'] as List<dynamic>? ?? const []))
        BandLiveSession.fromJson(Map<String, dynamic>.from(raw as Map)),
    ];
  }

  /// Links the event to [sessionId], or clears its link when that is null.
  /// Pass [endedSessionId] when clearing: the link goes only if it still
  /// points at that session, so ending never removes another host's link.
  Future<void> setEventLive({
    required String setlistId,
    required String? sessionId,
    String? endedSessionId,
    String? bandId,
    String? ownerUid,
  }) => _call(
    'setEventLive',
    {
      'bandId': bandId,
      'ownerUid': ownerUid,
      'setlistId': setlistId,
      'sessionId': sessionId,
      'endedSessionId': endedSessionId,
    },
    includeNull: const {'sessionId'},
  );

  Future<void> setSuggestionCandidate({
    required String setlistId,
    required String songId,
    required bool published,
    String? bandId,
    String? ownerUid,
  }) => _call('setEventSuggestionCandidate', {
    'bandId': bandId,
    'ownerUid': ownerUid,
    'setlistId': setlistId,
    'songId': songId,
    'published': published,
  });

  Future<void> submitSuggestion({
    required String type,
    String? token,
    String? bandId,
    String? ownerUid,
    String? setlistId,
    String? songId,
    String? text,
    Map<String, dynamic>? proposal,
  }) => _call('submitSuggestion', {
    'token': token,
    'bandId': bandId,
    'ownerUid': ownerUid,
    'setlistId': setlistId,
    'type': type,
    'songId': songId,
    'text': text,
    'proposal': proposal,
  });

  Future<void> resolveSuggestion({
    required String setlistId,
    required String suggestionId,
    required bool accept,
    String? bandId,
    String? ownerUid,
  }) => _call('resolveSuggestion', {
    'bandId': bandId,
    'ownerUid': ownerUid,
    'setlistId': setlistId,
    'suggestionId': suggestionId,
    'accept': accept,
  });
}
