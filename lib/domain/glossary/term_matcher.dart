import 'dart:collection';

import 'glossary_term.dart';
import 'punctuation_normalizer.dart';

class TermMatch {
  const TermMatch({
    required this.term,
    required this.start,
    required this.end,
    required this.matchedText,
  });

  final GlossaryTerm term;
  final int start;
  final int end;
  final String matchedText;
}

class _TrieEntry {
  const _TrieEntry(this.term, this.caseSensitiveCompact);

  final GlossaryTerm term;
  final String caseSensitiveCompact;
}

class _TrieNode {
  final Map<String, _TrieNode> children = <String, _TrieNode>{};
  final List<_TrieEntry> entries = <_TrieEntry>[];
}

/// Longest-match, non-overlapping glossary matcher backed by a character trie.
/// Matches both primary `source` and any English aliases in `sourceAliases`,
/// normalizing clause/paragraph punctuation (e.g. periods, quotes) and
/// canonicalizing apostrophe/hyphen variants (`’` -> `'`, `‐` -> `-`), while
/// preserving `-` and `'` significance and word boundaries.
class TermMatcher {
  static final RegExp _asciiWordChar = RegExp(r'[A-Za-z0-9]');

  static bool hasWordBoundary(String text, int start, int end) {
    if (start < 0 || end <= start || end > text.length) return false;
    final first = text[start];
    final last = text[end - 1];
    final firstIsWord = _asciiWordChar.hasMatch(first) ||
        isApostropheChar(first) ||
        isHyphenChar(first);
    final lastIsWord = _asciiWordChar.hasMatch(last) ||
        isApostropheChar(last) ||
        isHyphenChar(last);

    if (firstIsWord) {
      var prev = start - 1;
      while (prev >= 0 && _isInvisibleFormatChar(text[prev])) {
        prev--;
      }
      if (prev >= 0) {
        final prevCh = text[prev];
        if (_asciiWordChar.hasMatch(prevCh)) return false;
        if (isHyphenChar(prevCh) &&
            prev - 1 >= 0 &&
            _asciiWordChar.hasMatch(text[prev - 1])) {
          return false;
        }
        if (isApostropheChar(prevCh) &&
            prev - 1 >= 0 &&
            _asciiWordChar.hasMatch(text[prev - 1])) {
          return false;
        }
      }
    }

    if (lastIsWord) {
      var next = end;
      while (next < text.length && _isInvisibleFormatChar(text[next])) {
        next++;
      }
      if (next < text.length) {
        final nextCh = text[next];
        if (_asciiWordChar.hasMatch(nextCh)) return false;
        if (isHyphenChar(nextCh) &&
            next + 1 < text.length &&
            _asciiWordChar.hasMatch(text[next + 1])) {
          return false;
        }
        if (isApostropheChar(nextCh) &&
            next + 1 < text.length &&
            _asciiWordChar.hasMatch(text[next + 1])) {
          // Allow base-term match before English `'s` possessive
          // (e.g. `Frostpaw` in `Frostpaw’s`), while blocking contractions
          // (`can` in `can't`) or hyphenated/apostrophe names (`O` in `O'Brien`).
          final isPossessiveS = nextCh == "'" || isApostropheChar(nextCh)
              ? (text[next + 1] == 's' || text[next + 1] == 'S') &&
                  (next + 2 >= text.length ||
                      (!_asciiWordChar.hasMatch(text[next + 2]) &&
                          !isApostropheChar(text[next + 2]) &&
                          !isHyphenChar(text[next + 2])))
              : false;
          if (!isPossessiveS) return false;
        }
      }
    }
    return true;
  }

  List<TermMatch> match(String text, Iterable<GlossaryTerm> terms) {
    if (text.isEmpty) return const <TermMatch>[];

    final root = _TrieNode();
    void insertCandidate(GlossaryTerm term, String rawCandidate) {
      final candidate = rawCandidate.trim();
      if (candidate.isEmpty) return;
      final keys = normalizedTermMatchKeys(candidate, caseSensitive: false);
      if (keys.isEmpty) return;
      final caseSensitiveCompact = normalizeTermCompact(
        candidate,
        caseSensitive: true,
      );
      for (final key in keys) {
        var node = root;
        for (var i = 0; i < key.length; i++) {
          node = node.children.putIfAbsent(key[i], _TrieNode.new);
        }
        node.entries.add(_TrieEntry(term, caseSensitiveCompact));
      }
    }

    for (final term in terms) {
      if (!term.active) continue;
      insertCandidate(term, term.source);
      for (final alias in term.resolvedSourceAliases) {
        insertCandidate(term, alias);
      }
    }
    if (root.children.isEmpty) return const <TermMatch>[];

    final matches = <TermMatch>[];
    var index = 0;
    while (index < text.length) {
      final startChar = text[index];
      if (isIgnoredPunctuationChar(startChar) ||
          isNormalizedWhitespaceChar(startChar)) {
        index++;
        continue;
      }

      var activeNodes = <_TrieNode>[root];
      var cursor = index;
      _Candidate? best;

      while (cursor < text.length && activeNodes.isNotEmpty) {
        final ch = text[cursor];

        if (isNormalizedWhitespaceChar(ch)) {
          while (cursor + 1 < text.length &&
              isNormalizedWhitespaceChar(text[cursor + 1])) {
            cursor++;
          }
          final nextSet = LinkedHashSet<_TrieNode>.identity();
          for (final node in activeNodes) {
            final spaceChild = node.children[' '];
            if (spaceChild != null) {
              nextSet.add(spaceChild);
            }
          }
          activeNodes = nextSet.toList(growable: false);
          cursor++;
          continue;
        }

        if (isIgnoredPunctuationChar(ch)) {
          final nextSet = LinkedHashSet<_TrieNode>.identity();
          for (final node in activeNodes) {
            // Option 1: ignore non-word punctuation directly (e.g. U.S.A. -> USA).
            nextSet.add(node);
            // Option 2: treat non-word punctuation as a separator (e.g. Dr.Watson -> Dr Watson).
            final spaceChild = node.children[' '];
            if (spaceChild != null) {
              nextSet.add(spaceChild);
            }
          }
          activeNodes = nextSet.toList(growable: false);
          cursor++;
          continue;
        }

        final lower = canonicalizeWordPunctuation(ch).toLowerCase();
        final nextSet = LinkedHashSet<_TrieNode>.identity();
        final end = cursor + 1;
        String? cachedCompact;

        for (final node in activeNodes) {
          final next = node.children[lower];
          if (next == null) continue;
          nextSet.add(next);
          if (next.entries.isEmpty) continue;
          if (!hasWordBoundary(text, index, end)) continue;

          for (final entry in next.entries) {
            final term = entry.term;
            if (term.caseSensitive) {
              cachedCompact ??= normalizeTermCompact(
                text.substring(index, end),
                caseSensitive: true,
              );
              if (cachedCompact != entry.caseSensitiveCompact) continue;
            }
            if (best == null ||
                end - index > best.end - best.start ||
                (end - index == best.end - best.start &&
                    term.priority > best.term.priority)) {
              best = _Candidate(term: term, start: index, end: end);
            }
          }
        }

        activeNodes = nextSet.toList(growable: false);
        cursor = end;
      }

      if (best == null) {
        index++;
      } else {
        matches.add(
          TermMatch(
            term: best.term,
            start: best.start,
            end: best.end,
            matchedText: text.substring(best.start, best.end),
          ),
        );
        index = best.end;
      }
    }
    return matches;
  }

  static bool _isInvisibleFormatChar(String ch) =>
      ch == '\u00AD' || ch == '\u200B' || ch == '\uFEFF';
}

/// Returns `[start, end)` spans together with `termId` for active **fixed**
/// glossary terms (excluding soft `guidance` entries) found in [text]. Used for
/// deduplicated safe-term budgeting during DP sentence splitting.
List<({int start, int end, String termId})> fixedTermOccurrencesForText(
  String text,
  Iterable<GlossaryTerm> terms, [
  TermMatcher? matcher,
]) {
  if (text.isEmpty) return const <({int start, int end, String termId})>[];
  final activeFixed = terms.where((t) => t.active && !t.isGuidance);
  final effectiveMatcher = matcher ?? TermMatcher();
  final matches = effectiveMatcher.match(text, activeFixed);
  if (matches.isEmpty) return const <({int start, int end, String termId})>[];
  return <({int start, int end, String termId})>[
    for (final m in matches) (start: m.start, end: m.end, termId: m.term.id),
  ];
}

/// Returns `[start, end)` spans for active **fixed** glossary terms (excluding
/// soft `guidance` entries) found in [text].
List<({int start, int end})> fixedTermSpansForText(
  String text,
  Iterable<GlossaryTerm> terms, [
  TermMatcher? matcher,
]) {
  final occs = fixedTermOccurrencesForText(text, terms, matcher);
  if (occs.isEmpty) return const <({int start, int end})>[];
  return <({int start, int end})>[
    for (final o in occs) (start: o.start, end: o.end),
  ];
}

class _Candidate {
  const _Candidate({
    required this.term,
    required this.start,
    required this.end,
  });

  final GlossaryTerm term;
  final int start;
  final int end;
}
