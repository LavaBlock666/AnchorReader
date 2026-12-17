import 'dart:math' as math;

enum SentenceMergeMode {
  fine('fine', '细粒度逐句', minMergeChars: 8, targetMergeChars: 8, maxSentenceChars: 320),
  balanced('balanced', '均衡合并', minMergeChars: 60, targetMergeChars: 180, maxSentenceChars: 320),
  longChunk('long_chunk', '长块合并', minMergeChars: 120, targetMergeChars: 280, maxSentenceChars: 360);

  const SentenceMergeMode(
    this.id,
    this.label, {
    required this.minMergeChars,
    required this.targetMergeChars,
    required this.maxSentenceChars,
  });

  final String id;
  final String label;
  final int minMergeChars;
  final int targetMergeChars;
  final int maxSentenceChars;

  static SentenceMergeMode fromId(String? raw) {
    for (final mode in values) {
      if (mode.id == raw) return mode;
    }
    return SentenceMergeMode.balanced;
  }
}

enum QuoteContinuationPosition {
  none,
  opensUnclosed,
  middleInside,
  closesOpened,
}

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

/// 英文分句器（P2.6 / P2.9）：
/// - 正确豁免缩写（`Mr.`/`Dr.`/`i.e.`/`U.S.A.`/单字母首字母缩写）、小数与省略号；
/// - 保护段内成对双引号（`“...”` 与 `"..."`），避免引号内多句拆散导致译文引号错位；
/// - 识别对话引号后的小写归属语（如 `“Wait!” she cried.` 不误拆成两句）；
/// - 支持 3 档短句合并力度并拆分超长复合句，同时严格保证 `[start, end)` 与原文偏移一致。
class SentenceSplitter {
  const SentenceSplitter._();

  static const int defaultMinFragmentChars = 8;
  static const int defaultMaxSentenceChars = 320;
  static const int defaultProtectedPairMaxChars = 480;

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

  /// 收集文本中成对双引号范围 `[start, end]`（闭区间）。
  /// 跨段未闭合的段首单引号不会进表，以免整段被错误锁死无法分句。
  static List<({int start, int end})> _findMatchedDoubleQuoteSpans(
    String text, {
    int? maxProtectLen,
  }) {
    final spans = <({int start, int end})>[];
    final curlyStack = <int>[];
    final asciiIndices = <int>[];

    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      if (code == 0x201C) {
        curlyStack.add(i);
      } else if (code == 0x201D) {
        if (curlyStack.isNotEmpty) {
          final openIdx = curlyStack.removeLast();
          if (curlyStack.isEmpty &&
              (maxProtectLen == null || i - openIdx + 1 <= maxProtectLen)) {
            spans.add((start: openIdx, end: i));
          }
        }
      } else if (code == 0x22) {
        asciiIndices.add(i);
      }
    }

    if (asciiIndices.length >= 2) {
      var pairStart = 0;
      if (asciiIndices.length.isOdd) {
        var nonWsBeforeFirst = 0;
        for (var j = 0; j < asciiIndices.first; j++) {
          if (!_isWs(text.codeUnitAt(j))) nonWsBeforeFirst++;
        }
        pairStart = nonWsBeforeFirst == 0 ? 1 : 0;
      }
      for (var k = pairStart; k + 1 < asciiIndices.length; k += 2) {
        final s = asciiIndices[k];
        final e = asciiIndices[k + 1];
        if (maxProtectLen == null || e - s + 1 <= maxProtectLen) {
          spans.add((start: s, end: e));
        }
      }
    }

    if (spans.length > 1) {
      spans.sort((a, b) => a.start.compareTo(b.start));
    }
    return spans;
  }

  /// 收集文本中长度不超过 [maxProtectLen] 的成对双引号、圆/方括号及安全破折号夹注。
  static List<({int start, int end})> _findProtectedPairedSpans(
    String text, {
    required int maxProtectLen,
  }) {
    final spans = <({int start, int end})>[
      ..._findMatchedDoubleQuoteSpans(text, maxProtectLen: maxProtectLen),
    ];

    void collectBracketPairs(int openCode, int closeCode) {
      final stack = <int>[];
      for (var i = 0; i < text.length; i++) {
        final code = text.codeUnitAt(i);
        if (code == openCode) {
          stack.add(i);
        } else if (code == closeCode && stack.isNotEmpty) {
          final openIdx = stack.removeLast();
          if (stack.isEmpty && i - openIdx + 1 <= maxProtectLen) {
            spans.add((start: openIdx, end: i));
          }
        }
      }
    }

    collectBracketPairs(0x28, 0x29); // (...)
    collectBracketPairs(0x5B, 0x5D); // [...]

    // Em-dash aside (`—...—`): only pair consecutive em-dashes at the same
    // curly-quote depth when paired evenly and not interrupting before quote end.
    final dashCandidates = <({int idx, int quoteDepth})>[];
    var qDepth = 0;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      if (code == 0x201C) {
        qDepth++;
      } else if (code == 0x201D && qDepth > 0) {
        qDepth--;
      } else if (code == 0x2014) {
        var nextNonWs = i + 1;
        while (nextNonWs < text.length && _isWs(text.codeUnitAt(nextNonWs))) {
          nextNonWs++;
        }
        final isInterruptEnd = nextNonWs >= text.length ||
            text.codeUnitAt(nextNonWs) == 0x201D ||
            text.codeUnitAt(nextNonWs) == 0x22;
        if (!isInterruptEnd) {
          dashCandidates.add((idx: i, quoteDepth: qDepth));
        }
      }
    }
    var d = 0;
    while (d + 1 < dashCandidates.length) {
      final a = dashCandidates[d];
      final b = dashCandidates[d + 1];
      if (a.quoteDepth == b.quoteDepth &&
          b.idx - a.idx + 1 <= maxProtectLen) {
        spans.add((start: a.idx, end: b.idx));
        d += 2;
      } else {
        d++;
      }
    }

    if (spans.length > 1) {
      spans.sort((a, b) => a.start.compareTo(b.start));
    }
    return spans;
  }

  /// 判断分句切片在原段成对双引号中的续接位置，用于超长引号内部拆句后的上下文与引号防错位校验。
  static QuoteContinuationPosition classifyQuotePosition(
    String fullParagraph,
    int sliceStart,
    int sliceEnd,
  ) {
    if (sliceEnd <= sliceStart) return QuoteContinuationPosition.none;
    final quoteSpans = _findMatchedDoubleQuoteSpans(fullParagraph);
    for (final q in quoteSpans) {
      // 完整包含该引号 -> 无需续接特殊处理
      if (sliceStart <= q.start && sliceEnd >= q.end + 1) {
        continue;
      }
      // 切片与该引号内部交叠
      final overlaps = sliceEnd > q.start && sliceStart <= q.end;
      if (!overlaps) continue;
      final containsOpen = sliceStart <= q.start && sliceEnd > q.start;
      final containsClose = sliceStart <= q.end && sliceEnd >= q.end + 1;
      if (containsOpen && !containsClose) {
        return QuoteContinuationPosition.opensUnclosed;
      }
      if (!containsOpen && containsClose) {
        return QuoteContinuationPosition.closesOpened;
      }
      if (!containsOpen && !containsClose) {
        return QuoteContinuationPosition.middleInside;
      }
    }
    return QuoteContinuationPosition.none;
  }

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
    SentenceMergeMode mergeMode = SentenceMergeMode.balanced,
    int? minFragmentChars,
    int? maxSentenceChars,
  }) {
    if (text.trim().isEmpty) return const <SentenceSlice>[];
    final effectiveMin = minFragmentChars ?? defaultMinFragmentChars;
    final effectiveMax = maxSentenceChars ?? mergeMode.maxSentenceChars;
    final protectLimit = math.max(effectiveMax, defaultProtectedPairMaxChars);
    final n = text.length;
    final protectedPairs = _findProtectedPairedSpans(
      text,
      maxProtectLen: protectLimit,
    );
    ({int start, int end})? protectedPairAt(int idx) {
      for (final p in protectedPairs) {
        if (p.start <= idx && idx < p.end) return p;
      }
      return null;
    }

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

      final pairSpan = protectedPairAt(i);

      while (i + 1 < n) {
        final next = text.codeUnitAt(i + 1);
        if (next == 0x21 || next == 0x3F || next == 0x2E || next == 0x2026) {
          i++;
        } else {
          break;
        }
      }

      var absorbedClosingQuote = false;
      var absorbedClosingBracket = false;
      while (i + 1 < n &&
          _closingPunctuationAbsorb.contains(text.codeUnitAt(i + 1))) {
        final c = text.codeUnitAt(i + 1);
        if (c == 0x22 || c == 0x201D || c == 0x27 || c == 0x2019) {
          absorbedClosingQuote = true;
        } else if (c == 0x29 || c == 0x5D) {
          absorbedClosingBracket = true;
        }
        i++;
      }

      // 成对引号/括号/破折号夹注内的多句不拆分，直到真正吸收到闭合符号后再决定是否断句。
      if (pairSpan != null && i < pairSpan.end) {
        i++;
        continue;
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
        // Keep dialogue attribution ("Wait!" she cried.) and mid-sentence
        // parenthetical endings ((Wait!) quietly.) attached as one sentence.
        final lowercaseContinuation =
            (absorbedClosingQuote || absorbedClosingBracket) &&
            nextNonWs < n &&
            _isAsciiLower(text.codeUnitAt(nextNonWs));
        if (!lowercaseContinuation) {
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

    // Step 1: merge tiny fragments (< effectiveMin) cleanly within effectiveMax.
    final merged = List<({int start, int end})>.of(rawSpans);
    if (effectiveMin > 0) {
      var idx = 0;
      while (idx < merged.length && merged.length > 1) {
        final cur = merged[idx];
        final len = cur.end - cur.start;
        if (len >= effectiveMin) {
          idx++;
          continue;
        }
        if (idx > 0 && merged[idx].end - merged[idx - 1].start <= effectiveMax) {
          merged[idx - 1] = (start: merged[idx - 1].start, end: cur.end);
          merged.removeAt(idx);
          continue;
        }
        if (idx + 1 < merged.length &&
            merged[idx + 1].end - cur.start <= effectiveMax) {
          merged[idx + 1] = (start: cur.start, end: merged[idx + 1].end);
          merged.removeAt(idx);
          continue;
        }
        idx++;
      }
    }

    // Step 1b: apply configurable short-sentence merge tier.
    if (mergeMode == SentenceMergeMode.balanced && merged.length > 1) {
      var idx = 0;
      while (idx + 1 < merged.length) {
        final cur = merged[idx];
        final next = merged[idx + 1];
        final curLen = cur.end - cur.start;
        final nextLen = next.end - next.start;
        final combinedLen = next.end - cur.start;
        if ((curLen < mergeMode.minMergeChars ||
                nextLen < mergeMode.minMergeChars) &&
            combinedLen <= mergeMode.targetMergeChars) {
          merged[idx] = (start: cur.start, end: next.end);
          merged.removeAt(idx + 1);
        } else {
          idx++;
        }
      }
    } else if (mergeMode == SentenceMergeMode.longChunk && merged.length > 1) {
      var idx = 0;
      while (idx + 1 < merged.length) {
        final cur = merged[idx];
        final next = merged[idx + 1];
        if (next.end - cur.start <= mergeMode.targetMergeChars) {
          merged[idx] = (start: cur.start, end: next.end);
          merged.removeAt(idx + 1);
        } else {
          idx++;
        }
      }
    }

    // Step 2: split oversized compound sentences near midpoint (without breaking
    // protected paired spans that fit within [protectLimit]).
    bool isWithinProtectedPair(int s, int e) {
      if (e - s > protectLimit) return false;
      for (final p in protectedPairs) {
        if (s <= p.start && e >= p.end + 1 && e - s <= protectLimit + 40) {
          return true;
        }
      }
      return false;
    }

    final finalSpans = <({int start, int end})>[];
    void emitWithLengthLimit(int s, int e) {
      if (e - s <= effectiveMax || isWithinProtectedPair(s, e)) {
        addTrimmedFrom(s, e, finalSpans, text);
        return;
      }
      final splitAt = _findCompoundSplitPoint(
        text,
        s,
        e,
        minSideChars: math.max(effectiveMin, 24),
        hardWhitespaceFallback: (e - s) > (effectiveMax * 1.5).round(),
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
