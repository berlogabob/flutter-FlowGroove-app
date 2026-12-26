import 'package:flowgroove/models/song_suggestion.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String? shown(int ms) => SongSuggestion.fromMusicBrainz(
    id: 'a',
    title: 'Title',
    artist: 'Band',
    durationMs: ms,
  ).formattedDuration;

  test('seconds never show as 60', () {
    expect(shown(119600), '2:00');
    expect(shown(185000), '3:05');
    expect(shown(59400), '0:59');
  });
}
