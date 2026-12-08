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

LiveSong liveSongFrom(Song song, MetronomeState m, List<SectionSpan> spans) =>
    LiveSong(
      title: song.title,
      artist: song.artist,
      bpm: m.bpm.toDouble(),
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
      );

  /// Firestore doc id; not written by [toJson].
  final String id;
  final String hostUid;
  final String status;
  final LiveSong song;
  final LiveTransport transport;
  final LiveSetlist? setlist;

  /// Whether this session is currently live.
  bool get isLive => status == 'live';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'hostUid': hostUid,
    'status': status,
    'song': song.toJson(),
    'transport': transport.toJson(),
    if (setlist != null) 'setlist': setlist!.toJson(),
  };

  @override
  List<Object?> get props => [id, hostUid, status, song, transport, setlist];
}
