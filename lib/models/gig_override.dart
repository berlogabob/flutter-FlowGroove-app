import 'setlist.dart';
import 'song.dart';

/// Per-gig key and tempo (UX audit P1-4): a setlist entry can play its song
/// in another key or at another BPM than the song's own "our version"
/// without changing the song for every other setlist.
extension GigOverride on SetlistItem {
  /// [song] as this gig plays it. Returns [song] itself when nothing is set.
  Song applyGigOverride(Song song) {
    if (!hasGigOverride) return song;
    return song.copyWith(
      ourKey: keyOverride ?? song.ourKey,
      ourBPM: bpmOverride ?? song.ourBPM,
    );
  }
}
