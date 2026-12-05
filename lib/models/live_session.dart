import 'package:equatable/equatable.dart';

import 'live_transport.dart';
import 'section.dart';
import 'section_span.dart';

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
            ?.map((dynamic e) => Section.fromJson(e as Map<String, dynamic>))
            .toList() ??
        const <Section>[],
    spans:
        (json['spans'] as List<dynamic>?)
            ?.map(
              (dynamic e) => SectionSpan.fromJson(e as Map<String, dynamic>),
            )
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

/// A live session: the song in play plus the host's transport state.
class LiveSession extends Equatable {
  const LiveSession({
    required this.id,
    required this.hostUid,
    required this.status,
    required this.song,
    required this.transport,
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
        transport: LiveTransport.fromJson(
          json['transport'] as Map<String, dynamic>? ??
              const <String, dynamic>{},
        ),
      );

  /// Firestore doc id; not written by [toJson].
  final String id;
  final String hostUid;
  final String status;
  final LiveSong song;
  final LiveTransport transport;

  /// Whether this session is currently live.
  bool get isLive => status == 'live';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'hostUid': hostUid,
    'status': status,
    'song': song.toJson(),
    'transport': transport.toJson(),
  };

  @override
  List<Object?> get props => [id, hostUid, status, song, transport];
}
