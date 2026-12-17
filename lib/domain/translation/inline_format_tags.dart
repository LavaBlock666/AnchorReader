import '../reader/epub_document.dart';
import '../reader/translation_rich_text.dart';

final RegExp _anyInlineTagRegex = RegExp(
  r'</?(?:[ibIB]|s\d+)\b[^>]*>',
  caseSensitive: false,
);
final RegExp _strictTagTokenRegex = RegExp(r'<([^<>]*)>');
final RegExp _wordCharRegex = RegExp(r'[A-Za-z0-9\u4e00-\u9fff]');

/// 快速剥离句内局部格式标签（与残留模型标记），保证高度测量、复制和纯文本兜底绝不漏出标签。
String stripInlineFormatTags(String text) {
  if (!text.contains('<')) return text;
  return text.replaceAll(_anyInlineTagRegex, '');
}

/// 为单个英文句子注入轻量 `<i>…</i>` / `<b>…</b>` 局部强调标签（P2.6）。
///
/// 规则：
/// - 忽略 `inline.isFirstLetter`（章首首字母放大/加粗不作为重点词强调）；
/// - 若整句所有实词均同为斜体（或均同为粗体），不加该类标签（交由 P2.2 整句样式继承）；
/// - 仅对包含字母/数字的局部片段加标签，并把前导/尾随空白留在标签外。
({String taggedText, bool hasItalicTags, bool hasBoldTags})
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
    return (taggedText: slice, hasItalicTags: false, hasBoldTags: false);
  }

  final trackItalic = !allWordsItalic && italicFlags.any((v) => v);
  final trackBold = !allWordsBold && boldFlags.any((v) => v);
  if (!trackItalic && !trackBold) {
    return (taggedText: slice, hasItalicTags: false, hasBoldTags: false);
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
        trail--;
        arr[trail] = false;
      }
      final sub = lead < trail ? slice.substring(lead, trail) : '';
      if (!_wordCharRegex.hasMatch(sub)) {
        arr.fillRange(lead, trail, false);
      }
      i = j;
    }
  }

  sanitizeFlagArray(italicFlags, trackItalic);
  sanitizeFlagArray(boldFlags, trackBold);

  // Bridge whitespace-only gaps strictly between two active styled runs
  // (e.g. `<i>How</i> <i>did I get here?</i>`) into one contiguous tag span.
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

  bridgeWhitespaceGaps(italicFlags);
  bridgeWhitespaceGaps(boldFlags);

  final out = StringBuffer();
  var usedItalic = false;
  var usedBold = false;
  var idx = 0;
  while (idx < len) {
    final b = boldFlags[idx];
    final it = italicFlags[idx];
    var next = idx + 1;
    while (next < len && boldFlags[next] == b && italicFlags[next] == it) {
      next++;
    }
    final part = slice.substring(idx, next);
    if (!b && !it) {
      out.write(part);
    } else {
      if (b) {
        out.write('<b>');
        usedBold = true;
      }
      if (it) {
        out.write('<i>');
        usedItalic = true;
      }
      out.write(part);
      if (it) out.write('</i>');
      if (b) out.write('</b>');
    }
    idx = next;
  }

  return (
    taggedText: out.toString(),
    hasItalicTags: usedItalic,
    hasBoldTags: usedBold,
  );
}

/// 严格校验模型输出中的 `<i>…</i>` / `<b>…</b>` 配对与期望类型：
/// 任意破损、未闭合、错配或模型幻觉增生的标签都会被整体安全剥离并回退纯文本。
({String text, bool valid, bool hadTags}) validateAndNormalizeInlineTags({
  required String translated,
  required bool expectItalic,
  required bool expectBold,
}) {
  if (!translated.contains('<') && !translated.contains('>')) {
    return (text: translated.trim(), valid: true, hadTags: false);
  }

  final stack = <({String tag, int openContentStart})>[];
  final out = StringBuffer();
  var cursor = 0;
  var sawTag = false;

  String failStrip() => stripInlineFormatTags(translated).trim();

  for (final m in _strictTagTokenRegex.allMatches(translated)) {
    if (m.start > cursor) {
      out.write(translated.substring(cursor, m.start));
    }
    final inner = m.group(1)!.trim();
    final lower = inner.toLowerCase();
    if (lower == 'i' || lower == 'b') {
      if (lower == 'i' && !expectItalic) {
        return (text: failStrip(), valid: false, hadTags: false);
      }
      if (lower == 'b' && !expectBold) {
        return (text: failStrip(), valid: false, hadTags: false);
      }
      if (stack.any((e) => e.tag == lower)) {
        return (text: failStrip(), valid: false, hadTags: false);
      }
      sawTag = true;
      out.write('<$lower>');
      stack.add((tag: lower, openContentStart: out.length));
    } else if (lower == '/i' || lower == '/b') {
      final tagName = lower.substring(1);
      if (stack.isEmpty || stack.last.tag != tagName) {
        return (text: failStrip(), valid: false, hadTags: false);
      }
      final top = stack.removeLast();
      final between = out.toString().substring(top.openContentStart);
      if (between.trim().isEmpty) {
        return (text: failStrip(), valid: false, hadTags: false);
      }
      out.write('</$tagName>');
    } else {
      // Any unknown XML/HTML tag like <s1> or <i class=...> fails strict validation.
      return (text: failStrip(), valid: false, hadTags: false);
    }
    cursor = m.end;
  }

  if (cursor < translated.length) {
    final tail = translated.substring(cursor);
    if (tail.contains('<')) {
      return (text: failStrip(), valid: false, hadTags: false);
    }
    out.write(tail);
  }

  if (stack.isNotEmpty) {
    return (text: failStrip(), valid: false, hadTags: false);
  }

  final normalized = out.toString().trim();
  return (text: normalized, valid: true, hadTags: sawTag);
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
      if (italicDepth == 0 && italicStart != null && buffer.length > italicStart) {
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
