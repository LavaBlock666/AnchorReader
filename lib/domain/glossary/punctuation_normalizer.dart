/// Shared punctuation-stripping and normalization helpers used by both
/// translation-time glossary matching and tap/selection word lookup.
///
/// Word-internal apostrophes (`'`, `’`, `‘`, `ʼ`) and hyphens (`-`, `‐`, `‑`)
/// are NOT ignored as clause/paragraph punctuation: they are canonicalized to
/// ASCII `'` / `-` and preserved so terms like `Shadow-King` or `O'Brien` keep
/// their distinction.
final RegExp _punctuationCharRegex = RegExp(
  r"(?!['\-\u2018\u2019\u02BC\u2010\u2011])[\p{P}\u00AD\u200B\uFEFF\u00B7\u2022\u2027]",
  unicode: true,
);

final RegExp _punctuationRunRegex = RegExp(
  r"(?:(?!['\-\u2018\u2019\u02BC\u2010\u2011])[\p{P}\u00AD\u200B\uFEFF\u00B7\u2022\u2027])+",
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

/// Canonicalizes curly/typographic apostrophes and hyphens to ASCII `'` / `-`.
String canonicalizeWordPunctuation(String raw) => raw
    .replaceAll('\u2019', "'")
    .replaceAll('\u2018', "'")
    .replaceAll('\u02BC', "'")
    .replaceAll('\u2010', '-')
    .replaceAll('\u2011', '-');

/// Returns true if [ch] is a canonical or typographic apostrophe.
bool isApostropheChar(String ch) =>
    ch == "'" || ch == '\u2019' || ch == '\u2018' || ch == '\u02BC';

/// Returns true if [ch] is an ASCII hyphen or Unicode hyphen character.
bool isHyphenChar(String ch) => ch == '-' || ch == '\u2010' || ch == '\u2011';

/// Returns true if the single character [ch] is a clause/paragraph Unicode
/// punctuation mark or invisible formatting character (excluding `-` and `'`).
bool isIgnoredPunctuationChar(String ch) =>
    ch.isNotEmpty && _punctuationCharRegex.hasMatch(ch);

/// Returns true if the single character [ch] is whitespace (including NBSP).
bool isNormalizedWhitespaceChar(String ch) =>
    ch.isNotEmpty && _whitespaceCharRegex.hasMatch(ch);

/// Strips leading/trailing punctuation and invisible characters and collapses
/// internal whitespace (including NBSP) into single ASCII spaces, while
/// keeping internal apostrophes/hyphens intact and canonicalized.
String stripEdgePunctuationAndCollapseSpaces(String raw) {
  final stripped = raw
      .replaceAll('\u00AD', '')
      .replaceAll('\u200B', '')
      .replaceAll('\uFEFF', '')
      .replaceAll(_edgePunctuationRegex, '');
  return canonicalizeWordPunctuation(stripped)
      .replaceAll(_whitespaceRunRegex, ' ')
      .trim();
}

/// Removes non-word punctuation (preserving hyphens and apostrophes) while
/// preserving word-separating spaces.
String normalizeTermStripPunct(
  String raw, {
  required bool caseSensitive,
}) {
  final cleaned = canonicalizeWordPunctuation(raw)
      .replaceAll(_punctuationRunRegex, '')
      .replaceAll(_whitespaceRunRegex, ' ')
      .trim();
  return caseSensitive ? cleaned : cleaned.toLowerCase();
}

/// Replaces non-word punctuation runs with spaces (e.g. `Dr.Watson` ->
/// `Dr Watson`) while preserving hyphens and apostrophes.
String normalizeTermPunctToSpace(
  String raw, {
  required bool caseSensitive,
}) {
  final cleaned = canonicalizeWordPunctuation(raw)
      .replaceAll(_punctuationRunRegex, ' ')
      .replaceAll(_whitespaceRunRegex, ' ')
      .trim();
  return caseSensitive ? cleaned : cleaned.toLowerCase();
}

/// Removes non-word punctuation and whitespace, leaving effective word
/// characters including canonical `-` and `'`.
String normalizeTermCompact(
  String raw, {
  required bool caseSensitive,
}) {
  final cleaned = canonicalizeWordPunctuation(raw)
      .replaceAll(_punctuationRunRegex, '')
      .replaceAll(_whitespaceRunRegex, '');
  return caseSensitive ? cleaned : cleaned.toLowerCase();
}

/// Returns the distinct normalized matching keys for [raw]: both the
/// punctuation-stripped form and the non-word-punctuation-as-space form.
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
