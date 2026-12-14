/// Shared punctuation-stripping and normalization helpers used by both
/// translation-time glossary matching and tap/selection word lookup.
final RegExp _punctuationCharRegex = RegExp(
  r'[\p{P}\u00AD\u200B\uFEFF\u00B7\u2022\u2027]',
  unicode: true,
);

final RegExp _punctuationRunRegex = RegExp(
  r'[\p{P}\u00AD\u200B\uFEFF\u00B7\u2022\u2027]+',
  unicode: true,
);

final RegExp _edgePunctuationRegex = RegExp(
  r'^[\p{P}\s\u00A0\u00AD\u200B\uFEFF\u00B7\u2022\u2027]+|'
  r'[\p{P}\s\u00A0\u00AD\u200B\uFEFF\u00B7\u2022\u2027]+$',
  unicode: true,
);

final RegExp _whitespaceCharRegex = RegExp(
  r'[\s\u00A0\u2000-\u200A\u202F\u205F\u3000]',
);

final RegExp _whitespaceRunRegex = RegExp(
  r'[\s\u00A0\u2000-\u200A\u202F\u205F\u3000]+',
);

/// Returns true if the single character [ch] is a Unicode punctuation mark or
/// invisible hyphen/zero-width formatting character.
bool isIgnoredPunctuationChar(String ch) =>
    ch.isNotEmpty && _punctuationCharRegex.hasMatch(ch);

/// Returns true if the single character [ch] is whitespace (including NBSP).
bool isNormalizedWhitespaceChar(String ch) =>
    ch.isNotEmpty && _whitespaceCharRegex.hasMatch(ch);

/// Strips leading/trailing punctuation and invisible characters and collapses
/// internal whitespace (including NBSP) into single ASCII spaces.
String stripEdgePunctuationAndCollapseSpaces(String raw) {
  final stripped = raw
      .replaceAll('\u00AD', '')
      .replaceAll('\u200B', '')
      .replaceAll('\uFEFF', '')
      .replaceAll(_edgePunctuationRegex, '');
  return stripped.replaceAll(_whitespaceRunRegex, ' ').trim();
}

/// Removes all punctuation characters while preserving word-separating spaces.
String normalizeTermStripPunct(
  String raw, {
  required bool caseSensitive,
}) {
  final cleaned = raw
      .replaceAll(_punctuationRunRegex, '')
      .replaceAll(_whitespaceRunRegex, ' ')
      .trim();
  return caseSensitive ? cleaned : cleaned.toLowerCase();
}

/// Replaces punctuation runs with spaces so hyphenated/dotted/comma-separated
/// variants (e.g. `Shadow-King`, `Dr.Watson`) match space-separated terms.
String normalizeTermPunctToSpace(
  String raw, {
  required bool caseSensitive,
}) {
  final cleaned = raw
      .replaceAll(_punctuationRunRegex, ' ')
      .replaceAll(_whitespaceRunRegex, ' ')
      .trim();
  return caseSensitive ? cleaned : cleaned.toLowerCase();
}

/// Removes all punctuation and whitespace, leaving only effective characters.
String normalizeTermCompact(
  String raw, {
  required bool caseSensitive,
}) {
  final cleaned = raw
      .replaceAll(_punctuationRunRegex, '')
      .replaceAll(_whitespaceRunRegex, '');
  return caseSensitive ? cleaned : cleaned.toLowerCase();
}

/// Returns the distinct normalized matching keys for [raw]: both the
/// punctuation-stripped form and the punctuation-as-space form.
List<String> normalizedTermMatchKeys(
  String raw, {
  required bool caseSensitive,
}) {
  final keys = <String>[];
  final stripped = normalizeTermStripPunct(raw, caseSensitive: caseSensitive);
  if (stripped.isNotEmpty) {
    keys.add(stripped);
  }
  final spaced = normalizeTermPunctToSpace(raw, caseSensitive: caseSensitive);
  if (spaced.isNotEmpty && spaced != stripped) {
    keys.add(spaced);
  }
  return keys;
}
