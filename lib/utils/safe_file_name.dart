/// [title] as the stem of a file name: letters and digits of any alphabet,
/// spaces, `_` and `-`. Cut short so a long title still fits the file system's
/// byte limit.
String safeFileStem(String title, {required String fallback}) {
  final cleaned = String.fromCharCodes(
    title
        .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}_\s-]', unicode: true), '')
        .trim()
        .runes
        .take(60),
  ).trim();
  return cleaned.isEmpty ? fallback : cleaned;
}
