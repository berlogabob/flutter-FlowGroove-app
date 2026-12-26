import 'package:equatable/equatable.dart';

import 'live_transport.dart';
import 'metronome_state.dart';
import 'section.dart';
import 'section_span.dart';
import 'song.dart';

/// The song the host is currently playing live, with its sections and the
/// spans followers track against the shared bar grid.
class LiveSong extends Equatable {
  const LiveSong({
    required this.title,
    required this.artist,
    required this.bpm,
    required this.beatsPerBar,
    required this.sections,
    required this.spans,
  });

  /// Create from JSON map. Missing lists default to an empty list.
  factory LiveSong.fromJson(Map<String, dynamic> json) => LiveSong(
    title: json['title'] as String? ?? '',
    artist: json['artist'] as String? ?? '',
    bpm: (json['bpm'] as num?)?.toDouble() ?? 0,
    beatsPerBar: (json['beatsPerBar'] as num?)?.toInt() ?? 0,
    sections:
        (json['sections'] as List<dynamic>?)
            ?.map((e) => Section.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const <Section>[],
    spans:
        (json['spans'] as List<dynamic>?)
            ?.map((e) => SectionSpan.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const <SectionSpan>[],
  );

  final String title;
  final String artist;
  final double bpm;
  final int beatsPerBar;
  final List<Section> sections;
  final List<SectionSpan> spans;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'artist': artist,
    'bpm': bpm,
    'beatsPerBar': beatsPerBar,
    'sections': sections.map((s) => s.toJson()).toList(),
    'spans': spans.map((s) => s.toJson()).toList(),
  };

  @override
  List<Object?> get props => [title, artist, bpm, beatsPerBar, sections, spans];
}

/// A jam has no song: followers get the tempo, the beat and who plays what.
LiveSong liveJamSong(MetronomeState m) => LiveSong(
  title: '',
  artist: '',
  bpm: m.exactBpm ?? m.bpm.toDouble(),
  beatsPerBar: m.beatsPerMeasure,
  sections: const [],
  spans: const [],
);

LiveSong liveSongFrom(Song song, MetronomeState m, List<SectionSpan> spans) =>
    LiveSong(
      title: song.title,
      artist: song.artist,
      bpm: m.exactBpm ?? m.bpm.toDouble(),
      beatsPerBar: m.beatsPerMeasure,
      sections: song.sections,
      // The backing keeps the previous song's spans when the new song has
      // no backing of its own: drop any span that isn't this song's.
      spans: [
        for (final span in spans)
          if (song.sections.any((s) => s.id == span.sectionId)) span,
      ],
    );

class LiveSetlistItem extends Equatable {
  const LiveSetlistItem({required this.title, required this.artist});

  factory LiveSetlistItem.fromJson(Map<String, dynamic> json) =>
      LiveSetlistItem(
        title: json['title'] as String? ?? '',
        artist: json['artist'] as String? ?? '',
      );

  final String title;
  final String artist;

  Map<String, dynamic> toJson() => {'title': title, 'artist': artist};

  @override
  List<Object?> get props => [title, artist];
}

class LiveSetlist extends Equatable {
  const LiveSetlist({
    required this.title,
    required this.items,
    required this.index,
  });

  factory LiveSetlist.fromJson(Map<String, dynamic> json) => LiveSetlist(
    title: json['title'] as String? ?? '',
    items:
        (json['items'] as List<dynamic>?)
            ?.map(
              (item) => LiveSetlistItem.fromJson(item as Map<String, dynamic>),
            )
            .toList() ??
        const <LiveSetlistItem>[],
    index: (json['index'] as num?)?.toInt() ?? 0,
  );

  final String title;
  final List<LiveSetlistItem> items;
  final int index;

  Map<String, dynamic> toJson() => {
    'title': title,
    'items': items.map((item) => item.toJson()).toList(),
    'index': index,
  };

  @override
  List<Object?> get props => [title, items, index];
}

/// A live session: the song in play plus the host's transport state.
class LiveSession extends Equatable {
  const LiveSession({
    required this.id,
    required this.hostUid,
    required this.status,
    required this.song,
    required this.transport,
    this.setlist,
    this.heartbeatMs,
    this.hostName = '',
    this.hostRole = '',
  });

  /// Create from a Firestore document.
  ///
  /// [id] is the document id of the session, not a field inside [json].
  factory LiveSession.fromJson(String id, Map<String, dynamic> json) =>
      LiveSession(
        id: id,
        hostUid: json['hostUid'] as String? ?? '',
        status: json['status'] as String? ?? '',
        song: LiveSong.fromJson(
          json['song'] as Map<String, dynamic>? ?? const <String, dynamic>{},
        ),
        setlist: json['setlist'] == null
            ? null
            : LiveSetlist.fromJson(json['setlist'] as Map<String, dynamic>),
        transport: LiveTransport.fromJson(
          json['transport'] as Map<String, dynamic>? ??
              const <String, dynamic>{},
        ),
        heartbeatMs: _millis(json['heartbeatAt']),
        hostName: json['hostName'] as String? ?? '',
        hostRole: json['hostRole'] as String? ?? '',
      );

  // A Firestore Timestamp (or a pending server timestamp, read as null),
  // kept free of the Firestore import like the rest of the models.
  static int? _millis(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is DateTime) return value.millisecondsSinceEpoch;
    try {
      return ((value as dynamic).millisecondsSinceEpoch as num).toInt();
    } catch (_) {
      return null;
    }
  }

  /// How long a host may go without a heartbeat before followers treat it as
  /// gone. The host beats every [heartbeatInterval]; the server uses the same
  /// limit when it offers an event's live session.
  static const staleAfter = Duration(minutes: 3);
  static const heartbeatInterval = Duration(minutes: 1);

  /// Firestore doc id; not written by [toJson].
  final String id;
  final String hostUid;
  final String status;
  final LiveSong song;
  final LiveTransport transport;
  final LiveSetlist? setlist;

  /// Server time of the host's last heartbeat; null for a session from an app
  /// version without heartbeats, or a write still waiting for its timestamp.
  final int? heartbeatMs;

  /// Shown in the jam roster; empty from app versions before jams.
  final String hostName;

  /// The part the host plays in a jam (see [jamRoles]); empty until picked.
  final String hostRole;

  /// Whether this session is currently live.
  bool get isLive => status == 'live';

  /// Started without a song: a jam. Loading a song later makes it a song
  /// session for everyone.
  bool get isJam => song.title.isEmpty && song.sections.isEmpty;

  /// Live by status, but the host has not been heard from for [staleAfter]:
  /// its app crashed, was killed or lost its network without ending.
  bool hostGone(int serverNowMs) {
    final beat = heartbeatMs;
    return isLive &&
        beat != null &&
        serverNowMs - beat > staleAfter.inMilliseconds;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'hostUid': hostUid,
    'status': status,
    'song': song.toJson(),
    'transport': transport.toJson(),
    if (setlist != null) 'setlist': setlist!.toJson(),
    if (hostName.isNotEmpty) 'hostName': hostName,
    if (hostRole.isNotEmpty) 'hostRole': hostRole,
  };

  @override
  List<Object?> get props => [
    id,
    hostUid,
    status,
    song,
    transport,
    setlist,
    heartbeatMs,
    hostName,
    hostRole,
  ];
}

/// The parts a jam player can pick, in roster order.
const jamRoles = ['Vocals', 'Guitar', 'Bass', 'Keys', 'Drums', 'Other'];

/// A follower who picked a part in a jam: `liveSessions/{id}/players/{uid}`.
class LivePlayer extends Equatable {
  const LivePlayer({
    required this.uid,
    required this.name,
    required this.role,
    this.updatedMs,
  });

  factory LivePlayer.fromJson(String uid, Map<String, dynamic> json) =>
      LivePlayer(
        uid: uid,
        name: json['name'] as String? ?? '',
        role: json['role'] as String? ?? '',
        updatedMs: LiveSession._millis(json['updatedAt']),
      );

  final String uid;
  final String name;
  final String role;

  /// Server time of the player's last refresh; a player whose app died
  /// drops off the roster after [LiveSession.staleAfter].
  final int? updatedMs;

  bool gone(int serverNowMs) {
    final at = updatedMs;
    return at != null &&
        serverNowMs - at > LiveSession.staleAfter.inMilliseconds;
  }

  @override
  List<Object?> get props => [uid, name, role, updatedMs];
}

/// Roster order: by part as listed in [jamRoles], then by name.
List<LivePlayer> sortedRoster(Iterable<LivePlayer> players) {
  int rank(String role) {
    final i = jamRoles.indexOf(role);
    return i < 0 ? jamRoles.length : i;
  }

  return players.toList()..sort((a, b) {
    final byRole = rank(a.role).compareTo(rank(b.role));
    return byRole != 0
        ? byRole
        : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
}

/// A live session linked to an event of one of the user's bands, as
/// `getMyLiveSessions` lists it for the "Live now" card.
class BandLiveSession extends Equatable {
  const BandLiveSession({
    required this.sessionId,
    required this.bandId,
    required this.bandName,
    required this.setlistId,
    required this.setlistName,
    required this.hostName,
    required this.isHost,
  });

  factory BandLiveSession.fromJson(Map<String, dynamic> json) =>
      BandLiveSession(
        sessionId: json['sessionId'] as String? ?? '',
        bandId: json['bandId'] as String? ?? '',
        bandName: json['bandName'] as String? ?? '',
        setlistId: json['setlistId'] as String? ?? '',
        setlistName: json['setlistName'] as String? ?? '',
        hostName: json['hostName'] as String? ?? '',
        isHost: json['isHost'] as bool? ?? false,
      );

  final String sessionId;
  final String bandId;
  final String bandName;
  final String setlistId;
  final String setlistName;
  final String hostName;

  /// The caller hosts it: their own session is not offered to them.
  final bool isHost;

  @override
  List<Object?> get props => [
    sessionId,
    bandId,
    bandName,
    setlistId,
    setlistName,
    hostName,
    isHost,
  ];
}
