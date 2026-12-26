import 'dart:math' as math;

import 'inline_format_tags.dart';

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

/// 英文分句器（P2.6 / P2.9 / P3.2 / P3.6-A）：
/// - 正确豁免缩写（`Mr.`/`Dr.`/`i.e.`/`U.S.A.`/单字母首字母缩写）、小数与省略号；
/// - 保护段内成对双引号（`“...”` 与 `"..."`），避免引号内多句拆散导致译文引号错位；
/// - 保护省略号/逗号后紧接引号或小写归属语（如 `“Who...,she began to ask…”`）不被误拆；
/// - 支持 `fixedTermOccurrences` 去重安全术语上限（默认 `6` 条/块，含 `译法建议` 不计入阻断）；
/// - 支持 `styleSpans` 动态检测每句斜体/粗体极性，避免反相句与普通句强行混并；
/// - `balanced`/`longChunk` 使用统一单阶段 DP：联合优化贴近目标块大小（允许在 `maxSentenceChars`
///   内弹性合并）、术语负载均衡及中文有歧义代词边界软惩罚（仅检测 `it`/`they`/`them` 等，
///   忽略中文无歧义的 `he`/`she`）；
/// - 严格保证 `[start, end)` 与原文偏移一致。
class SentenceSplitter {
  const SentenceSplitter._();

  static const int defaultMinFragmentChars = 8;
  static const int defaultMaxSentenceChars = 320;
  static const int defaultProtectedPairMaxChars = 480;
  static const int defaultSafeTermsPerChunk = 6;
  static const double _leadingPronounCutPenalty = 12000.0;
  static const double _interiorPronounCutPenalty = 4500.0;
  static const double _termBalanceWeight = 250.0;
  static const double _overshootWeight = 2.0;

  /// Returns the effective safe fixed-term count per merged chunk, bounded by
  /// both [defaultSafeTermsPerChunk] and the user's [maxTermsPerSentence].
  static int effectiveSafeTermLimit(int maxTermsPerSentence) =>
      math.min(defaultSafeTermsPerChunk, math.max(1, maxTermsPerSentence));

  /// Splits [text] into individual fine-grained sentences without merging,
  /// intended for strict N-sentence sliding context counting.
  static List<SentenceSlice> splitFineSentences(String text) {
    if (text.trim().isEmpty) return const <SentenceSlice>[];
    return split(
      text,
      mergeMode: SentenceMergeMode.fine,
      minFragmentChars: 0,
    );
  }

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

  static const Set<int> _openingQuotesAndBrackets = <int>{
    0x22, 0x27, 0x28, 0x5B, // " ' ( [
    0x2018, 0x201C, // ‘ “
  };

  /// Third-person / demonstrative / indefinite pronouns that are ambiguous in
  /// Chinese translation (e.g. `it`/`they`/`them` -> 他/她/它/他们/她们/它们).
  /// Unambiguous gendered pronouns (`he`/`she`/`him`/`her`/`his`/`hers`) and
  /// 1st/2nd person pronouns are intentionally excluded.
  static const Set<String> _ambiguousTranslationPronouns = <String>{
    'they',
    'them',
    'their',
    'theirs',
    'themselves',
    'it',
    'its',
    'itself',
    'this',
    'that',
    'these',
    'those',
    'other',
    'others',
    'another',
    'each',
    'both',
    'either',
    'neither',
    'one',
    'ones',
  };

  static bool _isWs(int c) =>
      c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0;

  static bool _isAsciiAlpha(int c) =>
      (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

  static bool _isAsciiLower(int c) => c >= 0x61 && c <= 0x7A;

  static bool _isAsciiUpper(int c) => c >= 0x41 && c <= 0x5A;

  static bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

  /// Returns true if `[start, end)` overlaps any span in [fixedTermSpans].
  static bool spanHasFixedTerm(
    int start,
    int end,
    List<({int start, int end})> fixedTermSpans,
  ) {
    if (fixedTermSpans.isEmpty || end <= start) return false;
    for (final span in fixedTermSpans) {
      if (span.end > start && span.start < end) {
        return true;
      }
    }
    return false;
  }

  static double _pronounCutPenalty(
    String text,
    int spanStart,
    int spanEnd,
  ) {
    var i = spanStart;
    while (i < spanEnd) {
      final code = text.codeUnitAt(i);
      if (_isWs(code) || _openingQuotesAndBrackets.contains(code)) {
        i++;
        continue;
      }
      break;
    }

    String? firstWord;
    String? secondWord;
    var hasInteriorAmbiguous = false;

    while (i < spanEnd) {
      while (i < spanEnd && !_isAsciiAlpha(text.codeUnitAt(i))) {
        i++;
      }
      if (i >= spanEnd) break;
      final wordStart = i;
      while (i < spanEnd && _isAsciiAlpha(text.codeUnitAt(i))) {
        i++;
      }
      final word = text.substring(wordStart, i).toLowerCase();
      if (firstWord == null) {
        firstWord = word;
        if (_ambiguousTranslationPronouns.contains(word)) {
          return _leadingPronounCutPenalty;
        }
      } else {
        secondWord ??= word;
        if (firstWord == 'the' &&
            secondWord == word &&
            (word == 'other' ||
                word == 'others' ||
                word == 'one' ||
                word == 'ones')) {
          return _leadingPronounCutPenalty;
        }
        if (_ambiguousTranslationPronouns.contains(word)) {
          hasInteriorAmbiguous = true;
        }
      }
    }

    return hasInteriorAmbiguous ? _interiorPronounCutPenalty : 0.0;
  }

  static Set<String> _termIdsForSpan(
    int start,
    int end,
    List<({int start, int end, String termId})> occurrences,
  ) {
    if (occurrences.isEmpty || end <= start) return const <String>{};
    Set<String>? ids;
    for (final occ in occurrences) {
      if (occ.end > start && occ.start < end) {
        (ids ??= <String>{}).add(occ.termId);
      }
    }
    return ids ?? const <String>{};
  }

  static int _mergedDistinctTermCount(Set<String> a, Set<String> b) {
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var count = a.length;
    for (final id in b) {
      if (!a.contains(id)) count++;
    }
    return count;
  }

  /// 收集文本中成对双引号范围 `[start, end]`（闭区间）。
  /// 跨段未闭合的段首单引号不会进表，以免整段被错误锁死无法分句；
  /// 若段首存在未闭合的 `“` 而后续仍有完整配对 `“...”`，仍会识别后续配对。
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
          if (maxProtectLen == null || i - openIdx + 1 <= maxProtectLen) {
            spans.add((start: openIdx, end: i));
          }
        }
      } else if (code == 0x22) {
        asciiIndices.add(i);
      }
    }

    // Keep outermost complete spans when inner matched pairs exist inside an
    // unclosed outer quote.
    if (spans.length > 1) {
      spans.sort((a, b) {
        final sDiff = a.start.compareTo(b.start);
        return sDiff != 0 ? sDiff : b.end.compareTo(a.end);
      });
      final outerOnly = <({int start, int end})>[];
      var maxEnd = -1;
      for (final s in spans) {
        if (s.start > maxEnd) {
          outerOnly.add(s);
          maxEnd = s.end;
        }
      }
      spans
        ..clear()
        ..addAll(outerOnly);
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

  static bool _isContinuationAfterEllipsis(String text, int endAfterQuotes) {
    var next = endAfterQuotes;
    while (next < text.length && _isWs(text.codeUnitAt(next))) {
      next++;
    }
    if (next >= text.length) return false;
    final code = text.codeUnitAt(next);
    // e.g. `“Who…,” she began` or `“Who...,she began` or `Wait… and then`
    if (code == 0x2C) return true; // ,
    if (_isAsciiLower(code)) return true;
    return false;
  }

  static bool _isClosingQuoteFollowedByLowercase(
    String text,
    int startIdx,
    int endIdx,
  ) {
    var i = startIdx;
    while (i < endIdx && _isWs(text.codeUnitAt(i))) {
      i++;
    }
    if (i >= endIdx) return false;
    var sawClose = false;
    while (i < endIdx && _closingPunctuationAbsorb.contains(text.codeUnitAt(i))) {
      sawClose = true;
      i++;
    }
    if (!sawClose) return false;
    while (i < endIdx && _isWs(text.codeUnitAt(i))) {
      i++;
    }
    return i < endIdx && _isAsciiLower(text.codeUnitAt(i));
  }

  static bool _regimesConflict(
    ({InlineStyleRegime italic, InlineStyleRegime bold}) a,
    ({InlineStyleRegime italic, InlineStyleRegime bold}) b,
  ) {
    final italicConflict =
        (a.italic == InlineStyleRegime.inverted &&
            b.italic == InlineStyleRegime.normal) ||
        (a.italic == InlineStyleRegime.normal &&
            b.italic == InlineStyleRegime.inverted);
    final boldConflict =
        (a.bold == InlineStyleRegime.inverted &&
            b.bold == InlineStyleRegime.normal) ||
        (a.bold == InlineStyleRegime.normal &&
            b.bold == InlineStyleRegime.inverted);
    return italicConflict || boldConflict;
  }

  /// Unified single-stage DP partition of a contiguous style-compatible run:
  /// minimizes total cost combining:
  /// - closeness to [targetMergeChars] (allows elastic overshoot up to
  ///   [maxMergeChars] at higher penalty to avoid pronoun cuts / short tails);
  /// - deduplicated fixed-term load balance (hard-capped at [maxTermsPerChunk]
  ///   when `> 0`);
  /// - tiered Chinese-ambiguous pronoun boundary penalties (leading > interior
  ///   > none; excludes unambiguous `he`/`she`).
  static List<({int start, int end})> _partitionRunBalanced(
    String text,
    List<({int start, int end})> run, {
    required List<Set<String>> sentenceTermIds,
    required int targetMergeChars,
    required int maxMergeChars,
    required int maxTermsPerChunk,
  }) {
    final m = run.length;
    if (m <= 1) return run;

    final effectiveMax = math.max(targetMergeChars, maxMergeChars);
    final scale = 180.0 / math.max(60, targetMergeChars);
    final cutPenalty = List<double>.generate(
      m,
      (idx) => idx > 0 ? _pronounCutPenalty(text, run[idx].start, run[idx].end) : 0.0,
      growable: false,
    );

    final nextIdx = List<int>.filled(m, m);
    final dpCost = List<double>.filled(m + 1, 0.0);
    final dpGroups = List<int>.filled(m + 1, 0);
    final dpMaxLen = List<int>.filled(m + 1, 0);

    for (var i = m - 1; i >= 0; i--) {
      var found = false;
      var chosenJ = i;
      var chosenCost = double.infinity;
      var chosenGroups = m;
      var chosenMaxLen = 0;
      final groupTerms = <String>{};

      for (var j = i; j < m; j++) {
        groupTerms.addAll(sentenceTermIds[j]);
        final groupLen = run[j].end - run[i].start;
        if (j > i) {
          if (groupLen > effectiveMax) break;
          if (maxTermsPerChunk > 0 && groupTerms.length > maxTermsPerChunk) {
            break;
          }
        }

        final scaledDelta = (groupLen - targetMergeChars) * scale;
        final lenCost = groupLen <= targetMergeChars
            ? scaledDelta * scaledDelta
            : _overshootWeight * scaledDelta * scaledDelta;
        final termCount = groupTerms.length;
        final termCost = _termBalanceWeight * termCount * termCount;
        final boundaryPenalty = (j + 1 < m) ? cutPenalty[j + 1] : 0.0;

        final candCost = lenCost + termCost + boundaryPenalty + dpCost[j + 1];
        final candGroups = 1 + dpGroups[j + 1];
        final candMaxLen = groupLen > dpMaxLen[j + 1] ? groupLen : dpMaxLen[j + 1];

        final better = !found ||
            candCost < chosenCost - 1e-6 ||
            ((candCost - chosenCost).abs() <= 1e-6 &&
                (candGroups < chosenGroups ||
                    (candGroups == chosenGroups && candMaxLen < chosenMaxLen)));
        if (better) {
          found = true;
          chosenJ = j;
          chosenCost = candCost;
          chosenGroups = candGroups;
          chosenMaxLen = candMaxLen;
        }
      }

      nextIdx[i] = chosenJ + 1;
      dpCost[i] = chosenCost;
      dpGroups[i] = chosenGroups;
      dpMaxLen[i] = chosenMaxLen;
    }

    final result = <({int start, int end})>[];
    var cursor = 0;
    while (cursor < m) {
      final endIdx = nextIdx[cursor];
      result.add((start: run[cursor].start, end: run[endIdx - 1].end));
      cursor = endIdx;
    }
    return result;
  }

  static List<SentenceSlice> split(
    String text, {
    SentenceMergeMode mergeMode = SentenceMergeMode.balanced,
    int? minFragmentChars,
    int? targetMergeChars,
    int? maxSentenceChars,
    List<({int start, int end})> fixedTermSpans = const <({int start, int end})>[],
    List<({int start, int end, String termId})> fixedTermOccurrences =
        const <({int start, int end, String termId})>[],
    int? maxTermsPerChunk,
    List<({int start, int end, bool italic, bool bold})> styleSpans =
        const <({int start, int end, bool italic, bool bold})>[],
  }) {
    if (text.trim().isEmpty) return const <SentenceSlice>[];
    final effectiveMin = minFragmentChars ?? defaultMinFragmentChars;
    final effectiveTarget = targetMergeChars ?? mergeMode.targetMergeChars;
    final effectiveMax = maxSentenceChars ?? mergeMode.maxSentenceChars;
    final effectiveTermLimit = maxTermsPerChunk ?? defaultSafeTermsPerChunk;
    final effectiveOccurrences = fixedTermOccurrences.isNotEmpty
        ? fixedTermOccurrences
        : (fixedTermSpans.isEmpty
            ? const <({int start, int end, String termId})>[]
            : <({int start, int end, String termId})>[
                for (var k = 0; k < fixedTermSpans.length; k++)
                  (
                    start: fixedTermSpans[k].start,
                    end: fixedTermSpans[k].end,
                    termId: 'span_$k',
                  ),
              ]);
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
      var termIsEllipsis = false;
      if (code == 0x21 || code == 0x3F) {
        isTerminator = true;
      } else if (code == 0x2026) {
        isTerminator = true;
        termIsEllipsis = true;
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
          if (next == 0x2026) termIsEllipsis = true;
          i++;
        } else {
          break;
        }
      }

      // Check if an ASCII ellipsis `...` was absorbed right before closing quotes.
      if (!termIsEllipsis &&
          i >= 2 &&
          text.codeUnitAt(i) == 0x2E &&
          text.codeUnitAt(i - 1) == 0x2E &&
          text.codeUnitAt(i - 2) == 0x2E) {
        termIsEllipsis = true;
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

      // Even outside a matched quote pair (e.g. unclosed or overlong quote),
      // never break at ellipsis followed by comma or lowercase continuation.
      if (termIsEllipsis && _isContinuationAfterEllipsis(text, i + 1)) {
        i++;
        continue;
      }

      // Check if immediately followed by comma (e.g. `“Who...,she began` or `“Wait!,” she asked`).
      var nextNonWs = i + 1;
      while (nextNonWs < n && _isWs(text.codeUnitAt(nextNonWs))) {
        nextNonWs++;
      }
      if (nextNonWs < n && text.codeUnitAt(nextNonWs) == 0x2C) {
        i++;
        continue;
      }

      final atEnd = i + 1 >= n;
      final nextIsBreak = atEnd ||
          _isWs(text.codeUnitAt(i + 1)) ||
          text.codeUnitAt(i + 1) == 0x201C ||
          text.codeUnitAt(i + 1) == 0x22;
      if (nextIsBreak) {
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

    // Step 1: merge tiny fragments (< effectiveMin) cleanly within effectiveMax
    // and deduplicated safe fixed-term limit, avoiding conflicting inverted vs
    // normal inline style regimes.
    ({InlineStyleRegime italic, InlineStyleRegime bold}) regimeFor(
      ({int start, int end}) span,
    ) =>
        styleSpans.isEmpty
            ? (
                italic: InlineStyleRegime.normal,
                bold: InlineStyleRegime.normal,
              )
            : detectSentenceStyleRegimes(
                text: text,
                sliceStart: span.start,
                sliceEnd: span.end,
                styleSpans: styleSpans,
              );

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
        final curTerms = _termIdsForSpan(cur.start, cur.end, effectiveOccurrences);
        final curRegime = regimeFor(cur);
        final canPrev = idx > 0 &&
            cur.end - merged[idx - 1].start <= effectiveMax &&
            (effectiveTermLimit <= 0 ||
                _mergedDistinctTermCount(
                      curTerms,
                      _termIdsForSpan(
                        merged[idx - 1].start,
                        merged[idx - 1].end,
                        effectiveOccurrences,
                      ),
                    ) <=
                    effectiveTermLimit) &&
            !_regimesConflict(curRegime, regimeFor(merged[idx - 1]));
        final canNext = idx + 1 < merged.length &&
            merged[idx + 1].end - cur.start <= effectiveMax &&
            (effectiveTermLimit <= 0 ||
                _mergedDistinctTermCount(
                      curTerms,
                      _termIdsForSpan(
                        merged[idx + 1].start,
                        merged[idx + 1].end,
                        effectiveOccurrences,
                      ),
                    ) <=
                    effectiveTermLimit) &&
            !_regimesConflict(curRegime, regimeFor(merged[idx + 1]));

        if (canPrev) {
          merged[idx - 1] = (start: merged[idx - 1].start, end: cur.end);
          merged.removeAt(idx);
          continue;
        }
        if (canNext) {
          merged[idx + 1] = (start: cur.start, end: merged[idx + 1].end);
          merged.removeAt(idx);
          continue;
        }
        idx++;
      }
    }

    // Step 1b: partition into maximal contiguous runs with compatible style
    // regimes (inverted never mixes with normal on the same channel), then
    // apply unified single-stage DP balancing target length, deduplicated term
    // load, and Chinese-ambiguous pronoun boundary penalties.
    List<({int start, int end})> grouped;
    if ((mergeMode == SentenceMergeMode.balanced ||
            mergeMode == SentenceMergeMode.longChunk) &&
        merged.length > 1) {
      grouped = <({int start, int end})>[];
      var runStart = 0;
      while (runStart < merged.length) {
        final firstRegime = regimeFor(merged[runStart]);
        var hasNormalItalic = firstRegime.italic == InlineStyleRegime.normal;
        var hasInvertedItalic = firstRegime.italic == InlineStyleRegime.inverted;
        var hasNormalBold = firstRegime.bold == InlineStyleRegime.normal;
        var hasInvertedBold = firstRegime.bold == InlineStyleRegime.inverted;
        var runEnd = runStart + 1;
        while (runEnd < merged.length) {
          final nextRegime = regimeFor(merged[runEnd]);
          final nextNormalIt = nextRegime.italic == InlineStyleRegime.normal;
          final nextInvIt = nextRegime.italic == InlineStyleRegime.inverted;
          final nextNormalBd = nextRegime.bold == InlineStyleRegime.normal;
          final nextInvBd = nextRegime.bold == InlineStyleRegime.inverted;
          if ((hasNormalItalic && nextInvIt) ||
              (hasInvertedItalic && nextNormalIt) ||
              (hasNormalBold && nextInvBd) ||
              (hasInvertedBold && nextNormalBd)) {
            break;
          }
          hasNormalItalic = hasNormalItalic || nextNormalIt;
          hasInvertedItalic = hasInvertedItalic || nextInvIt;
          hasNormalBold = hasNormalBold || nextNormalBd;
          hasInvertedBold = hasInvertedBold || nextInvBd;
          runEnd++;
        }
        final runSlice = merged.sublist(runStart, runEnd);
        final sentenceTermIds = [
          for (final s in runSlice)
            _termIdsForSpan(s.start, s.end, effectiveOccurrences),
        ];
        grouped.addAll(
          _partitionRunBalanced(
            text,
            runSlice,
            sentenceTermIds: sentenceTermIds,
            targetMergeChars: effectiveTarget,
            maxMergeChars: effectiveMax,
            maxTermsPerChunk: effectiveTermLimit,
          ),
        );
        runStart = runEnd;
      }
    } else {
      grouped = merged;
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

    for (final span in grouped) {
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
        if (_isClosingQuoteFollowedByLowercase(text, splitIdx, e)) continue;
        final d = (splitIdx - mid).abs();
        if (d < bestStrongDist) {
          bestStrongDist = d;
          bestStrong = splitIdx;
        }
      } else if (code == 0x2C &&
          i + 1 < e &&
          _isWs(text.codeUnitAt(i + 1))) {
        final splitIdx = i + 1;
        // Skip commas right before a closing quote + lowercase attribution.
        if (_isClosingQuoteFollowedByLowercase(text, splitIdx, e)) continue;
        final d = (splitIdx - mid).abs();
        if (d < bestCommaDist) {
          bestCommaDist = d;
          bestComma = splitIdx;
        }
      } else if (hardWhitespaceFallback && _isWs(code)) {
        if (_isClosingQuoteFollowedByLowercase(text, i, e)) continue;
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
