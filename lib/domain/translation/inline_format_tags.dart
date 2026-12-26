import '../glossary/glossary_term.dart';
import '../glossary/term_matcher.dart';
import '../reader/epub/epub_document.dart';
import '../reader/translation/translation_rich_text.dart';

const String inlineItalicWireOpen = '「';
const String inlineItalicWireClose = '」';
const String inlineBoldWireOpen = '『';
const String inlineBoldWireClose = '』';
const String inlineTagWireVersion = 'corner_v1';

final RegExp _anyInlineTagRegex = RegExp(
  r'</?(?:[ibIB]|s\d+)\b[^>]*>',
  caseSensitive: false,
);
final RegExp _wireMarkerRegex = RegExp(r'[「」『』]');
final RegExp _strictTagTokenRegex = RegExp(r'<([^<>]*)>');
final RegExp _wordCharRegex = RegExp(r'[A-Za-z0-9\u4e00-\u9fff]');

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

/// 为单个英文句子注入轻量单 token 分隔符（斜体 `「…」` / 粗体 `『…』`）。
///
/// 规则：
/// - 忽略 `inline.isFirstLetter`（章首首字母放大/加粗不作为重点词强调）；
/// - 若整句所有实词均同为斜体（或均同为粗体），不加该类标记（交由整句样式继承）；
/// - 碰撞保护：原文若已含 `「`/`」` 则跳过斜体标记，若已含 `『`/`』` 则跳过粗体标记；
/// - 反相斜体折叠：当整句绝大多数为斜体、仅少数词语还原为正体时，设置 `invertItalic = true`，
///   改为只用一对 `「…」` 包裹少数正体强调词，大幅降低模型标注复杂度。
({String taggedText, bool hasItalicTags, bool hasBoldTags, bool invertItalic})
    injectInlineFormatTags({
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
    );
  }

  final hasItalicCollision =
      slice.contains(inlineItalicWireOpen) ||
      slice.contains(inlineItalicWireClose);
  final hasBoldCollision =
      slice.contains(inlineBoldWireOpen) ||
      slice.contains(inlineBoldWireClose);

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
    );
  }

  // Zero out punctuation-only or whitespace-only styled spans so Hy-MT3 stays focused.
  void sanitizeFlagArray(List<bool> arr, bool enabled) {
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

  // Bridge whitespace-only gaps strictly between two active styled runs
  // (e.g. `「How」 「did I get here?」`) into one contiguous span.
  void bridgeWhitespaceGaps(List<bool> arr) {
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

  int countWordSpans(List<bool> arr) {
    var count = 0;
    var i = 0;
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

  int countWordChars(List<bool> arr) {
    var count = 0;
    for (var i = 0; i < len; i++) {
      if (arr[i] && _wordCharRegex.hasMatch(slice[i])) {
        count++;
      }
    }
    return count;
  }

  sanitizeFlagArray(italicFlags, trackItalic);
  sanitizeFlagArray(boldFlags, trackBold);
  bridgeWhitespaceGaps(italicFlags);
  bridgeWhitespaceGaps(boldFlags);

  // #18 Intra-word italic/bold glossary protection: only clear markers when
  // a style transition occurs strictly inside a single word (no whitespace
  // separating the styled and unstyled sides, e.g. `<i>Star</i>Clan`).
  // Whole-word upright/italic contrasts inside space-separated multi-word
  // phrases (e.g. `<i>Isn't she a</i> warrior <i>apprentice now?</i>`) must
  // stay intact so inverted-italic folding works accurately.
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
    sanitizeFlagArray(uprightFlags, true);
    bridgeWhitespaceGaps(uprightFlags);
    final italicSpanCount = countWordSpans(italicFlags);
    final uprightSpanCount = countWordSpans(uprightFlags);
    final italicWordChars = countWordChars(italicFlags);
    final uprightWordChars = countWordChars(uprightFlags);
    if (uprightSpanCount > 0 &&
        (uprightSpanCount < italicSpanCount ||
            (uprightSpanCount == italicSpanCount &&
                italicWordChars >= uprightWordChars * 2))) {
      invertItalic = true;
      effectiveItalicFlags = uprightFlags;
    }
  }

  final out = StringBuffer();
  var usedItalic = false;
  var usedBold = false;
  var idx = 0;
  while (idx < len) {
    final b = boldFlags[idx];
    final it = effectiveItalicFlags[idx];
    var next = idx + 1;
    while (next < len &&
        boldFlags[next] == b &&
        effectiveItalicFlags[next] == it) {
      next++;
    }
    final part = slice.substring(idx, next);
    if (!b && !it) {
      out.write(part);
    } else {
      if (b) {
        out.write(inlineBoldWireOpen);
        usedBold = true;
      }
      if (it) {
        out.write(inlineItalicWireOpen);
        usedItalic = true;
      }
      out.write(part);
      if (it) out.write(inlineItalicWireClose);
      if (b) out.write(inlineBoldWireClose);
    }
    idx = next;
  }

  return (
    taggedText: out.toString(),
    hasItalicTags: usedItalic,
    hasBoldTags: usedBold,
    invertItalic: invertItalic && usedItalic,
  );
}

/// Folds majority-italic wire-marked text (`「...」`) into inverted upright
/// emphasis markers (e.g. `「Isn't she a」 warrior 「apprentice now?」` ->
/// `Isn't she a 「warrior」 apprentice now?`, `inverted: true`).
({String text, bool inverted}) foldInvertedItalicWireMarkers(String wireText) {
  if (!wireText.contains(inlineItalicWireOpen) ||
      !wireText.contains(inlineItalicWireClose)) {
    return (text: wireText, inverted: false);
  }

  // Parse non-italic-marker characters along with italic & bold flags.
  final chars = <String>[];
  final italicFlags = <bool>[];
  final boldFlags = <bool>[];
  var inItalic = false;
  var inBold = false;
  var seenItalicOpen = false;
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
  if (!balanced || inItalic || inBold || !seenItalicOpen || chars.isEmpty) {
    return (text: wireText, inverted: false);
  }

  final len = chars.length;
  final slice = chars.join();

  void sanitizeFlagArray(List<bool> arr) {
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

  void bridgeWhitespaceGaps(List<bool> arr) {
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

  int countWordSpans(List<bool> arr) {
    var count = 0;
    var i = 0;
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

  int countWordChars(List<bool> arr) {
    var count = 0;
    for (var i = 0; i < len; i++) {
      if (arr[i] && _wordCharRegex.hasMatch(slice[i])) count++;
    }
    return count;
  }

  sanitizeFlagArray(italicFlags);
  bridgeWhitespaceGaps(italicFlags);
  final uprightFlags = List<bool>.generate(len, (i) => !italicFlags[i]);
  sanitizeFlagArray(uprightFlags);
  bridgeWhitespaceGaps(uprightFlags);

  final italicSpanCount = countWordSpans(italicFlags);
  final uprightSpanCount = countWordSpans(uprightFlags);
  final italicWordChars = countWordChars(italicFlags);
  final uprightWordChars = countWordChars(uprightFlags);
  final shouldInvert = uprightSpanCount > 0 &&
      (uprightSpanCount < italicSpanCount ||
          (uprightSpanCount == italicSpanCount &&
              italicWordChars >= uprightWordChars * 2));
  if (!shouldInvert) {
    return (text: wireText, inverted: false);
  }

  final out = StringBuffer();
  var idx = 0;
  while (idx < len) {
    final b = boldFlags[idx];
    final it = uprightFlags[idx];
    var next = idx + 1;
    while (next < len && boldFlags[next] == b && uprightFlags[next] == it) {
      next++;
    }
    final part = slice.substring(idx, next);
    if (!b && !it) {
      out.write(part);
    } else {
      if (b) out.write(inlineBoldWireOpen);
      if (it) out.write(inlineItalicWireOpen);
      out.write(part);
      if (it) out.write(inlineItalicWireClose);
      if (b) out.write(inlineBoldWireClose);
    }
    idx = next;
  }
  return (text: out.toString(), inverted: true);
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
    // Skip multi-word phrases whose markers only sit at whole-word boundaries
    // separated by whitespace (e.g. `「Isn't she a」 warrior 「apprentice now?」`).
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
    // Also remove immediately adjacent closing/opening boundary markers paired
    // with an interior marker (e.g. `Word「part」` -> `Wordpart`).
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
/// - 若 `invertItalic` 为真，会将译文中标记出的正体强调词反相还原为「其余部分斜体、被标词语正体」；
///   若反相场景下模型丢失/损坏标记，则保守回退整句斜体 `<i>…</i>`。
({String text, bool valid, bool hadTags}) validateAndNormalizeInlineTags({
  required String translated,
  required bool expectItalic,
  required bool expectBold,
  bool invertItalic = false,
  String sourceText = '',
}) {
  final hasWire = _wireMarkerRegex.hasMatch(translated);
  final hasHtml = translated.contains('<') || translated.contains('>');

  ({String text, bool valid, bool hadTags}) fallbackInverted(String raw) {
    final cleaned = stripInlineFormatTags(stripWireInlineMarkers(raw)).trim();
    if (cleaned.isEmpty) {
      return (text: '', valid: false, hadTags: false);
    }
    return (text: '<i>$cleaned</i>', valid: false, hadTags: true);
  }

  if (!hasWire && !hasHtml) {
    final trimmed = translated.trim();
    if (invertItalic && expectItalic && trimmed.isNotEmpty) {
      return (text: '<i>$trimmed</i>', valid: false, hadTags: true);
    }
    return (text: trimmed, valid: true, hadTags: false);
  }

  String canonical;
  bool sawItalic = false;
  bool sawBold = false;
  bool validFormat = false;

  if (hasWire) {
    if (hasHtml) {
      // Mixing raw HTML angle brackets with wire markers fails strict check.
      return invertItalic && expectItalic
          ? fallbackInverted(translated)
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
      return invertItalic && expectItalic
          ? fallbackInverted(translated)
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
      return invertItalic && expectItalic
          ? fallbackInverted(translated)
          : (text: decodedHtml.text, valid: false, hadTags: false);
    }
    canonical = decodedHtml.text;
    sawItalic = decodedHtml.sawItalic;
    sawBold = decodedHtml.sawBold;
    validFormat = true;
  }

  if (invertItalic && expectItalic) {
    if (!sawItalic) {
      return fallbackInverted(canonical);
    }
    final inverted = _invertItalicCanonicalTags(canonical);
    return (text: inverted, valid: validFormat, hadTags: true);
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
      // Any unknown XML/HTML tag like <s1> or <i class=...> fails strict validation.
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

/// 将规范 HTML 标签中的 `<i>` 区间反相：原本标出的 `<i>` 变为正体，其余非空白区间变为 `<i>`。
String _invertItalicCanonicalTags(String canonical) {
  final plainBuf = StringBuffer();
  final boldList = <bool>[];
  final markedItalicList = <bool>[];
  var inBold = false;
  var inItalic = false;

  void appendText(String segment) {
    for (var i = 0; i < segment.length; i++) {
      plainBuf.write(segment[i]);
      boldList.add(inBold);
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

  final realItalic = List<bool>.generate(len, (i) => !markedItalicList[i]);
  // Trim leading/trailing whitespace inside every italic run so we never emit `<i> </i>`.
  var i = 0;
  while (i < len) {
    if (!realItalic[i]) {
      i++;
      continue;
    }
    var j = i + 1;
    while (j < len && realItalic[j]) {
      j++;
    }
    var lead = i;
    while (lead < j && plain[lead].trim().isEmpty) {
      realItalic[lead] = false;
      lead++;
    }
    var trail = j;
    while (trail > lead && plain[trail - 1].trim().isEmpty) {
      realItalic[trail - 1] = false;
      trail--;
    }
    i = j;
  }

  final out = StringBuffer();
  var idx = 0;
  while (idx < len) {
    final b = boldList[idx];
    final it = realItalic[idx];
    var next = idx + 1;
    while (next < len && boldList[next] == b && realItalic[next] == it) {
      next++;
    }
    final part = plain.substring(idx, next);
    if (!b && !it) {
      out.write(part);
    } else {
      if (b) out.write('<b>');
      if (it) out.write('<i>');
      out.write(part);
      if (it) out.write('</i>');
      if (b) out.write('</b>');
    }
    idx = next;
  }
  return out.toString().trim();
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
