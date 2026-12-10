import 'package:equatable/equatable.dart';

/// The host's live transport state broadcast to followers.
///
/// The host owns the single bar grid. Followers do not run their own clock for
/// position; instead they anchor to [anchorBar] at [anchorServerMs] (server time
/// in milliseconds) and derive their current bar from the elapsed server time
/// since that anchor. This keeps every player on the same grid without
/// drift.
class LiveTransport extends Equatable {
  const LiveTransport({
    required this.playing,
    required this.bpm,
    required this.beatsPerBar,
    required this.anchorBar,
    required this.anchorServerMs,
    this.playingId,
    this.queuedId,
    this.queuedAtBar,
  });

  factory LiveTransport.fromJson(Map<String, dynamic> json) => LiveTransport(
    playing: json['playing'] as bool? ?? false,
    bpm: (json['bpm'] as num?)?.toDouble() ?? 120,
    beatsPerBar: (json['beatsPerBar'] as num?)?.toInt() ?? 4,
    anchorBar: (json['anchorBar'] as num?)?.toInt() ?? 0,
    anchorServerMs: (json['anchorServerMs'] as num?)?.toInt() ?? 0,
    playingId: json['playingId'] as String?,
    queuedId: json['queuedId'] as String?,
    queuedAtBar: (json['queuedAtBar'] as num?)?.toInt(),
  );

  final bool playing;
  final double bpm;
  final int beatsPerBar;
  final int anchorBar;
  final int anchorServerMs;
  final String? playingId;
  final String? queuedId;
  final int? queuedAtBar;

  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{
      'playing': playing,
      'bpm': bpm,
      'beatsPerBar': beatsPerBar,
      'anchorBar': anchorBar,
      'anchorServerMs': anchorServerMs,
    };
    if (playingId != null) {
      data['playingId'] = playingId;
    }
    if (queuedId != null) {
      data['queuedId'] = queuedId;
    }
    if (queuedAtBar != null) {
      data['queuedAtBar'] = queuedAtBar;
    }
    return data;
  }

  @override
  List<Object?> get props => [
    playing,
    bpm,
    beatsPerBar,
    anchorBar,
    anchorServerMs,
    playingId,
    queuedId,
    queuedAtBar,
  ];
}
