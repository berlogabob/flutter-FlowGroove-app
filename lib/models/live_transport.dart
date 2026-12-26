import 'package:equatable/equatable.dart';

/// The host's live transport state broadcast to followers.
///
/// The host owns the single bar grid. Followers do not run their own clock for
/// position; instead they anchor to [anchorBar] at [anchorServerMs] (server time
/// in milliseconds) and derive their current bar from the elapsed server time
/// since that anchor. This keeps every player on the same grid without
/// drift.
///
/// A change (tempo, meter, next song) is announced ahead: its anchor is a bar
/// line that is still to come, and until then [before] holds. App versions up
/// to 0.42 do not know [before] and count back from the anchor.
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
    this.before,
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
    before: switch (json['before']) {
      final Map<Object?, Object?> before => LiveTransport.fromJson(
        before.cast<String, dynamic>(),
      ),
      _ => null,
    },
  );

  final bool playing;
  final double bpm;
  final int beatsPerBar;
  final int anchorBar;
  final int anchorServerMs;
  final String? playingId;
  final String? queuedId;
  final int? queuedAtBar;

  /// What is played until [anchorServerMs]; null when nothing is announced.
  final LiveTransport? before;

  /// Whether there is a beat to count. A wrong value from another app version
  /// must not divide by zero.
  bool get hasBeat => bpm >= 1 && bpm <= 600 && beatsPerBar >= 1;

  double get barMs => beatsPerBar * 60000 / bpm;

  /// What is played at [serverMs]: this, or [before] while that still holds.
  LiveTransport at(int serverMs) =>
      serverMs < anchorServerMs ? before ?? this : this;

  /// The same beat counted from another bar line, without [before].
  LiveTransport anchoredAt({required int bar, required int serverMs}) =>
      LiveTransport(
        playing: playing,
        bpm: bpm,
        beatsPerBar: beatsPerBar,
        anchorBar: bar,
        anchorServerMs: serverMs,
        playingId: playingId,
        queuedId: queuedId,
        queuedAtBar: queuedAtBar,
      );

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
    if (before case final before?) {
      data['before'] = before.toJson();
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
    before,
  ];
}
