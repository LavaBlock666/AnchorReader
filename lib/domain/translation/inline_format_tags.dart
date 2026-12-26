import '../glossary/glossary_term.dart';
import '../glossary/term_matcher.dart';
import '../reader/epub/epub_document.dart';
import '../reader/translation/translation_rich_text.dart';

const String inlineItalicWireOpen = '「';
const String inlineItalicWireClose = '」';
const String inlineBoldWireOpen = '『';
const String inlineBoldWireClose = '』';
const String inlineTagWireVersion = 'corner_v2';

final RegExp _anyInlineTagRegex = RegExp(
  r'</?(?:[ibIB]|s\d+)\b[^>]*>',
  caseSensitive: false,
);
final RegExp _wireMarkerRegex = RegExp(r'[「」『』]');
final RegExp _strictTagTokenRegex = RegExp(r'<([^<>]*)>');
final RegExp _wordCharRegex = RegExp(r'[A-Za-z0-9\u4e00-\u9fff]');

/// Per-channel style polarity for dynamic sentence-splitting compatibility.
enum InlineStyleRegime { normal, allStyled, inverted }

const Set<int> _closingPunctuationChars = <int>{
  0x22, 0x27, 0x29, 0x5D, // " ' ) ]
  0x2019, 0x201D, // ’ ”
};

const List<String> _inlineBoundaryAbbreviations = <String>[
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

/// 快速剥离句内局部格式标签（与残留模型标记），保证高度测量、复制和纯文本兜底绝不漏出标签。
String stripInlineFormatTags(String text) {
  if (!text.contains('<')) return text;
  return text.replaceAll(_anyInlineTagRegex, '');
}

/// 剥离模型传输层使用的角括号格式标记（`「」`/`『』`）。
String stripWireInlineMarkers(String text) {
  if (!_wireMarkerRegex.hasMatch(text)) return text;
  return text.replaceAll(_wireMarkerRegex, '');
}

/// 将 [EpubInline] 列表转为纯 Dart 区间表，供分句器进行动态格式极性检测。
List<({int start, int end, bool italic, bool bold})> buildStyleSpansFromInlines(
  List<EpubInline> inlines,
) {
  final out = <({int start, int end, bool italic, bool bold})>[];
  var cursor = 0;
  for (final inline in inlines) {
    final len = inline.text.length;
    if (len > 0 && !inline.isFirstLetter && (inline.italic || inline.bold)) {
      out.add((
        start: cursor,
        end: cursor + len,
        italic: inline.italic,
        bold: inline.bold,
      ));
    }
    cursor += len;
  }
  return out;
}

/// 从带 `「」`/`『』` 标记的文本中剥离标记，同时返回纯文本与区间样式表（供工作台拆句复用）。
({
  String plainText,
  List<({int start, int end, bool italic, bool bold})> styleSpans,
}) extractStyleSpansFromWireText(String wireText) {
  if (!_wireMarkerRegex.hasMatch(wireText)) {
    return (
      plainText: wireText,
      styleSpans: const <({int start, int end, bool italic, bool bold})>[],
    );
  }
  final plainBuf = StringBuffer();
  final spans = <({int start, int end, bool italic, bool bold})>[];
  var inItalic = false;
  var inBold = false;
  var spanStart = 0;
  var curItalic = false;
  var curBold = false;
  var pos = 0;

  void flush() {
    if (pos > spanStart && (curItalic || curBold)) {
      spans.add((
        start: spanStart,
        end: pos,
        italic: curItalic,
        bold: curBold,
      ));
    }
    spanStart = pos;
    curItalic = inItalic;
    curBold = inBold;
  }

  for (var i = 0; i < wireText.length; i++) {
    final ch = wireText[i];
    if (ch == inlineItalicWireOpen) {
      flush();
      inItalic = true;
      curItalic = true;
    } else if (ch == inlineItalicWireClose) {
      flush();
      inItalic = false;
      curItalic = false;
    } else if (ch == inlineBoldWireOpen) {
      flush();
      inBold = true;
      curBold = true;
    } else if (ch == inlineBoldWireClose) {
      flush();
      inBold = false;
      curBold = false;
    } else {
      plainBuf.write(ch);
      pos++;
    }
  }
  flush();
  return (plainText: plainBuf.toString(), styleSpans: spans);
}

void _sanitizeFlagArray(String slice, List<bool> arr, bool enabled) {
  final len = arr.length;
  if (!enabled) {
    arr.fillRange(0, len, false);
    return;
  }
  var i = 0;
  while (i < len) {
    if (!arr[i]) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < len && arr[j]) {
      j++;
    }
    var lead = i;
    while (lead < j && slice[lead].trim().isEmpty) {
      arr[lead] = false;
      lead++;
    }
    var trail = j;
    while (trail > lead && slice[trail - 1].trim().isEmpty) {
      arr[trail - 1] = false;
      trail--;
    }
    final sub = lead < trail ? slice.substring(lead, trail) : '';
    if (!_wordCharRegex.hasMatch(sub)) {
      arr.fillRange(lead, trail, false);
    }
    i = j;
  }
}

void _bridgeWhitespaceGaps(String slice, List<bool> arr) {
  final len = arr.length;
  var i = 0;
  while (i < len) {
    if (!arr[i]) {
      i++;
      continue;
    }
    var endTrue = i + 1;
    while (endTrue < len && arr[endTrue]) {
      endTrue++;
    }
    var gapEnd = endTrue;
    while (gapEnd < len &&
        !arr[gapEnd] &&
        slice[gapEnd] != '\n' &&
        slice[gapEnd].trim().isEmpty) {
      gapEnd++;
    }
    if (gapEnd > endTrue && gapEnd < len && arr[gapEnd]) {
      arr.fillRange(endTrue, gapEnd, true);
      i = gapEnd;
    } else {
      i = endTrue;
    }
  }
}

int _countWordSpans(List<bool> arr) {
  var count = 0;
  var i = 0;
  final len = arr.length;
  while (i < len) {
    if (!arr[i]) {
      i++;
      continue;
    }
    count++;
    while (i < len && arr[i]) {
      i++;
    }
  }
  return count;
}

int _countWordChars(String slice, List<bool> arr) {
  var count = 0;
  for (var i = 0; i < arr.length; i++) {
    if (arr[i] && _wordCharRegex.hasMatch(slice[i])) {
      count++;
    }
  }
  return count;
}

bool _isAsciiAlpha(int c) =>
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

bool _isAsciiUpper(int c) => c >= 0x41 && c <= 0x5A;

bool _isInlineSentenceTerminator(String text, int endExclusive) {
  var i = endExclusive - 1;
  while (i >= 0 &&
      (text[i].trim().isEmpty ||
          _closingPunctuationChars.contains(text.codeUnitAt(i)))) {
    i--;
  }
  if (i < 0) return false;
  final code = text.codeUnitAt(i);
  if (code == 0x21 || code == 0x3F || code == 0x2026) {
    return true;
  }
  if (code != 0x2E) return false;
  // Ellipsis (`...`) is not a clean sentence boundary between style spans.
  if (i > 0 && text.codeUnitAt(i - 1) == 0x2E) return false;
  if (i + 1 < text.length && text.codeUnitAt(i + 1) == 0x2E) return false;
  // Check common abbreviations (e.g. `Mr.`, `Dr.`, `i.e.`).
  final startWin = i >= 6 ? i - 6 : 0;
  final lowerPrefix = text.substring(startWin, i + 1).toLowerCase();
  for (final abbr in _inlineBoundaryAbbreviations) {
    if (!lowerPrefix.endsWith(abbr)) continue;
    final startIdx = i + 1 - abbr.length;
    if (startIdx == 0 || !_isAsciiAlpha(text.codeUnitAt(startIdx - 1))) {
      return false;
    }
  }
  // Single uppercase initial (`J.`).
  if (i >= 1 && _isAsciiUpper(text.codeUnitAt(i - 1))) {
    final before = i == 1 ? null : text.codeUnitAt(i - 2);
    if (before == null || !_isAsciiAlpha(before)) {
      return false;
    }
  }
  return true;
}

bool _hasSentenceBoundaryBetweenTwoSpans(
  String slice,
  List<bool> styledFlags,
  List<bool> unstyledFlags,
) {
  final len = slice.length;
  int? styledStart;
  int? styledEnd;
  int? unstyledStart;
  int? unstyledEnd;

  for (var i = 0; i < len; i++) {
    if (styledFlags[i]) {
      styledStart ??= i;
      styledEnd = i + 1;
    }
    if (unstyledFlags[i]) {
      unstyledStart ??= i;
      unstyledEnd = i + 1;
    }
  }
  if (styledStart == null ||
      styledEnd == null ||
      unstyledStart == null ||
      unstyledEnd == null) {
    return false;
  }

  final firstEnd = styledStart < unstyledStart ? styledEnd : unstyledEnd;
  final secondStart = styledStart < unstyledStart ? unstyledStart : styledStart;
  if (secondStart < firstEnd) return false;
  if (_isInlineSentenceTerminator(slice, firstEnd)) return true;
  if (secondStart > firstEnd &&
      _isInlineSentenceTerminator(slice, secondStart)) {
    return true;
  }
  return false;
}

bool _shouldInvertStyleChannel(
  String slice,
  List<bool> styledFlags,
  List<bool> unstyledFlags,
) {
  final styledSpanCount = _countWordSpans(styledFlags);
  final unstyledSpanCount = _countWordSpans(unstyledFlags);
  if (styledSpanCount == 0 || unstyledSpanCount == 0) return false;
  if (unstyledSpanCount < styledSpanCount) return true;
  if (unstyledSpanCount == styledSpanCount) {
    if (unstyledSpanCount == 1 &&
        _hasSentenceBoundaryBetweenTwoSpans(slice, styledFlags, unstyledFlags)) {
      return false;
    }
    final styledWordChars = _countWordChars(slice, styledFlags);
    final unstyledWordChars = _countWordChars(slice, unstyledFlags);
    if (styledWordChars >= unstyledWordChars * 2) {
      return true;
    }
  }
  return false;
}

bool _boolListsEqual(List<bool> a, List<bool> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Emits strictly nested minimal markers: `『』` (bold) always wraps `「」` (italic)
/// without redundantly closing and reopening `『』` across inner `「」` runs.
({String text, bool usedItalic, bool usedBold}) _emitNestedMarkers({
  required String slice,
  required List<bool> boldFlags,
  required List<bool> italicFlags,
  required String boldOpen,
  required String boldClose,
  required String italicOpen,
  required String italicClose,
}) {
  final out = StringBuffer();
  var inBold = false;
  var inItalic = false;
  var usedBold = false;
  var usedItalic = false;

  for (var i = 0; i < slice.length; i++) {
    final wantBold = boldFlags[i];
    final wantItalic = italicFlags[i];

    if (wantBold != inBold) {
      if (inItalic) {
        out.write(italicClose);
        inItalic = false;
      }
      if (inBold) {
        out.write(boldClose);
        inBold = false;
      }
      if (wantBold) {
        out.write(boldOpen);
        inBold = true;
        usedBold = true;
      }
    }

    if (wantItalic != inItalic) {
      if (inItalic) {
        out.write(italicClose);
        inItalic = false;
      } else {
        out.write(italicOpen);
        inItalic = true;
        usedItalic = true;
      }
    }

    out.write(slice[i]);
  }

  if (inItalic) out.write(italicClose);
  if (inBold) out.write(boldClose);

  return (text: out.toString(), usedItalic: usedItalic, usedBold: usedBold);
}

/// 动态检测单个英文句子在斜体/粗体通道上的格式极性（`normal`/`allStyled`/`inverted`）。
({InlineStyleRegime italic, InlineStyleRegime bold}) detectSentenceStyleRegimes({
  required String text,
  required int sliceStart,
  required int sliceEnd,
  required List<({int start, int end, bool italic, bool bold})> styleSpans,
}) {
  final end = sliceEnd.clamp(sliceStart, text.length);
  if (end <= sliceStart || styleSpans.isEmpty) {
    return (
      italic: InlineStyleRegime.normal,
      bold: InlineStyleRegime.normal,
    );
  }
  final len = end - sliceStart;
  final italicFlags = List<bool>.filled(len, false);
  final boldFlags = List<bool>.filled(len, false);
  for (final span in styleSpans) {
    if (span.end <= sliceStart) continue;
    if (span.start >= end) continue;
    final s = span.start < sliceStart ? sliceStart : span.start;
    final e = span.end > end ? end : span.end;
    for (var p = s; p < e; p++) {
      final idx = p - sliceStart;
      if (span.italic) italicFlags[idx] = true;
      if (span.bold) boldFlags[idx] = true;
    }
  }

  final slice = text.substring(sliceStart, end);
  var hasWordChars = false;
  var allItalic = true;
  var allBold = true;
  for (var i = 0; i < len; i++) {
    if (_wordCharRegex.hasMatch(slice[i])) {
      hasWordChars = true;
      if (!italicFlags[i]) allItalic = false;
      if (!boldFlags[i]) allBold = false;
    }
  }
  if (!hasWordChars) {
    return (
      italic: InlineStyleRegime.normal,
      bold: InlineStyleRegime.normal,
    );
  }

  InlineStyleRegime classifyChannel(List<bool> flags, bool allStyled) {
    if (allStyled) return InlineStyleRegime.allStyled;
    if (!flags.any((v) => v)) return InlineStyleRegime.normal;
    final copy = List<bool>.from(flags);
    _sanitizeFlagArray(slice, copy, true);
    _bridgeWhitespaceGaps(slice, copy);
    if (!copy.any((v) => v)) return InlineStyleRegime.normal;
    final unstyled = List<bool>.generate(len, (i) => !copy[i]);
    _sanitizeFlagArray(slice, unstyled, true);
    _bridgeWhitespaceGaps(slice, unstyled);
    return _shouldInvertStyleChannel(slice, copy, unstyled)
        ? InlineStyleRegime.inverted
        : InlineStyleRegime.normal;
  }

  return (
    italic: classifyChannel(italicFlags, allItalic),
    bold: classifyChannel(boldFlags, allBold),
  );
}

/// 为单个英文句子注入轻量单 token 分隔符（斜体 `「…」` / 粗体 `『…』`）。
///
/// 规则：
/// - 忽略 `inline.isFirstLetter`（章首首字母放大/加粗不作为重点词强调）；
/// - 独立检测斜体与粗体通道：整句同为斜体/粗体时置 `wholeSliceItalic`/`wholeSliceBold` 且不加该类标记；
/// - 碰撞保护：原文若已含 `「`/`」` 则跳过斜体标记，若已含 `『`/`』` 则跳过粗体标记；
/// - 动态反相折叠：当某通道绝大多数为已样式化、反相后标记对数更少（或无句界分隔且长度比 ≥ 2x）时，
///   改为只用更少的标记包裹未样式化强调词；
/// - 多格式复合耦合：当斜体与粗体通道最终标记区间完全重合时，合并为单对 `「…」` 传输并置
///   `coupledBoldToItalic = true`，避免冗余的 `『「…」』` 嵌套。
({
  String taggedText,
  bool hasItalicTags,
  bool hasBoldTags,
  bool invertItalic,
  bool invertBold,
  bool coupledBoldToItalic,
  bool wholeSliceItalic,
  bool wholeSliceBold,
}) injectInlineFormatTags({
  required String text,
  required List<EpubInline> inlines,
  int sliceStart = 0,
  int? sliceEnd,
  List<TermMatch> matchedTerms = const <TermMatch>[],
}) {
  final end = (sliceEnd ?? text.length).clamp(sliceStart, text.length);
  if (end <= sliceStart || inlines.isEmpty) {
    return (
      taggedText: text.substring(sliceStart, end),
      hasItalicTags: false,
      hasBoldTags: false,
      invertItalic: false,
      invertBold: false,
      coupledBoldToItalic: false,
      wholeSliceItalic: false,
      wholeSliceBold: false,
    );
  }

  final len = end - sliceStart;
  final italicFlags = List<bool>.filled(len, false);
  final boldFlags = List<bool>.filled(len, false);

  var cursor = 0;
  for (final inline in inlines) {
    final runStart = cursor;
    final runEnd = cursor + inline.text.length;
    cursor = runEnd;
    if (runEnd <= sliceStart) continue;
    if (runStart >= end) break;
    if (inline.isFirstLetter) continue;
    final useBold = inline.bold;
    final useItalic = inline.italic;
    if (!useBold && !useItalic) continue;
    final overlapStart = runStart < sliceStart ? sliceStart : runStart;
    final overlapEnd = runEnd > end ? end : runEnd;
    for (var p = overlapStart; p < overlapEnd; p++) {
      final idx = p - sliceStart;
      if (useItalic) italicFlags[idx] = true;
      if (useBold) boldFlags[idx] = true;
    }
  }

  final slice = text.substring(sliceStart, end);
  var hasWordChars = false;
  var allWordsItalic = true;
  var allWordsBold = true;
  for (var i = 0; i < len; i++) {
    final ch = slice[i];
    if (_wordCharRegex.hasMatch(ch)) {
      hasWordChars = true;
      if (!italicFlags[i]) allWordsItalic = false;
      if (!boldFlags[i]) allWordsBold = false;
    }
  }
  if (!hasWordChars) {
    return (
      taggedText: slice,
      hasItalicTags: false,
      hasBoldTags: false,
      invertItalic: false,
      invertBold: false,
      coupledBoldToItalic: false,
      wholeSliceItalic: false,
      wholeSliceBold: false,
    );
  }

  final hasItalicCollision =
      slice.contains(inlineItalicWireOpen) ||
      slice.contains(inlineItalicWireClose);
  final hasBoldCollision =
      slice.contains(inlineBoldWireOpen) ||
      slice.contains(inlineBoldWireClose);

  final wholeSliceItalic = !hasItalicCollision && allWordsItalic;
  final wholeSliceBold = !hasBoldCollision && allWordsBold;

  final trackItalic =
      !hasItalicCollision && !allWordsItalic && italicFlags.any((v) => v);
  final trackBold =
      !hasBoldCollision && !allWordsBold && boldFlags.any((v) => v);
  if (!trackItalic && !trackBold) {
    return (
      taggedText: slice,
      hasItalicTags: false,
      hasBoldTags: false,
      invertItalic: false,
      invertBold: false,
      coupledBoldToItalic: false,
      wholeSliceItalic: wholeSliceItalic,
      wholeSliceBold: wholeSliceBold,
    );
  }

  _sanitizeFlagArray(slice, italicFlags, trackItalic);
  _sanitizeFlagArray(slice, boldFlags, trackBold);
  _bridgeWhitespaceGaps(slice, italicFlags);
  _bridgeWhitespaceGaps(slice, boldFlags);

  // #18 Intra-word italic/bold glossary protection: only clear markers when
  // a style transition occurs strictly inside a single word (no whitespace
  // separating the styled and unstyled sides, e.g. `<i>Star</i>Clan`).
  if (matchedTerms.isNotEmpty) {
    void clearIntraWordTransitions(List<bool> arr, int s, int e) {
      var hasIntraWordTransition = false;
      for (var p = s; p + 1 < e; p++) {
        if (arr[p] != arr[p + 1] &&
            _wordCharRegex.hasMatch(slice[p]) &&
            _wordCharRegex.hasMatch(slice[p + 1])) {
          hasIntraWordTransition = true;
          break;
        }
      }
      if (hasIntraWordTransition) {
        arr.fillRange(s, e, false);
      }
    }

    for (final match in matchedTerms) {
      final s = match.start.clamp(0, len);
      final e = match.end.clamp(0, len);
      if (e <= s) continue;
      if (trackItalic) clearIntraWordTransitions(italicFlags, s, e);
      if (trackBold) clearIntraWordTransitions(boldFlags, s, e);
    }
  }

  var invertItalic = false;
  var effectiveItalicFlags = italicFlags;
  if (trackItalic && italicFlags.any((v) => v)) {
    final uprightFlags = List<bool>.generate(len, (i) => !italicFlags[i]);
    _sanitizeFlagArray(slice, uprightFlags, true);
    _bridgeWhitespaceGaps(slice, uprightFlags);
    if (_shouldInvertStyleChannel(slice, italicFlags, uprightFlags)) {
      invertItalic = true;
      effectiveItalicFlags = uprightFlags;
    }
  }

  var invertBold = false;
  var effectiveBoldFlags = boldFlags;
  if (trackBold && boldFlags.any((v) => v)) {
    final unboldFlags = List<bool>.generate(len, (i) => !boldFlags[i]);
    _sanitizeFlagArray(slice, unboldFlags, true);
    _bridgeWhitespaceGaps(slice, unboldFlags);
    if (_shouldInvertStyleChannel(slice, boldFlags, unboldFlags)) {
      invertBold = true;
      effectiveBoldFlags = unboldFlags;
    }
  }

  final hasActiveItalic =
      trackItalic && effectiveItalicFlags.any((v) => v);
  final hasActiveBold =
      trackBold && effectiveBoldFlags.any((v) => v);

  var coupledBoldToItalic = false;
  List<bool> emitItalicFlags = effectiveItalicFlags;
  List<bool> emitBoldFlags = effectiveBoldFlags;
  if (hasActiveItalic &&
      hasActiveBold &&
      !hasItalicCollision &&
      _boolListsEqual(effectiveItalicFlags, effectiveBoldFlags)) {
    coupledBoldToItalic = true;
    emitBoldFlags = List<bool>.filled(len, false);
  }

  final emitted = _emitNestedMarkers(
    slice: slice,
    boldFlags: emitBoldFlags,
    italicFlags: emitItalicFlags,
    boldOpen: inlineBoldWireOpen,
    boldClose: inlineBoldWireClose,
    italicOpen: inlineItalicWireOpen,
    italicClose: inlineItalicWireClose,
  );

  return (
    taggedText: emitted.text,
    hasItalicTags: emitted.usedItalic,
    hasBoldTags: emitted.usedBold,
    invertItalic: invertItalic && emitted.usedItalic,
    invertBold: invertBold && (emitted.usedBold || coupledBoldToItalic),
    coupledBoldToItalic: coupledBoldToItalic,
    wholeSliceItalic: wholeSliceItalic,
    wholeSliceBold: wholeSliceBold,
  );
}

/// Folds majority-styled wire-marked text (`「...」` and/or `『...』`) using
/// independent per-channel inversion and compound marker coupling.
({
  String text,
  bool invertItalic,
  bool invertBold,
  bool coupledBoldToItalic,
  bool hasItalicTags,
  bool hasBoldTags,
}) foldInvertedFormatWireMarkers(String wireText) {
  if (!_wireMarkerRegex.hasMatch(wireText)) {
    return (
      text: wireText,
      invertItalic: false,
      invertBold: false,
      coupledBoldToItalic: false,
      hasItalicTags: false,
      hasBoldTags: false,
    );
  }

  final chars = <String>[];
  final italicFlags = <bool>[];
  final boldFlags = <bool>[];
  var inItalic = false;
  var inBold = false;
  var seenItalicOpen = false;
  var seenBoldOpen = false;
  var balanced = true;
  for (var i = 0; i < wireText.length; i++) {
    final ch = wireText[i];
    if (ch == inlineItalicWireOpen) {
      if (inItalic) {
        balanced = false;
        break;
      }
      inItalic = true;
      seenItalicOpen = true;
    } else if (ch == inlineItalicWireClose) {
      if (!inItalic) {
        balanced = false;
        break;
      }
      inItalic = false;
    } else if (ch == inlineBoldWireOpen) {
      if (inBold) {
        balanced = false;
        break;
      }
      inBold = true;
      seenBoldOpen = true;
    } else if (ch == inlineBoldWireClose) {
      if (!inBold) {
        balanced = false;
        break;
      }
      inBold = false;
    } else {
      chars.add(ch);
      italicFlags.add(inItalic);
      boldFlags.add(inBold);
    }
  }
  if (!balanced ||
      inItalic ||
      inBold ||
      (!seenItalicOpen && !seenBoldOpen) ||
      chars.isEmpty) {
    return (
      text: wireText,
      invertItalic: false,
      invertBold: false,
      coupledBoldToItalic: false,
      hasItalicTags: seenItalicOpen,
      hasBoldTags: seenBoldOpen,
    );
  }

  final len = chars.length;
  final slice = chars.join();

  _sanitizeFlagArray(slice, italicFlags, seenItalicOpen);
  _sanitizeFlagArray(slice, boldFlags, seenBoldOpen);
  _bridgeWhitespaceGaps(slice, italicFlags);
  _bridgeWhitespaceGaps(slice, boldFlags);

  var invertItalic = false;
  var effectiveItalic = italicFlags;
  if (seenItalicOpen && italicFlags.any((v) => v)) {
    final uprightFlags = List<bool>.generate(len, (i) => !italicFlags[i]);
    _sanitizeFlagArray(slice, uprightFlags, true);
    _bridgeWhitespaceGaps(slice, uprightFlags);
    if (_shouldInvertStyleChannel(slice, italicFlags, uprightFlags)) {
      invertItalic = true;
      effectiveItalic = uprightFlags;
    }
  }

  var invertBold = false;
  var effectiveBold = boldFlags;
  if (seenBoldOpen && boldFlags.any((v) => v)) {
    final unboldFlags = List<bool>.generate(len, (i) => !boldFlags[i]);
    _sanitizeFlagArray(slice, unboldFlags, true);
    _bridgeWhitespaceGaps(slice, unboldFlags);
    if (_shouldInvertStyleChannel(slice, boldFlags, unboldFlags)) {
      invertBold = true;
      effectiveBold = unboldFlags;
    }
  }

  final hasActiveItalic = seenItalicOpen && effectiveItalic.any((v) => v);
  final hasActiveBold = seenBoldOpen && effectiveBold.any((v) => v);

  var coupledBoldToItalic = false;
  var emitItalic = effectiveItalic;
  var emitBold = effectiveBold;
  if (hasActiveItalic &&
      hasActiveBold &&
      _boolListsEqual(effectiveItalic, effectiveBold)) {
    coupledBoldToItalic = true;
    emitBold = List<bool>.filled(len, false);
  }

  if (!invertItalic && !invertBold && !coupledBoldToItalic) {
    final reemitted = _emitNestedMarkers(
      slice: slice,
      boldFlags: emitBold,
      italicFlags: emitItalic,
      boldOpen: inlineBoldWireOpen,
      boldClose: inlineBoldWireClose,
      italicOpen: inlineItalicWireOpen,
      italicClose: inlineItalicWireClose,
    );
    return (
      text: reemitted.text,
      invertItalic: false,
      invertBold: false,
      coupledBoldToItalic: false,
      hasItalicTags: reemitted.usedItalic,
      hasBoldTags: reemitted.usedBold,
    );
  }

  final emitted = _emitNestedMarkers(
    slice: slice,
    boldFlags: emitBold,
    italicFlags: emitItalic,
    boldOpen: inlineBoldWireOpen,
    boldClose: inlineBoldWireClose,
    italicOpen: inlineItalicWireOpen,
    italicClose: inlineItalicWireClose,
  );
  return (
    text: emitted.text,
    invertItalic: invertItalic && emitted.usedItalic,
    invertBold: invertBold && (emitted.usedBold || coupledBoldToItalic),
    coupledBoldToItalic: coupledBoldToItalic,
    hasItalicTags: emitted.usedItalic,
    hasBoldTags: emitted.usedBold,
  );
}

/// Backward-compatible wrapper around [foldInvertedFormatWireMarkers].
({String text, bool inverted}) foldInvertedItalicWireMarkers(String wireText) {
  final res = foldInvertedFormatWireMarkers(wireText);
  return (text: res.text, inverted: res.invertItalic);
}

/// Strips intra-word wire markers (`「」`/`『』`) when they split a matched
/// glossary term (used by PC Playground shorthand parity with App `#18`).
String stripIntraWordWireMarkersForMatchedTerms(
  String wireText,
  List<GlossaryTerm> terms,
) {
  if (!_wireMarkerRegex.hasMatch(wireText) || terms.isEmpty) {
    return wireText;
  }
  final plainBuf = StringBuffer();
  final plainToWire = <int>[];
  for (var i = 0; i < wireText.length; i++) {
    final ch = wireText[i];
    if (ch == inlineItalicWireOpen ||
        ch == inlineItalicWireClose ||
        ch == inlineBoldWireOpen ||
        ch == inlineBoldWireClose) {
      continue;
    }
    plainToWire.add(i);
    plainBuf.write(ch);
  }
  final plain = plainBuf.toString();
  if (plain.isEmpty) return wireText;
  final matches = TermMatcher().match(plain, terms);
  if (matches.isEmpty) return wireText;

  final dropIndices = <int>{};
  for (final m in matches) {
    if (m.start < 0 || m.end <= m.start || m.end > plainToWire.length) {
      continue;
    }
    final firstWireIdx = plainToWire[m.start];
    final lastWireIdx = plainToWire[m.end - 1];
    var hasIntraWordTransition = false;
    for (var i = firstWireIdx + 1; i < lastWireIdx; i++) {
      final ch = wireText[i];
      if (ch != inlineItalicWireOpen &&
          ch != inlineItalicWireClose &&
          ch != inlineBoldWireOpen &&
          ch != inlineBoldWireClose) {
        continue;
      }
      final prevNonMarker = i > firstWireIdx ? wireText[i - 1] : '';
      final nextNonMarker = i + 1 <= lastWireIdx ? wireText[i + 1] : '';
      if (prevNonMarker.isNotEmpty &&
          nextNonMarker.isNotEmpty &&
          _wordCharRegex.hasMatch(prevNonMarker) &&
          _wordCharRegex.hasMatch(nextNonMarker)) {
        hasIntraWordTransition = true;
        break;
      }
    }
    if (!hasIntraWordTransition) continue;

    var interiorItalicDelta = 0;
    var interiorBoldDelta = 0;
    var foundInteriorMarker = false;
    for (var i = firstWireIdx + 1; i < lastWireIdx; i++) {
      final ch = wireText[i];
      if (ch == inlineItalicWireOpen) {
        foundInteriorMarker = true;
        interiorItalicDelta++;
        dropIndices.add(i);
      } else if (ch == inlineItalicWireClose) {
        foundInteriorMarker = true;
        interiorItalicDelta--;
        dropIndices.add(i);
      } else if (ch == inlineBoldWireOpen) {
        foundInteriorMarker = true;
        interiorBoldDelta++;
        dropIndices.add(i);
      } else if (ch == inlineBoldWireClose) {
        foundInteriorMarker = true;
        interiorBoldDelta--;
        dropIndices.add(i);
      }
    }
    if (!foundInteriorMarker) continue;
    var right = lastWireIdx + 1;
    while (right < wireText.length &&
        (interiorItalicDelta > 0 || interiorBoldDelta > 0)) {
      final ch = wireText[right];
      if (ch == inlineItalicWireClose && interiorItalicDelta > 0) {
        dropIndices.add(right);
        interiorItalicDelta--;
        right++;
      } else if (ch == inlineBoldWireClose && interiorBoldDelta > 0) {
        dropIndices.add(right);
        interiorBoldDelta--;
        right++;
      } else {
        break;
      }
    }
    var left = firstWireIdx - 1;
    while (left >= 0 && (interiorItalicDelta < 0 || interiorBoldDelta < 0)) {
      final ch = wireText[left];
      if (ch == inlineItalicWireOpen && interiorItalicDelta < 0) {
        dropIndices.add(left);
        interiorItalicDelta++;
        left--;
      } else if (ch == inlineBoldWireOpen && interiorBoldDelta < 0) {
        dropIndices.add(left);
        interiorBoldDelta++;
        left--;
      } else {
        break;
      }
    }
  }
  if (dropIndices.isEmpty) return wireText;
  final out = StringBuffer();
  for (var i = 0; i < wireText.length; i++) {
    if (!dropIndices.contains(i)) {
      out.write(wireText[i]);
    }
  }
  return out.toString();
}

/// 严格校验模型输出中的单 token 分隔符（`「」`/`『』`）或兼容历史 `<i>`/`<b>` 标签：
/// - 合法的 `「…」`/`『…』` 会归一化为规范的 `<i>…</i>`/`<b>…</b>` 供缓存与渲染复用；
/// - `#8` 嵌套角括号还原：若原文含双引号且译文出现平衡的两层嵌套 `「…「…」…」`，
///   自动将外层 `「」` 还原为中文对话引号 `“”`，保留内层 `「」` 为 `<i>…</i>`；
/// - 任意破损、未闭合、错配或模型幻觉增生的标记都会安全剥离；
/// - 支持独立通道反相（`invertItalic`/`invertBold`）、多格式复合耦合（`coupledBoldToItalic`）
///   与整句风格继承（`wholeSliceItalic`/`wholeSliceBold`）。
({String text, bool valid, bool hadTags}) validateAndNormalizeInlineTags({
  required String translated,
  required bool expectItalic,
  required bool expectBold,
  bool invertItalic = false,
  bool invertBold = false,
  bool coupledBoldToItalic = false,
  bool wholeSliceItalic = false,
  bool wholeSliceBold = false,
  String sourceText = '',
}) {
  final hasWire = _wireMarkerRegex.hasMatch(translated);
  final hasHtml = translated.contains('<') || translated.contains('>');
  final needsTransform = invertItalic ||
      invertBold ||
      coupledBoldToItalic ||
      wholeSliceItalic ||
      wholeSliceBold;

  ({String text, bool valid, bool hadTags}) fallbackWrapped(String raw) {
    final cleaned = stripInlineFormatTags(stripWireInlineMarkers(raw)).trim();
    if (cleaned.isEmpty) {
      return (text: '', valid: false, hadTags: false);
    }
    final wrapBold = invertBold || wholeSliceBold;
    final wrapItalic = invertItalic || wholeSliceItalic;
    if (!wrapBold && !wrapItalic) {
      return (text: cleaned, valid: false, hadTags: false);
    }
    final wrapped = '${wrapBold ? '<b>' : ''}${wrapItalic ? '<i>' : ''}'
        '$cleaned'
        '${wrapItalic ? '</i>' : ''}${wrapBold ? '</b>' : ''}';
    return (text: wrapped, valid: false, hadTags: true);
  }

  if (!hasWire && !hasHtml) {
    final trimmed = translated.trim();
    if (needsTransform && trimmed.isNotEmpty) {
      if (invertItalic && expectItalic || invertBold && expectBold || coupledBoldToItalic) {
        return fallbackWrapped(trimmed);
      }
      if (wholeSliceItalic || wholeSliceBold) {
        final wrapBold = wholeSliceBold;
        final wrapItalic = wholeSliceItalic;
        final wrapped = '${wrapBold ? '<b>' : ''}${wrapItalic ? '<i>' : ''}'
            '$trimmed'
            '${wrapItalic ? '</i>' : ''}${wrapBold ? '</b>' : ''}';
        return (text: wrapped, valid: true, hadTags: true);
      }
    }
    return (text: trimmed, valid: true, hadTags: false);
  }

  String canonical;
  bool sawItalic = false;
  bool sawBold = false;
  bool validFormat = false;

  if (hasWire) {
    if (hasHtml) {
      return (invertItalic && expectItalic ||
              invertBold && expectBold ||
              wholeSliceItalic ||
              wholeSliceBold)
          ? fallbackWrapped(translated)
          : (
              text: stripInlineFormatTags(stripWireInlineMarkers(translated))
                  .trim(),
              valid: false,
              hadTags: false,
            );
    }
    final candidate = (expectItalic &&
            sourceText.isNotEmpty &&
            RegExp(r'["\u201C\u201D]').hasMatch(sourceText) &&
            translated.contains(inlineItalicWireOpen))
        ? _recoverNestedCornerQuotePairs(translated)
        : translated;
    final decoded = _decodeWireMarkersToCanonical(
      translated: candidate,
      expectItalic: expectItalic,
      expectBold: expectBold,
    );
    if (!decoded.valid) {
      return (invertItalic && expectItalic ||
              invertBold && expectBold ||
              wholeSliceItalic ||
              wholeSliceBold)
          ? fallbackWrapped(translated)
          : (
              text: stripWireInlineMarkers(translated).trim(),
              valid: false,
              hadTags: false,
            );
    }
    canonical = decoded.text;
    sawItalic = decoded.sawItalic;
    sawBold = decoded.sawBold;
    validFormat = true;
  } else {
    final decodedHtml = _validateLegacyHtmlInlineTags(
      translated: translated,
      expectItalic: expectItalic,
      expectBold: expectBold,
    );
    if (!decodedHtml.valid) {
      return (invertItalic && expectItalic ||
              invertBold && expectBold ||
              wholeSliceItalic ||
              wholeSliceBold)
          ? fallbackWrapped(translated)
          : (text: decodedHtml.text, valid: false, hadTags: false);
    }
    canonical = decodedHtml.text;
    sawItalic = decodedHtml.sawItalic;
    sawBold = decodedHtml.sawBold;
    validFormat = true;
  }

  if (needsTransform) {
    final missingRequiredInvertedItalic =
        (invertItalic || (coupledBoldToItalic && invertBold)) &&
            expectItalic &&
            !sawItalic;
    final missingRequiredInvertedBold =
        invertBold && !coupledBoldToItalic && expectBold && !sawBold;
    if (missingRequiredInvertedItalic || missingRequiredInvertedBold) {
      return fallbackWrapped(canonical);
    }
    final transformed = _transformCanonicalInlineTags(
      canonical,
      invertItalic: invertItalic,
      invertBold: invertBold,
      coupledBoldToItalic: coupledBoldToItalic,
      wholeSliceItalic: wholeSliceItalic,
      wholeSliceBold: wholeSliceBold,
    );
    return (
      text: transformed,
      valid: validFormat,
      hadTags: transformed.contains('<i>') || transformed.contains('<b>'),
    );
  }

  return (text: canonical, valid: validFormat, hadTags: sawItalic || sawBold);
}

/// Recovers dialogue quotes when Hy-MT3 emits nested `「…「…」…」`:
/// outer depth-1 pairs that strictly enclose a depth-2 pair become `“…”`,
/// while inner pairs and non-nested depth-1 pairs remain `「…」` (`<i>…</i>`).
String _recoverNestedCornerQuotePairs(String input) {
  final stack = <({int openIdx, int depth, bool hasChild})>[];
  final convertToDialogue = <int>{};
  var maxDepth = 0;

  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (ch == inlineItalicWireOpen) {
      final depth = stack.length + 1;
      if (depth > 2) return input;
      if (depth > maxDepth) maxDepth = depth;
      if (stack.isNotEmpty) {
        final parent = stack.removeLast();
        stack.add((
          openIdx: parent.openIdx,
          depth: parent.depth,
          hasChild: true,
        ));
      }
      stack.add((openIdx: i, depth: depth, hasChild: false));
    } else if (ch == inlineItalicWireClose) {
      if (stack.isEmpty) return input;
      final top = stack.removeLast();
      if (top.depth == 1 && top.hasChild) {
        convertToDialogue.add(top.openIdx);
        convertToDialogue.add(i);
      }
    }
  }

  if (stack.isNotEmpty || maxDepth != 2 || convertToDialogue.isEmpty) {
    return input;
  }

  final out = StringBuffer();
  for (var i = 0; i < input.length; i++) {
    if (convertToDialogue.contains(i)) {
      out.write(input[i] == inlineItalicWireOpen ? '\u201C' : '\u201D');
    } else {
      out.write(input[i]);
    }
  }
  return out.toString();
}

({String text, bool valid, bool sawItalic, bool sawBold})
    _decodeWireMarkersToCanonical({
  required String translated,
  required bool expectItalic,
  required bool expectBold,
}) {
  final stack = <({String tag, int openContentStart})>[];
  final out = StringBuffer();
  var sawItalic = false;
  var sawBold = false;

  for (var i = 0; i < translated.length; i++) {
    final ch = translated[i];
    if (ch == inlineItalicWireOpen || ch == inlineBoldWireOpen) {
      final tag = ch == inlineItalicWireOpen ? 'i' : 'b';
      if (tag == 'i' && !expectItalic) {
        return (text: '', valid: false, sawItalic: false, sawBold: false);
      }
      if (tag == 'b' && !expectBold) {
        return (text: '', valid: false, sawItalic: false, sawBold: false);
      }
      if (stack.any((e) => e.tag == tag)) {
        return (text: '', valid: false, sawItalic: false, sawBold: false);
      }
      if (tag == 'i') {
        sawItalic = true;
      } else {
        sawBold = true;
      }
      out.write('<$tag>');
      stack.add((tag: tag, openContentStart: out.length));
    } else if (ch == inlineItalicWireClose || ch == inlineBoldWireClose) {
      final tag = ch == inlineItalicWireClose ? 'i' : 'b';
      if (stack.isEmpty || stack.last.tag != tag) {
        return (text: '', valid: false, sawItalic: false, sawBold: false);
      }
      final top = stack.removeLast();
      final between = out.toString().substring(top.openContentStart);
      if (between.trim().isEmpty) {
        return (text: '', valid: false, sawItalic: false, sawBold: false);
      }
      out.write('</$tag>');
    } else {
      out.write(ch);
    }
  }

  if (stack.isNotEmpty) {
    return (text: '', valid: false, sawItalic: false, sawBold: false);
  }
  return (
    text: out.toString().trim(),
    valid: true,
    sawItalic: sawItalic,
    sawBold: sawBold,
  );
}

({String text, bool valid, bool sawItalic, bool sawBold})
    _validateLegacyHtmlInlineTags({
  required String translated,
  required bool expectItalic,
  required bool expectBold,
}) {
  final stack = <({String tag, int openContentStart})>[];
  final out = StringBuffer();
  var cursor = 0;
  var sawItalic = false;
  var sawBold = false;

  String failStrip() => stripInlineFormatTags(translated).trim();

  for (final m in _strictTagTokenRegex.allMatches(translated)) {
    if (m.start > cursor) {
      out.write(translated.substring(cursor, m.start));
    }
    final inner = m.group(1)!.trim();
    final lower = inner.toLowerCase();
    if (lower == 'i' || lower == 'b') {
      if (lower == 'i' && !expectItalic) {
        return (
          text: failStrip(),
          valid: false,
          sawItalic: false,
          sawBold: false,
        );
      }
      if (lower == 'b' && !expectBold) {
        return (
          text: failStrip(),
          valid: false,
          sawItalic: false,
          sawBold: false,
        );
      }
      if (stack.any((e) => e.tag == lower)) {
        return (
          text: failStrip(),
          valid: false,
          sawItalic: false,
          sawBold: false,
        );
      }
      if (lower == 'i') {
        sawItalic = true;
      } else {
        sawBold = true;
      }
      out.write('<$lower>');
      stack.add((tag: lower, openContentStart: out.length));
    } else if (lower == '/i' || lower == '/b') {
      final tagName = lower.substring(1);
      if (stack.isEmpty || stack.last.tag != tagName) {
        return (
          text: failStrip(),
          valid: false,
          sawItalic: false,
          sawBold: false,
        );
      }
      final top = stack.removeLast();
      final between = out.toString().substring(top.openContentStart);
      if (between.trim().isEmpty) {
        return (
          text: failStrip(),
          valid: false,
          sawItalic: false,
          sawBold: false,
        );
      }
      out.write('</$tagName>');
    } else {
      return (
        text: failStrip(),
        valid: false,
        sawItalic: false,
        sawBold: false,
      );
    }
    cursor = m.end;
  }

  if (cursor < translated.length) {
    final tail = translated.substring(cursor);
    if (tail.contains('<')) {
      return (
        text: failStrip(),
        valid: false,
        sawItalic: false,
        sawBold: false,
      );
    }
    out.write(tail);
  }

  if (stack.isNotEmpty) {
    return (
      text: failStrip(),
      valid: false,
      sawItalic: false,
      sawBold: false,
    );
  }

  return (
    text: out.toString().trim(),
    valid: true,
    sawItalic: sawItalic,
    sawBold: sawBold,
  );
}

void _trimBoundaryWhitespace(String plain, List<bool> flags) {
  final len = flags.length;
  var i = 0;
  while (i < len) {
    if (!flags[i]) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < len && flags[j]) {
      j++;
    }
    var lead = i;
    while (lead < j && plain[lead].trim().isEmpty) {
      flags[lead] = false;
      lead++;
    }
    var trail = j;
    while (trail > lead && plain[trail - 1].trim().isEmpty) {
      flags[trail - 1] = false;
      trail--;
    }
    i = j;
  }
}

/// 将规范 HTML 标签按通道反相、多格式耦合及整句风格继承还原为规范的 `<b>`/`<i>` HTML。
String _transformCanonicalInlineTags(
  String canonical, {
  required bool invertItalic,
  required bool invertBold,
  required bool coupledBoldToItalic,
  required bool wholeSliceItalic,
  required bool wholeSliceBold,
}) {
  final plainBuf = StringBuffer();
  final markedBoldList = <bool>[];
  final markedItalicList = <bool>[];
  var inBold = false;
  var inItalic = false;

  void appendText(String segment) {
    for (var i = 0; i < segment.length; i++) {
      plainBuf.write(segment[i]);
      markedBoldList.add(inBold);
      markedItalicList.add(inItalic);
    }
  }

  var cursor = 0;
  for (final m in _strictTagTokenRegex.allMatches(canonical)) {
    if (m.start > cursor) {
      appendText(canonical.substring(cursor, m.start));
    }
    final inner = m.group(1)!.trim().toLowerCase();
    if (inner == 'i') {
      inItalic = true;
    } else if (inner == '/i') {
      inItalic = false;
    } else if (inner == 'b') {
      inBold = true;
    } else if (inner == '/b') {
      inBold = false;
    }
    cursor = m.end;
  }
  if (cursor < canonical.length) {
    appendText(canonical.substring(cursor));
  }

  final plain = plainBuf.toString();
  final len = plain.length;
  if (len == 0) return '';

  final effectiveMarkedBold =
      coupledBoldToItalic ? List<bool>.from(markedItalicList) : markedBoldList;

  final realItalic = List<bool>.generate(
    len,
    (i) => wholeSliceItalic
        ? true
        : (invertItalic ? !markedItalicList[i] : markedItalicList[i]),
  );
  final realBold = List<bool>.generate(
    len,
    (i) => wholeSliceBold
        ? true
        : (invertBold ? !effectiveMarkedBold[i] : effectiveMarkedBold[i]),
  );

  if (invertItalic || wholeSliceItalic) {
    _trimBoundaryWhitespace(plain, realItalic);
  }
  if (invertBold || wholeSliceBold) {
    _trimBoundaryWhitespace(plain, realBold);
  }

  final emitted = _emitNestedMarkers(
    slice: plain,
    boldFlags: realBold,
    italicFlags: realItalic,
    boldOpen: '<b>',
    boldClose: '</b>',
    italicOpen: '<i>',
    italicClose: '</i>',
  );
  return emitted.text.trim();
}

/// 将已校验的 `<i>`/`<b>` 标签文本解析为纯文本与局部 [TranslationFormatSpan] 列表。
({String plainText, List<TranslationFormatSpan> spans}) parseInlineFormatTags(
  String text,
) {
  if (!text.contains('<')) {
    return (plainText: text, spans: const <TranslationFormatSpan>[]);
  }
  final checked = validateAndNormalizeInlineTags(
    translated: text,
    expectItalic: true,
    expectBold: true,
  );
  if (!checked.valid) {
    return (plainText: checked.text, spans: const <TranslationFormatSpan>[]);
  }
  final source = checked.text;
  final buffer = StringBuffer();
  final rawSpans = <TranslationFormatSpan>[];
  var boldDepth = 0;
  var italicDepth = 0;
  int? italicStart;
  int? boldStart;

  var cursor = 0;
  for (final m in _strictTagTokenRegex.allMatches(source)) {
    if (m.start > cursor) {
      buffer.write(source.substring(cursor, m.start));
    }
    final inner = m.group(1)!.trim().toLowerCase();
    if (inner == 'i') {
      if (italicDepth == 0) italicStart = buffer.length;
      italicDepth++;
    } else if (inner == '/i') {
      italicDepth = (italicDepth - 1).clamp(0, 100);
      if (italicDepth == 0 &&
          italicStart != null &&
          buffer.length > italicStart) {
        rawSpans.add(
          TranslationFormatSpan(
            start: italicStart,
            end: buffer.length,
            flags: const TranslationStyleFlags(italic: true),
          ),
        );
        italicStart = null;
      }
    } else if (inner == 'b') {
      if (boldDepth == 0) boldStart = buffer.length;
      boldDepth++;
    } else if (inner == '/b') {
      boldDepth = (boldDepth - 1).clamp(0, 100);
      if (boldDepth == 0 && boldStart != null && buffer.length > boldStart) {
        rawSpans.add(
          TranslationFormatSpan(
            start: boldStart,
            end: buffer.length,
            flags: const TranslationStyleFlags(bold: true),
          ),
        );
        boldStart = null;
      }
    }
    cursor = m.end;
  }
  if (cursor < source.length) {
    buffer.write(source.substring(cursor));
  }
  return (
    plainText: buffer.toString(),
    spans: List<TranslationFormatSpan>.unmodifiable(rawSpans),
  );
}
