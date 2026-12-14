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
/// ignoring punctuation differences (curly/straight apostrophes, hyphens,
/// dashes, periods, quotes, etc.) while preserving word boundaries and
/// per-term case sensitivity.
class TermMatcher {
  static final RegExp _asciiWordChar = RegExp(r'[A-Za-z0-9]');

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
      for (final alias in term.sourceAliases) {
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
            // Option 1: ignore punctuation directly (e.g. O’Brien -> O'Brien, U.S.A. -> USA).
            nextSet.add(node);
            // Option 2: treat punctuation as a word separator (e.g. Shadow-King -> Shadow King).
            final spaceChild = node.children[' '];
            if (spaceChild != null) {
              nextSet.add(spaceChild);
            }
          }
          activeNodes = nextSet.toList(growable: false);
          cursor++;
          continue;
        }

        final lower = ch.toLowerCase();
        final nextSet = LinkedHashSet<_TrieNode>.identity();
        final end = cursor + 1;
        String? cachedCompact;

        for (final node in activeNodes) {
          final next = node.children[lower];
          if (next == null) continue;
          nextSet.add(next);
          if (next.entries.isEmpty) continue;
          if (!_hasWordBoundary(text, index, end)) continue;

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

  bool _hasWordBoundary(String text, int start, int end) {
    final first = text[start];
    final last = text[end - 1];
    final firstIsWord = _asciiWordChar.hasMatch(first);
    final lastIsWord = _asciiWordChar.hasMatch(last);
    if (firstIsWord) {
      var prev = start - 1;
      while (prev >= 0 && _isInvisibleFormatChar(text[prev])) {
        prev--;
      }
      if (prev >= 0 && _asciiWordChar.hasMatch(text[prev])) return false;
    }
    if (lastIsWord) {
      var next = end;
      while (next < text.length && _isInvisibleFormatChar(text[next])) {
        next++;
      }
      if (next < text.length && _asciiWordChar.hasMatch(text[next])) {
        return false;
      }
    }
    return true;
  }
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
