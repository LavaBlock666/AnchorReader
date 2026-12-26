import 'dart:math' as math;

import '../../glossary/glossary_term.dart';
import '../../glossary/punctuation_normalizer.dart';
import '../../glossary/term_matcher.dart';
import '../../translation/inline_format_tags.dart';
import '../../translation/sentence_splitter.dart';
import '../epub/epub_document.dart';

/// 检测原文块是否整段均带有粗体 / 斜体 / 下划线（不计入章首首字母加粗），用于分页估算与整块判断。
({bool bold, bool italic, bool underline}) detectWholeBlockStyle(
  EpubBlock block,
) {
  final runs = <EpubInline>[
    for (final run in block.inlines)
      if (run.text.trim().isNotEmpty) run,
  ];
  if (runs.isEmpty) {
    return (bold: false, italic: false, underline: false);
  }
  return (
    bold: runs.every((r) => r.bold),
    italic: runs.every((r) => r.italic),
    underline: runs.every((r) => r.underline),
  );
}

class TranslationStyleFlags {
  const TranslationStyleFlags({
    this.bold = false,
    this.italic = false,
    this.underline = false,
  });

  static const none = TranslationStyleFlags();

  final bool bold;
  final bool italic;
  final bool underline;

  bool get isEmpty => !bold && !italic && !underline;

  TranslationStyleFlags merge(TranslationStyleFlags other) =>
      TranslationStyleFlags(
        bold: bold || other.bold,
        italic: italic || other.italic,
        underline: underline || other.underline,
      );

  TranslationStyleFlags intersect(TranslationStyleFlags other) =>
      TranslationStyleFlags(
        bold: bold && other.bold,
        italic: italic && other.italic,
        underline: underline && other.underline,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranslationStyleFlags &&
          other.bold == bold &&
          other.italic == italic &&
          other.underline == underline);

  @override
  int get hashCode => Object.hash(bold, italic, underline);
}

class TranslationFormatSpan {
  const TranslationFormatSpan({
    required this.start,
    required this.end,
    required this.flags,
  });

  final int start;
  final int end;
  final TranslationStyleFlags flags;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranslationFormatSpan &&
          other.start == start &&
          other.end == end &&
          other.flags == flags);

  @override
  int get hashCode => Object.hash(start, end, flags);
}

class TranslationTermMatch {
  const TranslationTermMatch({
    required this.start,
    required this.end,
    required this.term,
  });

  final int start;
  final int end;
  final GlossaryTerm term;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationTermMatch &&
        other.start == start &&
        other.end == end &&
        other.term.id == term.id &&
        other.term.updatedAt == term.updatedAt;
  }

  @override
  int get hashCode => Object.hash(start, end, term.id, term.updatedAt);
}

class TranslationRenderSegment {
  const TranslationRenderSegment({
    required this.start,
    required this.end,
    required this.flags,
    this.term,
  });

  final int start;
  final int end;
  final TranslationStyleFlags flags;
  final GlossaryTerm? term;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TranslationRenderSegment &&
          other.start == start &&
          other.end == end &&
          other.flags == flags &&
          other.term?.id == term?.id &&
          other.term?.updatedAt == term?.updatedAt);

  @override
  int get hashCode => Object.hash(start, end, flags, term?.id, term?.updatedAt);
}

final RegExp _asciiBoundaryWord = RegExp(r"^[A-Za-z0-9_'\-]+$");

List<({int start, int end})> _findCandidateMatchesInRange(
  String text,
  int rangeStart,
  int rangeEnd,
  String candidate, {
  required bool caseSensitive,
}) {
  final trimmed = canonicalizeWordPunctuation(candidate.trim());
  if (trimmed.isEmpty || rangeEnd <= rangeStart) return const [];
  final canonicalText = canonicalizeWordPunctuation(text);
  final slice = canonicalText.substring(rangeStart, rangeEnd);
  final out = <({int start, int end})>[];

  final haystack = caseSensitive ? slice : slice.toLowerCase();
  final needle = caseSensitive ? trimmed : trimmed.toLowerCase();
  final enforceBoundary = _asciiBoundaryWord.hasMatch(trimmed);
  var cursor = 0;
  while (cursor <= haystack.length - needle.length) {
    final idx = haystack.indexOf(needle, cursor);
    if (idx < 0) break;
    final absStart = rangeStart + idx;
    final absEnd = absStart + needle.length;
    if (!enforceBoundary ||
        TermMatcher.hasWordBoundary(canonicalText, absStart, absEnd)) {
      out.add((start: absStart, end: absEnd));
    }
    cursor = idx + needle.length;
  }
  return out;
}

List<({int start, int end})> _findTermOccurrencesInRange(
  String sourceText,
  int rangeStart,
  int rangeEnd,
  GlossaryTerm term,
) {
  final all = <({int start, int end})>[
    ..._findCandidateMatchesInRange(
      sourceText,
      rangeStart,
      rangeEnd,
      term.source,
      caseSensitive: term.caseSensitive,
    ),
    for (final alias in term.resolvedSourceAliases)
      ..._findCandidateMatchesInRange(
        sourceText,
        rangeStart,
        rangeEnd,
        alias,
        caseSensitive: term.caseSensitive,
      ),
  ];
  return all;
}

bool _termAppearsInSource(GlossaryTerm term, String sourceText) =>
    _findTermOccurrencesInRange(sourceText, 0, sourceText.length, term)
        .isNotEmpty;

/// 在 [translationText] 中定位命中 [sourceText]（若非空）的激活术语译名，长词优先且不重叠。
List<TranslationTermMatch> findTranslationTermMatches({
  required String translationText,
  required String sourceText,
  required List<GlossaryTerm> activeTerms,
}) {
  if (translationText.trim().isEmpty || activeTerms.isEmpty) {
    return const <TranslationTermMatch>[];
  }
  final checkSource = sourceText.trim().isNotEmpty;
  final candidates = <GlossaryTerm>[];
  for (final term in activeTerms) {
    if (!term.active || term.isGuidance) continue;
    final target = term.target.trim();
    if (target.isEmpty) continue;
    if (!translationText.contains(target)) continue;
    if (checkSource && !_termAppearsInSource(term, sourceText)) continue;
    candidates.add(term);
  }
  if (candidates.isEmpty) return const <TranslationTermMatch>[];

  candidates.sort((a, b) {
    final lenDiff = b.target.trim().length.compareTo(a.target.trim().length);
    if (lenDiff != 0) return lenDiff;
    return b.priority.compareTo(a.priority);
  });

  final occupied = List<bool>.filled(translationText.length, false);
  final matches = <TranslationTermMatch>[];

  for (final term in candidates) {
    final target = term.target.trim();
    var cursor = 0;
    while (cursor <= translationText.length - target.length) {
      final idx = translationText.indexOf(target, cursor);
      if (idx < 0) break;
      final end = idx + target.length;
      var overlaps = false;
      for (var i = idx; i < end; i++) {
        if (occupied[i]) {
          overlaps = true;
          break;
        }
      }
      if (!overlaps) {
        for (var i = idx; i < end; i++) {
          occupied[i] = true;
        }
        matches.add(TranslationTermMatch(start: idx, end: end, term: term));
      }
      cursor = overlaps ? idx + 1 : end;
    }
  }

  matches.sort((a, b) => a.start.compareTo(b.start));
  return matches;
}

const Set<int> _outerTrimChars = {
  0x20, 0x09, 0x0A, 0x0D, 0xA0, // whitespace
  0x22, 0x27, 0x28, 0x29, 0x5B, 0x5D, // " ' ( ) [ ]
  0x2018, 0x2019, 0x201C, 0x201D, // ‘ ’ “ ”
  0x300C, 0x300D, 0x300E, 0x300F, // 「 」 『 』
  0xFF08, 0xFF09, 0x300A, 0x300B, // （ ） 《 》
  0x2C, 0x3B, 0x3A, 0x2E, 0x21, 0x3F, 0x2026, // , ; : . ! ? …
  0x3002, 0xFF01, 0xFF1F, // 。 ！ ？
};

const Set<int> _closingPunctuationAbsorb = {
  0x22, 0x27, 0x29, 0x5D, // " ' ) ]
  0x2019, 0x201D, // ’ ”
  0x300D, 0x300F, 0xFF09, 0x300B, // 」 』 ） 》
};

bool _isWhitespaceCode(int c) =>
    c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0xA0;

const List<String> _englishAbbreviations = [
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
];

bool _isAbbreviationAtDot(String text, int dotIdx) {
  final lowerPrefix = text
      .substring(math.max(0, dotIdx - 6), dotIdx + 1)
      .toLowerCase();
  for (final abbr in _englishAbbreviations) {
    if (!lowerPrefix.endsWith(abbr)) continue;
    final startIdx = dotIdx + 1 - abbr.length;
    if (startIdx == 0 || !RegExp(r'[A-Za-z]').hasMatch(text[startIdx - 1])) {
      return true;
    }
  }
  return false;
}

bool _isEllipsisDot(String text, int dotIdx) {
  if (dotIdx > 0 && text.codeUnitAt(dotIdx - 1) == 0x2E) return true;
  if (dotIdx + 1 < text.length && text.codeUnitAt(dotIdx + 1) == 0x2E) {
    return true;
  }
  // Spaced ellipsis `. . .` (common in novels like `so . . . angry?`)
  var right = dotIdx + 1;
  while (right < text.length && _isWhitespaceCode(text.codeUnitAt(right))) {
    right++;
  }
  if (right < text.length && text.codeUnitAt(right) == 0x2E) return true;

  var left = dotIdx - 1;
  while (left >= 0 && _isWhitespaceCode(text.codeUnitAt(left))) {
    left--;
  }
  if (left >= 0 && text.codeUnitAt(left) == 0x2E) {
    // End of `. . .`: keep within same sentence if followed by lowercase continuation.
    if (right < text.length && RegExp(r'[a-z]').hasMatch(text[right])) {
      return true;
    }
  }
  return false;
}

List<({int start, int end})> _splitEnglishSentences(String text) {
  final spans = <({int start, int end})>[];
  final n = text.length;
  var start = 0;

  void addTrimmedSpan(int rawStart, int rawEnd) {
    var s = rawStart;
    var e = rawEnd;
    while (s < e && _isWhitespaceCode(text.codeUnitAt(s))) {
      s++;
    }
    while (e > s && _isWhitespaceCode(text.codeUnitAt(e - 1))) {
      e--;
    }
    if (e > s) spans.add((start: s, end: e));
  }

  var i = 0;
  while (i < n) {
    final code = text.codeUnitAt(i);
    var isTerminator = false;
    if (code == 0x21 || code == 0x3F || code == 0x2026) {
      // ! ? …
      isTerminator = true;
    } else if (code == 0x2E) {
      // .
      final isDecimal = i > 0 &&
          i + 1 < n &&
          text.codeUnitAt(i - 1) >= 0x30 &&
          text.codeUnitAt(i - 1) <= 0x39 &&
          text.codeUnitAt(i + 1) >= 0x30 &&
          text.codeUnitAt(i + 1) <= 0x39;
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

    // Consume consecutive terminators (`?!`, `...`, `..`)
    while (i + 1 < n) {
      final next = text.codeUnitAt(i + 1);
      if (next == 0x21 || next == 0x3F || next == 0x2E || next == 0x2026) {
        i++;
      } else {
        break;
      }
    }
    // Absorb trailing closing quotes/brackets
    while (i + 1 < n &&
        _closingPunctuationAbsorb.contains(text.codeUnitAt(i + 1))) {
      i++;
    }
    // Only end sentence when at EOF or followed by whitespace or quote/bracket
    final atEnd = i + 1 >= n;
    final nextIsBreak = atEnd ||
        _isWhitespaceCode(text.codeUnitAt(i + 1)) ||
        text.codeUnitAt(i + 1) == 0x201C ||
        text.codeUnitAt(i + 1) == 0x22;
    if (nextIsBreak) {
      addTrimmedSpan(start, i + 1);
      start = i + 1;
    }
    i++;
  }

  if (start < n) {
    addTrimmedSpan(start, n);
  }
  return spans;
}

List<({int start, int end})> _splitChineseSentences(String text) {
  final spans = <({int start, int end})>[];
  final n = text.length;
  var start = 0;

  void addTrimmedSpan(int rawStart, int rawEnd) {
    var s = rawStart;
    var e = rawEnd;
    while (s < e && _isWhitespaceCode(text.codeUnitAt(s))) {
      s++;
    }
    while (e > s && _isWhitespaceCode(text.codeUnitAt(e - 1))) {
      e--;
    }
    if (e > s) spans.add((start: s, end: e));
  }

  var i = 0;
  while (i < n) {
    final code = text.codeUnitAt(i);
    final isStrongTerminator = code == 0x3002 || // 。
        code == 0xFF01 || // ！
        code == 0xFF1F || // ？
        code == 0x21 || // !
        code == 0x3F; // ?
    final isChineseEllipsis =
        code == 0x2026 && i + 1 < n && text.codeUnitAt(i + 1) == 0x2026;
    if (!isStrongTerminator && !isChineseEllipsis) {
      i++;
      continue;
    }
    while (i + 1 < n) {
      final next = text.codeUnitAt(i + 1);
      if (next == 0x3002 ||
          next == 0xFF01 ||
          next == 0xFF1F ||
          next == 0x21 ||
          next == 0x3F ||
          next == 0x2026) {
        i++;
      } else {
        break;
      }
    }
    while (i + 1 < n &&
        _closingPunctuationAbsorb.contains(text.codeUnitAt(i + 1))) {
      i++;
    }
    addTrimmedSpan(start, i + 1);
    start = i + 1;
    i++;
  }

  if (start < n) {
    addTrimmedSpan(start, n);
  }
  return spans;
}

List<({int start, int end})> _splitClauses(
  String text,
  int rangeStart,
  int rangeEnd, {
  required bool chinese,
}) {
  final out = <({int start, int end})>[];
  var start = rangeStart;

  void addTrimmed(int rawStart, int rawEnd) {
    var s = rawStart;
    var e = rawEnd;
    while (s < e && _isWhitespaceCode(text.codeUnitAt(s))) {
      s++;
    }
    while (e > s && _isWhitespaceCode(text.codeUnitAt(e - 1))) {
      e--;
    }
    if (e > s) out.add((start: s, end: e));
  }

  var i = rangeStart;
  while (i < rangeEnd) {
    final code = text.codeUnitAt(i);
    final isClauseDelim = chinese
        ? (code == 0xFF0C || // ，
            code == 0xFF1B || // ；
            code == 0xFF1A || // ：
            (code == 0x2014 &&
                i + 1 < rangeEnd &&
                text.codeUnitAt(i + 1) == 0x2014)) // ——
        : (code == 0x2C || // ,
            code == 0x3B || // ;
            code == 0x3A || // :
            code == 0x2014); // —
    if (!isClauseDelim) {
      i++;
      continue;
    }
    if (chinese &&
        code == 0x2014 &&
        i + 1 < rangeEnd &&
        text.codeUnitAt(i + 1) == 0x2014) {
      i++;
    }
    while (i + 1 < rangeEnd &&
        _closingPunctuationAbsorb.contains(text.codeUnitAt(i + 1))) {
      i++;
    }
    addTrimmed(start, i + 1);
    start = i + 1;
    i++;
  }

  if (start < rangeEnd) {
    addTrimmed(start, rangeEnd);
  }
  return out;
}

/// 解析 [sourceBlock] 与 [translationText] 之间可确定映射的富文本样式区间：
/// 1. 整段风格继承；
/// 2. 句级（与逗号插话从句级）对齐（中英文句数一致时精准映射，不一致时保守位置兜底）；
/// 3. 斜体/粗体/下划线命中术语反查标记。
List<TranslationFormatSpan> resolveTranslationFormatSpans({
  required EpubBlock sourceBlock,
  required String translationText,
  List<GlossaryTerm> activeTerms = const <GlossaryTerm>[],
}) {
  if (translationText.trim().isEmpty || sourceBlock.inlines.isEmpty) {
    return const <TranslationFormatSpan>[];
  }

  var hasAnyFormat = false;
  for (final inline in sourceBlock.inlines) {
    if (inline.text.trim().isEmpty) continue;
    if (inline.bold || inline.italic || inline.underline) {
      hasAnyFormat = true;
      break;
    }
  }
  if (!hasAnyFormat) return const <TranslationFormatSpan>[];

  final sourceBuffer = StringBuffer();
  for (final inline in sourceBlock.inlines) {
    sourceBuffer.write(inline.text);
  }
  final sourceText = sourceBuffer.toString();
  final srcLen = sourceText.length;
  final zhLen = translationText.length;
  if (srcLen == 0 || zhLen == 0) return const <TranslationFormatSpan>[];

  final srcBold = List<bool>.filled(srcLen, false);
  final srcItalic = List<bool>.filled(srcLen, false);
  final srcUnderline = List<bool>.filled(srcLen, false);
  var cursor = 0;
  for (final inline in sourceBlock.inlines) {
    final end = (cursor + inline.text.length).clamp(0, srcLen);
    if (inline.bold || inline.italic || inline.underline) {
      for (var i = cursor; i < end; i++) {
        srcBold[i] = inline.bold;
        srcItalic[i] = inline.italic;
        srcUnderline[i] = inline.underline;
      }
    }
    cursor = end;
  }

  TranslationStyleFlags styleOfSourceRange(int rawStart, int rawEnd) {
    var s = rawStart.clamp(0, srcLen);
    var e = rawEnd.clamp(s, srcLen);
    while (s < e && _outerTrimChars.contains(sourceText.codeUnitAt(s))) {
      s++;
    }
    while (e > s && _outerTrimChars.contains(sourceText.codeUnitAt(e - 1))) {
      e--;
    }
    if (e <= s) return TranslationStyleFlags.none;

    var allBold = true;
    var allItalic = true;
    var allUnderline = true;
    var nonWsCount = 0;
    for (var i = s; i < e; i++) {
      if (_isWhitespaceCode(sourceText.codeUnitAt(i))) continue;
      nonWsCount++;
      if (!srcBold[i]) allBold = false;
      if (!srcItalic[i]) allItalic = false;
      if (!srcUnderline[i]) allUnderline = false;
      if (!allBold && !allItalic && !allUnderline) {
        return TranslationStyleFlags.none;
      }
    }
    if (nonWsCount == 0) return TranslationStyleFlags.none;
    return TranslationStyleFlags(
      bold: allBold,
      italic: allItalic,
      underline: allUnderline,
    );
  }

  final zhBold = List<bool>.filled(zhLen, false);
  final zhItalic = List<bool>.filled(zhLen, false);
  final zhUnderline = List<bool>.filled(zhLen, false);

  void applyFlags(int rawStart, int rawEnd, TranslationStyleFlags flags) {
    if (flags.isEmpty) return;
    final s = rawStart.clamp(0, zhLen);
    final e = rawEnd.clamp(s, zhLen);
    for (var i = s; i < e; i++) {
      if (flags.bold) zhBold[i] = true;
      if (flags.italic) zhItalic[i] = true;
      if (flags.underline) zhUnderline[i] = true;
    }
  }

  final wholeFlags = styleOfSourceRange(0, srcLen);
  if (!wholeFlags.isEmpty) {
    applyFlags(0, zhLen, wholeFlags);
  } else {
    final enSents = _splitEnglishSentences(sourceText);
    final zhSents = _splitChineseSentences(translationText);

    if (enSents.isNotEmpty && enSents.length == zhSents.length) {
      for (var i = 0; i < enSents.length; i++) {
        final enS = enSents[i];
        final zhS = zhSents[i];
        final sentFlags = styleOfSourceRange(enS.start, enS.end);
        if (!sentFlags.isEmpty) {
          applyFlags(zhS.start, zhS.end, sentFlags);
          continue;
        }
        final enClauses = _splitClauses(
          sourceText,
          enS.start,
          enS.end,
          chinese: false,
        );
        final zhClauses = _splitClauses(
          translationText,
          zhS.start,
          zhS.end,
          chinese: true,
        );
        if (enClauses.length >= 2 && enClauses.length == zhClauses.length) {
          for (var k = 0; k < enClauses.length; k++) {
            final cFlags = styleOfSourceRange(
              enClauses[k].start,
              enClauses[k].end,
            );
            applyFlags(zhClauses[k].start, zhClauses[k].end, cFlags);
          }
        } else if (enClauses.length >= 2 && zhClauses.length >= 2) {
          final tailLen = enClauses.last.end - enClauses.last.start;
          final zhTailLen = zhClauses.last.end - zhClauses.last.start;
          final tailFlags = styleOfSourceRange(
            enClauses.last.start,
            enClauses.last.end,
          );
          if (tailFlags.isEmpty && tailLen <= 35 && zhTailLen <= 14) {
            TranslationStyleFlags? common;
            for (var k = 0; k < enClauses.length - 1; k++) {
              final f = styleOfSourceRange(
                enClauses[k].start,
                enClauses[k].end,
              );
              common = common == null ? f : common.intersect(f);
            }
            if (common != null && !common.isEmpty) {
              applyFlags(
                zhClauses.first.start,
                zhClauses[zhClauses.length - 2].end,
                common,
              );
            }
          } else {
            final leadLen = enClauses.first.end - enClauses.first.start;
            final zhLeadLen = zhClauses.first.end - zhClauses.first.start;
            final leadFlags = styleOfSourceRange(
              enClauses.first.start,
              enClauses.first.end,
            );
            if (leadFlags.isEmpty && leadLen <= 35 && zhLeadLen <= 14) {
              TranslationStyleFlags? common;
              for (var k = 1; k < enClauses.length; k++) {
                final f = styleOfSourceRange(
                  enClauses[k].start,
                  enClauses[k].end,
                );
                common = common == null ? f : common.intersect(f);
              }
              if (common != null && !common.isEmpty) {
                applyFlags(
                  zhClauses[1].start,
                  zhClauses.last.end,
                  common,
                );
              }
            }
          }
        }
      }
    } else if (enSents.isNotEmpty && zhSents.isNotEmpty) {
      for (final zhS in zhSents) {
        final z0 = zhS.start / zhLen;
        final z1 = zhS.end / zhLen;
        final zMid = (z0 + z1) * 0.5;
        for (final enS in enSents) {
          final e0 = enS.start / srcLen;
          final e1 = enS.end / srcLen;
          if (zMid >= e0 && zMid <= e1) {
            final overlap =
                (math.min(z1, e1) - math.max(z0, e0)) / math.max(z1 - z0, 1e-6);
            if (overlap >= 0.6) {
              final eFlags = styleOfSourceRange(enS.start, enS.end);
              applyFlags(zhS.start, zhS.end, eFlags);
            }
            break;
          }
        }
      }
    }

    // 术语级斜体/粗体反查：如 `“<i>Galepaw</i>. It’s a good name.”` 中的术语译名
    if (activeTerms.isNotEmpty) {
      final hasAlignedSentences =
          enSents.isNotEmpty && enSents.length == zhSents.length;
      for (final term in activeTerms) {
        if (!term.active) continue;
        final target = term.target.trim();
        if (target.isEmpty) continue;
        if (!translationText.contains(target)) continue;

        if (hasAlignedSentences) {
          var handledPerSentence = false;
          for (var i = 0; i < enSents.length; i++) {
            final enS = enSents[i];
            final occs = _findTermOccurrencesInRange(
              sourceText,
              enS.start,
              enS.end,
              term,
            );
            if (occs.isEmpty) continue;
            handledPerSentence = true;
            TranslationStyleFlags? common;
            for (final occ in occs) {
              final f = styleOfSourceRange(occ.start, occ.end);
              common = common == null ? f : common.intersect(f);
            }
            if (common != null && !common.isEmpty) {
              final zhS = zhSents[i];
              for (final zhOcc in _findCandidateMatchesInRange(
                translationText,
                zhS.start,
                zhS.end,
                target,
                caseSensitive: true,
              )) {
                applyFlags(zhOcc.start, zhOcc.end, common);
              }
            }
          }
          if (handledPerSentence) continue;
        }

        final occs = _findTermOccurrencesInRange(sourceText, 0, srcLen, term);
        if (occs.isEmpty) continue;
        TranslationStyleFlags? common;
        for (final occ in occs) {
          final f = styleOfSourceRange(occ.start, occ.end);
          common = common == null ? f : common.intersect(f);
        }
        if (common != null && !common.isEmpty) {
          for (final zhOcc in _findCandidateMatchesInRange(
            translationText,
            0,
            zhLen,
            target,
            caseSensitive: true,
          )) {
            applyFlags(zhOcc.start, zhOcc.end, common);
          }
        }
      }
    }
  }

  final spans = <TranslationFormatSpan>[];
  var i = 0;
  while (i < zhLen) {
    final flags = TranslationStyleFlags(
      bold: zhBold[i],
      italic: zhItalic[i],
      underline: zhUnderline[i],
    );
    if (flags.isEmpty) {
      i++;
      continue;
    }
    var end = i + 1;
    while (end < zhLen &&
        zhBold[end] == flags.bold &&
        zhItalic[end] == flags.italic &&
        zhUnderline[end] == flags.underline) {
      end++;
    }
    spans.add(TranslationFormatSpan(start: i, end: end, flags: flags));
    i = end;
  }
  return spans;
}

List<({int start, int end})> splitChineseSentences(String text) =>
    _splitChineseSentences(text);

class SentenceInterleaveItem {
  const SentenceInterleaveItem({
    required this.sentenceIndex,
    required this.source,
    required this.translation,
  });

  final int sentenceIndex;
  final SentenceSlice source;
  final String translation;
}

String _encodeTaggedSlice(
  String plainText,
  int sliceStart,
  int sliceEnd,
  List<TranslationFormatSpan> spans,
) {
  final s = sliceStart.clamp(0, plainText.length);
  final e = sliceEnd.clamp(s, plainText.length);
  if (s >= e) return '';
  if (spans.isEmpty) return plainText.substring(s, e);
  final len = e - s;
  final bFlags = List<bool>.filled(len, false);
  final iFlags = List<bool>.filled(len, false);
  var any = false;
  for (final span in spans) {
    if (span.end <= s || span.start >= e) continue;
    final os = span.start < s ? s : span.start;
    final oe = span.end > e ? e : span.end;
    for (var idx = os; idx < oe; idx++) {
      if (span.flags.bold) {
        bFlags[idx - s] = true;
        any = true;
      }
      if (span.flags.italic) {
        iFlags[idx - s] = true;
        any = true;
      }
    }
  }
  if (!any) return plainText.substring(s, e);
  final out = StringBuffer();
  var cursor = 0;
  while (cursor < len) {
    final b = bFlags[cursor];
    final it = iFlags[cursor];
    var next = cursor + 1;
    while (next < len && bFlags[next] == b && iFlags[next] == it) {
      next++;
    }
    final part = plainText.substring(s + cursor, s + next);
    if (!b && !it) {
      out.write(part);
    } else {
      if (b) out.write('<b>');
      if (it) out.write('<i>');
      out.write(part);
      if (it) out.write('</i>');
      if (b) out.write('</b>');
    }
    cursor = next;
  }
  return out.toString();
}

/// 将源段落按英文句拆分并与译文逐句对齐（供“译文块按句展开”与渐进翻译使用）。
/// 若源段落不足 2 句或旧缓存句数少于英文句数且无法安全对齐，返回 `null` 保持整段显示。
List<SentenceInterleaveItem>? resolveSentenceInterleaveItems({
  required String sourceText,
  required String fullTranslation,
  List<String>? sentenceTargets,
  bool streaming = false,
  SentenceMergeMode mergeMode = SentenceMergeMode.balanced,
  List<GlossaryTerm> activeTerms = const <GlossaryTerm>[],
  int maxTermsPerChunk = SentenceSplitter.defaultSafeTermsPerChunk,
  List<EpubInline>? sourceInlines,
  bool preserveInlineFormatTags = true,
}) {
  final fixedOccs = activeTerms.isEmpty
      ? const <({int start, int end, String termId})>[]
      : fixedTermOccurrencesForText(sourceText, activeTerms);
  final styleSpans = (preserveInlineFormatTags &&
          sourceInlines != null &&
          sourceInlines.isNotEmpty &&
          sourceInlines.map((r) => r.text).join() == sourceText)
      ? buildStyleSpansFromInlines(sourceInlines)
      : const <({int start, int end, bool italic, bool bold})>[];
  final enSents = SentenceSplitter.split(
    sourceText,
    mergeMode: mergeMode,
    fixedTermOccurrences: fixedOccs,
    maxTermsPerChunk: maxTermsPerChunk,
    styleSpans: styleSpans,
  );
  if (enSents.length < 2) return null;

  if (sentenceTargets != null && sentenceTargets.isNotEmpty) {
    if (sentenceTargets.length == enSents.length) {
      return List<SentenceInterleaveItem>.unmodifiable([
        for (var i = 0; i < enSents.length; i++)
          SentenceInterleaveItem(
            sentenceIndex: i,
            source: enSents[i],
            translation: sentenceTargets[i],
          ),
      ]);
    }
    if (streaming && sentenceTargets.length <= enSents.length) {
      return List<SentenceInterleaveItem>.unmodifiable([
        for (var i = 0; i < enSents.length; i++)
          SentenceInterleaveItem(
            sentenceIndex: i,
            source: enSents[i],
            translation:
                i < sentenceTargets.length ? sentenceTargets[i] : '',
          ),
      ]);
    }
  }

  if (streaming) return null;

  final parsed = parseInlineFormatTags(fullTranslation);
  final plainTranslation = parsed.plainText;
  final zhSents = _splitChineseSentences(plainTranslation);
  if (zhSents.length < 2) return null;

  if (zhSents.length == enSents.length) {
    return List<SentenceInterleaveItem>.unmodifiable([
      for (var i = 0; i < enSents.length; i++)
        SentenceInterleaveItem(
          sentenceIndex: i,
          source: enSents[i],
          translation: _encodeTaggedSlice(
            plainTranslation,
            zhSents[i].start,
            zhSents[i].end,
            parsed.spans,
          ),
        ),
    ]);
  }

  if (zhSents.length > enSents.length) {
    final totalEn = enSents.length;
    final totalZh = zhSents.length;
    final items = <SentenceInterleaveItem>[];
    var zhCursor = 0;
    for (var i = 0; i < totalEn; i++) {
      final remainingEn = totalEn - i;
      final remainingZh = totalZh - zhCursor;
      final endBucket = i == totalEn - 1
          ? totalZh
          : ((i + 1) * totalZh / totalEn).round().clamp(
                zhCursor + 1,
                totalZh - (remainingEn - 1),
              );
      final take = (endBucket - zhCursor).clamp(1, remainingZh - (remainingEn - 1));
      final chunkStart = zhSents[zhCursor].start;
      final chunkEnd = zhSents[zhCursor + take - 1].end;
      items.add(
        SentenceInterleaveItem(
          sentenceIndex: i,
          source: enSents[i],
          translation: _encodeTaggedSlice(
            plainTranslation,
            chunkStart,
            chunkEnd,
            parsed.spans,
          ),
        ),
      );
      zhCursor += take;
    }
    return List<SentenceInterleaveItem>.unmodifiable(items);
  }

  return null;
}

EpubBlock? _sliceBlockForSentence(
  EpubBlock? block,
  int? sliceStart,
  int? sliceEnd,
) {
  if (block == null) return null;
  if (sliceStart == null || sliceEnd == null) return block;
  final s = sliceStart.clamp(0, block.text.length);
  final e = sliceEnd.clamp(s, block.text.length);
  if (s == 0 && e == block.text.length) return block;
  final clippedInlines = <EpubInline>[];
  var cursor = 0;
  for (final inline in block.inlines) {
    final rStart = cursor;
    final rEnd = cursor + inline.text.length;
    cursor = rEnd;
    if (rEnd <= s) continue;
    if (rStart >= e) break;
    final lStart = s <= rStart ? 0 : s - rStart;
    final lEnd = (e - rStart).clamp(0, inline.text.length);
    if (lStart >= lEnd) continue;
    final sub = inline.text.substring(lStart, lEnd);
    clippedInlines.add(
      EpubInline(
        text: sub,
        bold: inline.isFirstLetter ? false : inline.bold,
        italic: inline.italic,
        underline: inline.underline,
        href: inline.href,
      ),
    );
  }
  return EpubBlock(
    type: block.type,
    text: block.text.substring(s, e),
    inlines: clippedInlines,
  );
}

/// 统一构建译文富文本渲染布局：
/// 1. 解析并剥离模型返回的有效 `<i>`/`<b>` 标签为纯文本 + 局部样式区间；
/// 2. 叠加 P2.2 整段/句级继承样式与术语反查；
/// 3. 叠加术语替换高亮标记并合并无重叠渲染切片。
({String plainText, List<TranslationRenderSegment> segments})
    buildTranslationRichLayout({
  required String rawTranslationText,
  EpubBlock? sourceBlock,
  List<GlossaryTerm> activeTerms = const <GlossaryTerm>[],
  bool inheritSourceFormat = true,
  bool highlightTerms = true,
  int? sourceSliceStart,
  int? sourceSliceEnd,
}) {
  final parsed = parseInlineFormatTags(rawTranslationText);
  final plainText = parsed.plainText;
  final slicedBlock = _sliceBlockForSentence(
    sourceBlock,
    sourceSliceStart,
    sourceSliceEnd,
  );
  final hasExplicitItalic = parsed.spans.any((s) => s.flags.italic);
  final hasExplicitBold = parsed.spans.any((s) => s.flags.bold);
  final isSingleSentenceScope =
      sourceSliceStart != null ||
      (slicedBlock != null && _splitEnglishSentences(slicedBlock.text).length <= 1);
  final heuristicSpans = (inheritSourceFormat && slicedBlock != null)
      ? resolveTranslationFormatSpans(
          sourceBlock: slicedBlock,
          translationText: plainText,
          activeTerms: activeTerms,
        )
      : const <TranslationFormatSpan>[];
  final filteredHeuristicSpans =
      ((hasExplicitItalic || hasExplicitBold) && isSingleSentenceScope)
          ? <TranslationFormatSpan>[
              for (final s in heuristicSpans)
                if ((!hasExplicitItalic && s.flags.italic) ||
                    (!hasExplicitBold && s.flags.bold) ||
                    s.flags.underline)
                  TranslationFormatSpan(
                    start: s.start,
                    end: s.end,
                    flags: TranslationStyleFlags(
                      italic: !hasExplicitItalic && s.flags.italic,
                      bold: !hasExplicitBold && s.flags.bold,
                      underline: s.flags.underline,
                    ),
                  ),
            ]
          : heuristicSpans;
  final formatSpans = <TranslationFormatSpan>[
    ...parsed.spans,
    ...filteredHeuristicSpans,
  ];
  final matches = highlightTerms
      ? findTranslationTermMatches(
          translationText: plainText,
          sourceText: slicedBlock?.text ?? '',
          activeTerms: activeTerms,
        )
      : const <TranslationTermMatch>[];
  final segments = mergeTranslationSegments(
    translationText: plainText,
    formatSpans: formatSpans,
    termMatches: matches,
  );
  return (plainText: plainText, segments: segments);
}

/// 将 [formatSpans] 与 [termMatches] 合并为有序无重叠的渲染切片列表。
List<TranslationRenderSegment> mergeTranslationSegments({
  required String translationText,
  required List<TranslationFormatSpan> formatSpans,
  required List<TranslationTermMatch> termMatches,
}) {
  final len = translationText.length;
  if (len == 0) return const <TranslationRenderSegment>[];
  if (formatSpans.isEmpty && termMatches.isEmpty) {
    return [
      TranslationRenderSegment(
        start: 0,
        end: len,
        flags: TranslationStyleFlags.none,
      ),
    ];
  }

  final boundaries = <int>{0, len};
  for (final s in formatSpans) {
    final cs = s.start.clamp(0, len);
    final ce = s.end.clamp(cs, len);
    boundaries.add(cs);
    boundaries.add(ce);
  }
  for (final m in termMatches) {
    final cs = m.start.clamp(0, len);
    final ce = m.end.clamp(cs, len);
    boundaries.add(cs);
    boundaries.add(ce);
  }
  final sorted = boundaries.toList()..sort();

  final segments = <TranslationRenderSegment>[];
  for (var k = 0; k + 1 < sorted.length; k++) {
    final start = sorted[k];
    final end = sorted[k + 1];
    if (end <= start) continue;

    var flags = TranslationStyleFlags.none;
    for (final s in formatSpans) {
      if (s.start <= start && s.end >= end) {
        flags = flags.merge(s.flags);
      }
    }
    GlossaryTerm? matchedTerm;
    for (final m in termMatches) {
      if (m.start <= start && m.end >= end) {
        matchedTerm = m.term;
        break;
      }
    }

    if (segments.isNotEmpty) {
      final prev = segments.last;
      if (prev.flags == flags &&
          prev.term?.id == matchedTerm?.id &&
          prev.term?.updatedAt == matchedTerm?.updatedAt) {
        segments[segments.length - 1] = TranslationRenderSegment(
          start: prev.start,
          end: end,
          flags: flags,
          term: matchedTerm,
        );
        continue;
      }
    }
    segments.add(
      TranslationRenderSegment(
        start: start,
        end: end,
        flags: flags,
        term: matchedTerm,
      ),
    );
  }
  return segments;
}

typedef TranslationRichLayoutResult = ({
  String plainText,
  List<TranslationRenderSegment> segments,
});

/// Bounded LRU memoization cache for sentence-interleave resolution and rich
/// translation layout calculation during reader scrolling/rebuilds.
class TranslationRenderCache {
  TranslationRenderCache({
    this.maxInterleaveEntries = 200,
    this.maxRichEntries = 400,
  });

  final int maxInterleaveEntries;
  final int maxRichEntries;

  final Map<String, List<SentenceInterleaveItem>?> _interleaveCache =
      <String, List<SentenceInterleaveItem>?>{};
  final Map<String, TranslationRichLayoutResult> _richCache =
      <String, TranslationRichLayoutResult>{};

  int get interleaveCount => _interleaveCache.length;
  int get richCount => _richCache.length;

  List<SentenceInterleaveItem>? resolveInterleave({
    required String blockKey,
    required String sourceText,
    required String fullTranslation,
    List<String>? sentenceTargets,
    bool streaming = false,
    SentenceMergeMode mergeMode = SentenceMergeMode.balanced,
    List<GlossaryTerm> activeTerms = const <GlossaryTerm>[],
    int maxTermsPerChunk = SentenceSplitter.defaultSafeTermsPerChunk,
    List<EpubInline>? sourceInlines,
    bool preserveInlineFormatTags = true,
    int glossaryVersion = 0,
  }) {
    final targetsSig = sentenceTargets == null
        ? 'null'
        : '${sentenceTargets.length}:${sentenceTargets.join('\u0001').hashCode}';
    final inlinesSig = sourceInlines == null ? 0 : identityHashCode(sourceInlines);
    final key =
        '$blockKey|$streaming|${mergeMode.id}|$maxTermsPerChunk|$preserveInlineFormatTags|$inlinesSig|$glossaryVersion|${sourceText.hashCode}|${fullTranslation.hashCode}|$targetsSig';
    if (_interleaveCache.containsKey(key)) {
      final hit = _interleaveCache.remove(key);
      _interleaveCache[key] = hit;
      return hit;
    }
    final computed = resolveSentenceInterleaveItems(
      sourceText: sourceText,
      fullTranslation: fullTranslation,
      sentenceTargets: sentenceTargets,
      streaming: streaming,
      mergeMode: mergeMode,
      activeTerms: activeTerms,
      maxTermsPerChunk: maxTermsPerChunk,
      sourceInlines: sourceInlines,
      preserveInlineFormatTags: preserveInlineFormatTags,
    );
    _interleaveCache[key] = computed;
    while (_interleaveCache.length > maxInterleaveEntries) {
      _interleaveCache.remove(_interleaveCache.keys.first);
    }
    return computed;
  }

  TranslationRichLayoutResult resolveRichLayout({
    required String blockKey,
    required String rawTranslationText,
    EpubBlock? sourceBlock,
    List<GlossaryTerm> activeTerms = const <GlossaryTerm>[],
    int glossaryVersion = 0,
    bool inheritSourceFormat = true,
    bool highlightTerms = true,
    int? sourceSliceStart,
    int? sourceSliceEnd,
  }) {
    final key =
        '$blockKey|${sourceSliceStart ?? -1}:${sourceSliceEnd ?? -1}|'
        '$glossaryVersion|$inheritSourceFormat|$highlightTerms|'
        '${rawTranslationText.hashCode}|${identityHashCode(sourceBlock)}';
    final existing = _richCache.remove(key);
    if (existing != null) {
      _richCache[key] = existing;
      return existing;
    }
    final computed = buildTranslationRichLayout(
      rawTranslationText: rawTranslationText,
      sourceBlock: sourceBlock,
      activeTerms: activeTerms,
      inheritSourceFormat: inheritSourceFormat,
      highlightTerms: highlightTerms,
      sourceSliceStart: sourceSliceStart,
      sourceSliceEnd: sourceSliceEnd,
    );
    _richCache[key] = computed;
    while (_richCache.length > maxRichEntries) {
      _richCache.remove(_richCache.keys.first);
    }
    return computed;
  }

  void clearRichLayouts() => _richCache.clear();

  void clearAll() {
    _interleaveCache.clear();
    _richCache.clear();
  }
}
