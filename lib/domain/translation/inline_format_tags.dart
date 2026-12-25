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

/// 严格校验模型输出中的单 token 分隔符（`「」`/`『』`）或兼容历史 `<i>`/`<b>` 标签：
/// - 合法的 `「…」`/`『…』` 会归一化为规范的 `<i>…</i>`/`<b>…</b>` 供缓存与渲染复用；
/// - 任意破损、未闭合、错配或模型幻觉增生的标记都会安全剥离；
/// - 若 `invertItalic` 为真，会将译文中标记出的正体强调词反相还原为「其余部分斜体、被标词语正体」；
///   若反相场景下模型丢失/损坏标记，则保守回退整句斜体 `<i>…</i>`。
({String text, bool valid, bool hadTags}) validateAndNormalizeInlineTags({
  required String translated,
  required bool expectItalic,
  required bool expectBold,
  bool invertItalic = false,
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
    final decoded = _decodeWireMarkersToCanonical(
      translated: translated,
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
