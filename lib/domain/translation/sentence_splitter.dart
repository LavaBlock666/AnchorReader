import 'dart:math' as math;

class SentenceSlice {
  const SentenceSlice({
    required this.start,
    required this.end,
    required this.text,
  });

  final int start;
  final int end;
  final String text;
}

/// 英文分句器（P2.6）：
/// - 正确豁免缩写（`Mr.`/`Dr.`/`i.e.`/`U.S.A.`/单字母首字母缩写）、小数与省略号；
/// - 识别对话引号后的小写归属语（如 `“Wait!” she cried.` 不误拆成两句）；
/// - 合并过短碎片并拆分超长复合句，同时严格保证 `[start, end)` 与原文偏移一致。
class SentenceSplitter {
  const SentenceSplitter._();

  static const int defaultMinFragmentChars = 8;
  static const int defaultMaxSentenceChars = 320;

  static const List<String> _abbreviations = <String>[
    'mr.',
    'mrs.',
    'ms.',
    'dr.',
    'st.',
    'prof.',
    'sr.',
    'jr.',
    'vs.',
    'etc.',
    'e.g.',
    'i.e.',
    'a.m.',
    'p.m.',
    'no.',
    'vol.',
    'ch.',
    'fig.',
    'inc.',
    'ltd.',
  ];

  static const Set<int> _closingPunctuationAbsorb = <int>{
    0x22, 0x27, 0x29, 0x5D, // " ' ) ]
    0x2019, 0x201D, // ’ ”
  };

  static bool _isWs(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0;

  static bool _isAsciiAlpha(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  static bool _isAsciiLower(int c) => c >= 0x61 && c <= 0x7A;

  static bool _isAsciiUpper(int c) => c >= 0x41 && c <= 0x5A;

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  static bool _isAbbreviationAtDot(String text, int dotIdx) {
    final lowerPrefix = text
        .substring(math.max(0, dotIdx - 6), dotIdx + 1)
        .toLowerCase();
    for (final abbr in _abbreviations) {
      if (!lowerPrefix.endsWith(abbr)) continue;
      final startIdx = dotIdx + 1 - abbr.length;
      if (startIdx == 0 || !_isAsciiAlpha(text.codeUnitAt(startIdx - 1))) {
        return true;
      }
    }
    // Single uppercase initial like "J. K. Rowling"
    if (dotIdx >= 1 && _isAsciiUpper(text.codeUnitAt(dotIdx - 1))) {
      final beforeInitial = dotIdx == 1 ? null : text.codeUnitAt(dotIdx - 2);
      if (beforeInitial == null || !_isAsciiAlpha(beforeInitial)) {
        var next = dotIdx + 1;
        while (next < text.length && _isWs(text.codeUnitAt(next))) {
          next++;
        }
        if (next < text.length && _isAsciiUpper(text.codeUnitAt(next))) {
          return true;
        }
      }
    }
    // Dotted acronym like "U.S.A."
    if (dotIdx >= 2 &&
        text.codeUnitAt(dotIdx - 2) == 0x2E &&
        _isAsciiAlpha(text.codeUnitAt(dotIdx - 1))) {
      return true;
    }
    if (dotIdx + 2 < text.length &&
        _isAsciiAlpha(text.codeUnitAt(dotIdx + 1)) &&
        text.codeUnitAt(dotIdx + 2) == 0x2E) {
      return true;
    }
    return false;
  }

  static bool _isEllipsisDot(String text, int dotIdx) {
    if (dotIdx > 0 && text.codeUnitAt(dotIdx - 1) == 0x2E) return true;
    if (dotIdx + 1 < text.length && text.codeUnitAt(dotIdx + 1) == 0x2E) {
      return true;
    }
    var right = dotIdx + 1;
    while (right < text.length && _isWs(text.codeUnitAt(right))) {
      right++;
    }
    if (right < text.length && text.codeUnitAt(right) == 0x2E) return true;

    var left = dotIdx - 1;
    while (left >= 0 && _isWs(text.codeUnitAt(left))) {
      left--;
    }
    if (left >= 0 && text.codeUnitAt(left) == 0x2E) {
      if (right < text.length && _isAsciiLower(text.codeUnitAt(right))) {
        return true;
      }
    }
    return false;
  }

  static List<SentenceSlice> split(
    String text, {
    int minFragmentChars = defaultMinFragmentChars,
    int maxSentenceChars = defaultMaxSentenceChars,
  }) {
    if (text.trim().isEmpty) return const <SentenceSlice>[];
    final n = text.length;
    final rawSpans = <({int start, int end})>[];
    var start = 0;

    void addTrimmedSpan(int rawStart, int rawEnd) {
      var s = rawStart;
      var e = rawEnd;
      while (s < e && _isWs(text.codeUnitAt(s))) {
        s++;
      }
      while (e > s && _isWs(text.codeUnitAt(e - 1))) {
        e--;
      }
      if (e > s) rawSpans.add((start: s, end: e));
    }

    var i = 0;
    while (i < n) {
      final code = text.codeUnitAt(i);
      var isTerminator = false;
      if (code == 0x21 || code == 0x3F || code == 0x2026) {
        isTerminator = true;
      } else if (code == 0x2E) {
        final isDecimal = i > 0 &&
            i + 1 < n &&
            _isDigit(text.codeUnitAt(i - 1)) &&
            _isDigit(text.codeUnitAt(i + 1));
        if (!isDecimal &&
            !_isAbbreviationAtDot(text, i) &&
            !_isEllipsisDot(text, i)) {
          isTerminator = true;
        }
      }

      if (!isTerminator) {
        i++;
        continue;
      }

      while (i + 1 < n) {
        final next = text.codeUnitAt(i + 1);
        if (next == 0x21 || next == 0x3F || next == 0x2E || next == 0x2026) {
          i++;
        } else {
          break;
        }
      }

      var absorbedClosingQuote = false;
      while (i + 1 < n &&
          _closingPunctuationAbsorb.contains(text.codeUnitAt(i + 1))) {
        final c = text.codeUnitAt(i + 1);
        if (c == 0x22 || c == 0x201D || c == 0x27 || c == 0x2019) {
          absorbedClosingQuote = true;
        }
        i++;
      }

      final atEnd = i + 1 >= n;
      final nextIsBreak = atEnd ||
          _isWs(text.codeUnitAt(i + 1)) ||
          text.codeUnitAt(i + 1) == 0x201C ||
          text.codeUnitAt(i + 1) == 0x22;
      if (nextIsBreak) {
        var nextNonWs = i + 1;
        while (nextNonWs < n && _isWs(text.codeUnitAt(nextNonWs))) {
          nextNonWs++;
        }
        // Keep dialogue attribution ("Wait!" she cried.) attached as one sentence.
        final lowercaseAttribution = absorbedClosingQuote &&
            nextNonWs < n &&
            _isAsciiLower(text.codeUnitAt(nextNonWs));
        if (!lowercaseAttribution) {
          addTrimmedSpan(start, i + 1);
          start = i + 1;
        }
      }
      i++;
    }

    if (start < n) {
      addTrimmedSpan(start, n);
    }
    if (rawSpans.isEmpty) return const <SentenceSlice>[];

    // Step 1: merge tiny fragments cleanly within maxSentenceChars budget.
    final merged = List<({int start, int end})>.of(rawSpans);
    if (minFragmentChars > 0) {
      var idx = 0;
      while (idx < merged.length && merged.length > 1) {
        final cur = merged[idx];
        final len = cur.end - cur.start;
        if (len >= minFragmentChars) {
          idx++;
          continue;
        }
        if (idx > 0 && merged[idx].end - merged[idx - 1].start <= maxSentenceChars) {
          merged[idx - 1] = (start: merged[idx - 1].start, end: cur.end);
          merged.removeAt(idx);
          continue;
        }
        if (idx + 1 < merged.length &&
            merged[idx + 1].end - cur.start <= maxSentenceChars) {
          merged[idx + 1] = (start: cur.start, end: merged[idx + 1].end);
          merged.removeAt(idx);
          continue;
        }
        idx++;
      }
    }

    // Step 2: split oversized compound sentences near midpoint.
    final finalSpans = <({int start, int end})>[];
    void emitWithLengthLimit(int s, int e) {
      if (e - s <= maxSentenceChars) {
        addTrimmedFrom(s, e, finalSpans, text);
        return;
      }
      final splitAt = _findCompoundSplitPoint(
        text,
        s,
        e,
        minSideChars: math.max(minFragmentChars, 24),
        hardWhitespaceFallback: (e - s) > (maxSentenceChars * 1.5).round(),
      );
      if (splitAt == null || splitAt <= s || splitAt >= e) {
        addTrimmedFrom(s, e, finalSpans, text);
        return;
      }
      emitWithLengthLimit(s, splitAt);
      emitWithLengthLimit(splitAt, e);
    }

    for (final span in merged) {
      emitWithLengthLimit(span.start, span.end);
    }

    return List<SentenceSlice>.unmodifiable([
      for (final s in finalSpans)
        SentenceSlice(
          start: s.start,
          end: s.end,
          text: text.substring(s.start, s.end),
        ),
    ]);
  }

  static void addTrimmedFrom(
    int rawStart,
    int rawEnd,
    List<({int start, int end})> out,
    String text,
  ) {
    var s = rawStart;
    var e = rawEnd;
    while (s < e && _isWs(text.codeUnitAt(s))) {
      s++;
    }
    while (e > s && _isWs(text.codeUnitAt(e - 1))) {
      e--;
    }
    if (e > s) out.add((start: s, end: e));
  }

  static int? _findCompoundSplitPoint(
    String text,
    int s,
    int e, {
    required int minSideChars,
    required bool hardWhitespaceFallback,
  }) {
    final lo = s + minSideChars;
    final hi = e - minSideChars;
    if (lo >= hi) return null;
    final mid = (s + e) / 2.0;

    int? bestStrong;
    double bestStrongDist = double.infinity;
    int? bestComma;
    double bestCommaDist = double.infinity;
    int? bestWs;
    double bestWsDist = double.infinity;

    for (var i = lo; i < hi; i++) {
      final code = text.codeUnitAt(i);
      if (code == 0x3B || code == 0x2014 || code == 0x3A) {
        // ; — :
        final splitIdx = i + 1;
        final d = (splitIdx - mid).abs();
        if (d < bestStrongDist) {
          bestStrongDist = d;
          bestStrong = splitIdx;
        }
      } else if (code == 0x2C &&
          i + 1 < e &&
          _isWs(text.codeUnitAt(i + 1))) {
        final splitIdx = i + 1;
        final d = (splitIdx - mid).abs();
        if (d < bestCommaDist) {
          bestCommaDist = d;
          bestComma = splitIdx;
        }
      } else if (hardWhitespaceFallback && _isWs(code)) {
        final d = (i - mid).abs();
        if (d < bestWsDist) {
          bestWsDist = d;
          bestWs = i;
        }
      }
    }

    return bestStrong ?? bestComma ?? bestWs;
  }
}
