import 'package:flowgroove/models/song.dart';
import 'package:flowgroove/models/song_duplicate.dart';
import 'package:flowgroove/services/matching/song_duplicate_detector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Song song(String id, String title) => Song(
    id: id,
    title: title,
    artist: 'Band',
    createdAt: DateTime(2024),
    updatedAt: DateTime(2024),
  );

  SongDuplicateConfidence? confidence(String a, String b) =>
      const SongDuplicateDetector()
          .compare(song('a', a), song('b', b))
          ?.confidence;

  test('different songs that start the same are not exact', () {
    for (final (a, b) in [
      ('Stay With Me', 'Stay With You'),
      ('Me x You', 'Me x Them'),
      ('Man vs Machine', 'Man vs Nature'),
      ('Song - Remix', 'Song'),
    ]) {
      expect(
        confidence(a, b),
        isNot(SongDuplicateConfidence.exact),
        reason: '$a / $b',
      );
    }
  });

  test('case, punctuation and featuring credits still match exactly', () {
    for (final (a, b) in [
      ("Don't Stop", 'dont  stop!'),
      ('Stay (feat. Ann)', 'Stay'),
      ('Stay ft. Ann', 'Stay featuring Bob'),
    ]) {
      expect(
        confidence(a, b),
        SongDuplicateConfidence.exact,
        reason: '$a / $b',
      );
    }
  });
}
