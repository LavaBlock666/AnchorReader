import 'glossary_term.dart';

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
  const _TrieEntry(this.term, this.candidate);

  final GlossaryTerm term;
  final String candidate;
}

class _TrieNode {
  final Map<String, _TrieNode> children = <String, _TrieNode>{};
  final List<_TrieEntry> entries = <_TrieEntry>[];
}

/// Longest-match, non-overlapping glossary matcher backed by a character trie.
/// Matches both primary `source` and any English aliases in `sourceAliases`.
class TermMatcher {
  List<TermMatch> match(String text, Iterable<GlossaryTerm> terms) {
    if (text.isEmpty) return const <TermMatch>[];

    final root = _TrieNode();
    void insertCandidate(GlossaryTerm term, String rawCandidate) {
      final candidate = rawCandidate.trim();
      if (candidate.isEmpty) return;
      var node = root;
      for (final char in candidate.toLowerCase().split('')) {
        node = node.children.putIfAbsent(char, _TrieNode.new);
      }
      node.entries.add(_TrieEntry(term, candidate));
    }

    for (final term in terms) {
      if (!term.active) continue;
      insertCandidate(term, term.source);
      for (final alias in term.sourceAliases) {
        insertCandidate(term, alias);
      }
    }

    final matches = <TermMatch>[];
    var index = 0;
    while (index < text.length) {
      var node = root;
      var cursor = index;
      _Candidate? best;

      while (cursor < text.length) {
        final next = node.children[text[cursor].toLowerCase()];
        if (next == null) break;
        node = next;
        cursor++;
        for (final entry in node.entries) {
          final term = entry.term;
          final found = text.substring(index, cursor);
          if (term.caseSensitive && found != entry.candidate) continue;
          if (!_hasWordBoundary(text, index, cursor, entry.candidate)) continue;
          if (best == null ||
              cursor - index > best.end - best.start ||
              (cursor - index == best.end - best.start &&
                  term.priority > best.term.priority)) {
            best = _Candidate(term: term, start: index, end: cursor);
          }
        }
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

  bool _hasWordBoundary(String text, int start, int end, String candidate) {
    final first = candidate[0];
    final last = candidate[candidate.length - 1];
    final firstIsWord = RegExp(r'[A-Za-z0-9]').hasMatch(first);
    final lastIsWord = RegExp(r'[A-Za-z0-9]').hasMatch(last);
    if (firstIsWord && start > 0) {
      if (RegExp(r'[A-Za-z0-9]').hasMatch(text[start - 1])) return false;
    }
    if (lastIsWord && end < text.length) {
      if (RegExp(r'[A-Za-z0-9]').hasMatch(text[end])) return false;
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
