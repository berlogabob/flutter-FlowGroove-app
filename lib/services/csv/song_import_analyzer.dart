import '../../models/song.dart';
import '../../models/song_duplicate.dart';
import '../../models/song_import_plan.dart';
import '../matching/song_duplicate_detector.dart';
import '../matching/song_merge_resolver.dart';
import '../matching/song_normalizer.dart';

/// Plans an import. Only an exact match is merged without asking; a row that
/// merely looks like a song is added and listed for the user to check, because
/// a wrong merge loses the song while an extra copy can be merged later.
class SongImportAnalyzer {
  const SongImportAnalyzer({
    this.lookAlikeThreshold = 90,
    this.detector = const SongDuplicateDetector(),
    this.resolver = const SongMergeResolver(),
  });

  final double lookAlikeThreshold;
  final SongDuplicateDetector detector;
  final SongMergeResolver resolver;

  SongImportAnalysis analyze({
    required List<Song> importedSongs,
    required List<Song> librarySongs,
    List<String> errors = const [],
    List<String> warnings = const [],
  }) {
    final additions = <Song>[];
    final updates = <String, _MutableUpdate>{};
    final lookAlikes = <String>[];

    for (final imported in importedSongs) {
      final libraryMatch = _automaticMatch(imported, librarySongs);
      if (libraryMatch != null) {
        final existing = updates[libraryMatch.match.id];
        final base = existing?.merged ?? libraryMatch.match;
        updates[libraryMatch.match.id] = _MutableUpdate(
          original: existing?.original ?? libraryMatch.match,
          merged: resolver.mergeImport(base, imported),
          sources: [...?existing?.sources, imported],
        );
        continue;
      }

      final additionMatch = _automaticMatch(imported, additions);
      if (additionMatch != null) {
        final index = additions.indexWhere(
          (song) => song.id == additionMatch.match.id,
        );
        additions[index] = resolver.mergeImport(additions[index], imported);
        continue;
      }

      final lookAlike = _lookAlike(imported, [...librarySongs, ...additions]);
      if (lookAlike != null) {
        lookAlikes.add(
          '"${imported.title}" looks like "${lookAlike.match.title}". '
          'It will be added as a new song.',
        );
      }
      additions.add(imported);
    }

    return SongImportAnalysis(
      rowsRead: importedSongs.length + errors.length,
      songsToCreate: additions,
      updates: updates.values
          .map(
            (update) => SongImportUpdate(
              original: update.original,
              merged: update.merged,
              sources: update.sources,
            ),
          )
          .toList(),
      errors: errors,
      warnings: [...warnings, ...lookAlikes],
    );
  }

  SongDuplicateCandidate? _automaticMatch(
    Song source,
    Iterable<Song> candidates,
  ) {
    for (final match in detector.findMatches(source, candidates)) {
      if (match.variantMismatch) continue;
      if (match.confidence == SongDuplicateConfidence.exact &&
          _sameNumbers(source, match.match)) {
        return match;
      }
    }
    return null;
  }

  SongDuplicateCandidate? _lookAlike(Song source, Iterable<Song> candidates) {
    for (final match in detector.findMatches(source, candidates)) {
      if (match.variantMismatch) continue;
      if (match.score >= lookAlikeThreshold &&
          _sameNumbers(source, match.match)) {
        return match;
      }
    }
    return null;
  }

  /// "Blues 1" and "Blues 2" are different songs however alike they look.
  bool _sameNumbers(Song a, Song b) => _numbers(a) == _numbers(b);

  String _numbers(Song song) => RegExp(r'\p{N}+', unicode: true)
      .allMatches(SongNormalizer.identityTitle(song.title))
      .map((match) => match[0])
      .join(' ');
}

class _MutableUpdate {
  const _MutableUpdate({
    required this.original,
    required this.merged,
    required this.sources,
  });

  final Song original;
  final Song merged;
  final List<Song> sources;
}
