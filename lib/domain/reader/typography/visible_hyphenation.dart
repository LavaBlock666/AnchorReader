import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import '../epub/epub_document.dart';
import 'first_line_indent.dart';
import 'hyphenator.dart';

final LinkedHashMap<String, String> _visibleHyphenCache =
    LinkedHashMap<String, String>();
const int _maxVisibleHyphenCache = 2048;

bool _isWordCharCode(int code) =>
    (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A);

bool _isSoftOrWordCharCode(int code) =>
    _isWordCharCode(code) || code == 0x00AD;

/// Resolves soft-hyphen (`\u00AD`) breaks in [candidateText] against the actual
/// line breaks laid out for [maxWidth] and converts only the line breaks that
/// actually split a word into explicit [syntheticHyphenMarker] (`-\u200B`) so
/// Android/Flutter always draws a visible hyphen glyph while keeping original
/// offset mapping lossless.
///
/// Guardrails (P3.2 #25):
/// - Matches the render `Text.rich` `textScaler` and floors `maxWidth` to 0.1px
///   in the cache key so a wider layout is never reused for a narrower slot.
/// - Requires the trailing fragment + `-` to fit inside `maxWidth - 0.5`.
/// - Verifies after insertion that the break line still ends with `-\u200B` and
///   that the following line never starts with an orphaned `-`; otherwise strips
///   soft hyphens from that word so the whole word wraps cleanly.
String materializeVisibleHyphens({
  required String origText,
  required String candidateText,
  required TextStyle style,
  required double maxWidth,
  TextAlign textAlign = TextAlign.start,
  TextScaler textScaler = TextScaler.noScaling,
  double firstLineIndentEm = 0,
  List<EpubInline> inlines = const <EpubInline>[],
  FontWeight boldFontWeight = FontWeight.bold,
  List<FontVariation>? boldFontVariations,
  bool preserveFirstLetterStyle = true,
}) {
  if (!candidateText.contains(softHyphen) ||
      !maxWidth.isFinite ||
      maxWidth <= 20) {
    return candidateText.contains(softHyphen) ? origText : candidateText;
  }

  final inlineSig = inlines.isEmpty
      ? 0
      : Object.hashAll(
          inlines.map(
            (i) => Object.hash(
              i.text.length,
              i.effectiveBold(preserveFirstLetter: preserveFirstLetterStyle),
              i.italic,
              i.effectiveFontScale(
                preserveFirstLetter: preserveFirstLetterStyle,
              ),
            ),
          ),
        );
  final scaledSample = textScaler.scale(100.0).round();
  final cacheKey = Object.hash(
    candidateText,
    (maxWidth * 10).floor(),
    scaledSample,
    style.fontSize,
    style.fontWeight,
    style.fontStyle,
    style.fontFamily,
    style.height,
    style.letterSpacing,
    style.wordSpacing,
    textAlign,
    firstLineIndentEm,
    boldFontWeight,
    preserveFirstLetterStyle,
    inlineSig,
  ).toString();
  final cached = _visibleHyphenCache.remove(cacheKey);
  if (cached != null) {
    _visibleHyphenCache[cacheKey] = cached;
    return cached;
  }

  final fontSize = style.fontSize ?? 18.0;
  final indentChars = firstLineIndentCodeUnits(firstLineIndentEm);
  final placeholders =
      firstLineIndentPlaceholderDimensions(firstLineIndentEm, fontSize);

  var working = candidateText;
  var lineIdx = 0;
  final maxIterations = working.length + 8;

  TextPainter? painter;
  var metrics = const <LineMetrics>[];
  var y = 0.0;

  TextPainter layoutText(String textToMeasure) {
    final built = _buildSpan(
      origText: origText,
      displayText: textToMeasure,
      style: style,
      firstLineIndentEm: firstLineIndentEm,
      inlines: inlines,
      boldFontWeight: boldFontWeight,
      boldFontVariations: boldFontVariations,
      preserveFirstLetterStyle: preserveFirstLetterStyle,
    );
    final p = TextPainter(
      text: built,
      textAlign: textAlign,
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: null,
    );
    if (placeholders.isNotEmpty) {
      p.setPlaceholderDimensions(placeholders);
    }
    p.layout(maxWidth: maxWidth);
    return p;
  }

  String stripSoftHyphensInWord(String text, int anchorIdx) {
    var wStart = anchorIdx.clamp(0, text.length);
    while (wStart > 0 && _isSoftOrWordCharCode(text.codeUnitAt(wStart - 1))) {
      wStart--;
    }
    var wEnd = anchorIdx.clamp(0, text.length);
    while (wEnd < text.length && _isSoftOrWordCharCode(text.codeUnitAt(wEnd))) {
      wEnd++;
    }
    final cleanedWord = text.substring(wStart, wEnd).replaceAll(softHyphen, '');
    return '${text.substring(0, wStart)}$cleanedWord${text.substring(wEnd)}';
  }

  bool verifyBreakPlacement(TextPainter p, int checkLineIdx) {
    final m = p.computeLineMetrics();
    if (checkLineIdx >= m.length) return false;
    final plain = p.text!.toPlainText(includePlaceholders: false);
    var cy = 0.0;
    for (var k = 0; k < checkLineIdx; k++) {
      cy += m[k].height;
    }
    final pos = p.getPositionForOffset(Offset(0, cy + m[checkLineIdx].height / 2));
    final range = p.getLineBoundary(pos);
    final s = (range.start - indentChars).clamp(0, plain.length);
    final e = (range.end - indentChars).clamp(s, plain.length);
    final lineText = plain.substring(s, e).trimRight();
    final endsWithHyphen =
        lineText.endsWith(syntheticHyphenMarker) || lineText.endsWith('-');
    if (!endsWithHyphen) return false;
    if (checkLineIdx + 1 < m.length) {
      final nextY = cy + m[checkLineIdx].height + m[checkLineIdx + 1].height / 2;
      final nextPos = p.getPositionForOffset(Offset(0, nextY));
      final nextRange = p.getLineBoundary(nextPos);
      final ns = (nextRange.start - indentChars).clamp(0, plain.length);
      final ne = (nextRange.end - indentChars).clamp(ns, plain.length);
      final nextLine = plain
          .substring(ns, ne)
          .replaceFirst(RegExp(r'^[\u200B\s]+'), '');
      if (nextLine.startsWith('-')) return false;
    }
    return true;
  }

  try {
    for (var iter = 0; iter < maxIterations; iter++) {
      if (painter == null) {
        painter = layoutText(working);
        metrics = painter.computeLineMetrics();
        y = 0.0;
        for (var k = 0; k < lineIdx && k < metrics.length; k++) {
          y += metrics[k].height;
        }
      }
      if (lineIdx >= metrics.length - 1) break;

      final lineHeight = metrics[lineIdx].height;
      final pos = painter.getPositionForOffset(
        Offset(0, y + lineHeight / 2),
      );
      final range = painter.getLineBoundary(pos);
      final dStart = (range.start - indentChars).clamp(0, working.length);
      final dEnd = (range.end - indentChars).clamp(dStart, working.length);

      final breakHyphenIdx = _findSoftHyphenBreakIndex(working, dStart, dEnd);
      if (breakHyphenIdx == null) {
        y += lineHeight;
        lineIdx++;
        continue;
      }

      // Check if adding a visible '-' at breakHyphenIdx fits inside maxWidth - 0.5;
      // if not, step back to the previous soft hyphen inside the same trailing
      // word fragment. If none fit, strip soft hyphens in that word and let it
      // wrap intact onto the next line rather than risking an orphaned '-'.
      int? chosenIdx;
      int? probe = breakHyphenIdx;
      while (probe != null) {
        if (_lineWithHyphenFits(
          origText: origText,
          working: working,
          lineStart: dStart,
          breakIdx: probe,
          style: style,
          maxWidth: maxWidth,
          textScaler: textScaler,
          inlines: inlines,
          boldFontWeight: boldFontWeight,
          boldFontVariations: boldFontVariations,
          indentPlaceholder: lineIdx == 0 ? placeholders : const [],
          preserveFirstLetterStyle: preserveFirstLetterStyle,
        )) {
          chosenIdx = probe;
          break;
        }
        probe = _findPreviousSoftHyphenInWord(working, dStart, probe);
      }

      if (chosenIdx == null) {
        working = stripSoftHyphensInWord(working, breakHyphenIdx);
        painter.dispose();
        painter = null;
        continue;
      }

      // Lock this break as visible `-\u200B` and drop any unused soft hyphens
      // earlier on the finalized line.
      final beforeLine = working.substring(0, dStart);
      final linePrefix =
          working.substring(dStart, chosenIdx).replaceAll(softHyphen, '');
      final afterBreak = working.substring(chosenIdx + 1);
      final candidateWorking =
          '$beforeLine$linePrefix$syntheticHyphenMarker$afterBreak';

      final verifyPainter = layoutText(candidateWorking);
      final valid = verifyBreakPlacement(verifyPainter, lineIdx);
      if (!valid) {
        verifyPainter.dispose();
        working = stripSoftHyphensInWord(working, breakHyphenIdx);
        painter.dispose();
        painter = null;
        continue;
      }

      painter.dispose();
      working = candidateWorking;
      painter = verifyPainter;
      metrics = painter.computeLineMetrics();
      y = 0.0;
      for (var k = 0; k <= lineIdx && k < metrics.length; k++) {
        y += metrics[k].height;
      }
      lineIdx++;
    }
  } finally {
    painter?.dispose();
  }

  final finalized = working.replaceAll(softHyphen, '');
  _visibleHyphenCache[cacheKey] = finalized;
  if (_visibleHyphenCache.length > _maxVisibleHyphenCache) {
    _visibleHyphenCache.remove(_visibleHyphenCache.keys.first);
  }
  return finalized;
}

int? _findSoftHyphenBreakIndex(String text, int lineStart, int lineEnd) {
  if (lineEnd <= lineStart || lineEnd >= text.length) return null;
  int? candidate;
  if (lineEnd > lineStart && text.codeUnitAt(lineEnd - 1) == 0x00AD) {
    candidate = lineEnd - 1;
  } else if (text.codeUnitAt(lineEnd) == 0x00AD) {
    candidate = lineEnd;
  }
  if (candidate == null) return null;

  var before = candidate - 1;
  while (before >= lineStart && text.codeUnitAt(before) == 0x00AD) {
    before--;
  }
  var after = candidate + 1;
  while (after < text.length && text.codeUnitAt(after) == 0x00AD) {
    after++;
  }
  if (before < lineStart || after >= text.length) return null;
  if (!_isWordCharCode(text.codeUnitAt(before)) ||
      !_isWordCharCode(text.codeUnitAt(after))) {
    return null;
  }
  return candidate;
}

int? _findPreviousSoftHyphenInWord(String text, int lineStart, int idx) {
  for (var i = idx - 1; i > lineStart; i--) {
    final code = text.codeUnitAt(i);
    if (code == 0x00AD) return i;
    if (!_isWordCharCode(code)) return null;
  }
  return null;
}

bool _lineWithHyphenFits({
  required String origText,
  required String working,
  required int lineStart,
  required int breakIdx,
  required TextStyle style,
  required double maxWidth,
  required TextScaler textScaler,
  required List<EpubInline> inlines,
  required FontWeight boldFontWeight,
  required List<FontVariation>? boldFontVariations,
  required List<PlaceholderDimensions> indentPlaceholder,
  required bool preserveFirstLetterStyle,
}) {
  final origLineStart = displayOffsetToOriginal(working, lineStart);
  final origBreakEnd = displayOffsetToOriginal(working, breakIdx);
  final rawSlice = working.substring(lineStart, breakIdx).replaceAll(softHyphen, '');
  final candidateLine = '$rawSlice-';
  final indentSpan = indentPlaceholder.isNotEmpty
      ? WidgetSpan(
          child: SizedBox(width: indentPlaceholder.first.size.width),
        )
      : null;

  final InlineSpan span;
  if (inlines.isEmpty || origLineStart >= origText.length) {
    span = TextSpan(
      style: style,
      children: [
        ?indentSpan,
        TextSpan(text: candidateLine),
      ],
    );
  } else {
    final children = <InlineSpan>[?indentSpan];
    var cursor = 0;
    for (final inline in inlines) {
      final runStart = cursor;
      cursor += inline.text.length;
      if (runStart >= origBreakEnd) break;
      if (cursor <= origLineStart) continue;
      final localStart = origLineStart <= runStart ? 0 : origLineStart - runStart;
      final localEnd = (origBreakEnd - runStart).clamp(0, inline.text.length);
      if (localStart >= localEnd) continue;
      var runText = inline.text.substring(localStart, localEnd);
      if (origBreakEnd <= cursor) {
        runText = '$runText-';
      }
      final runBold = inline.effectiveBold(
        preserveFirstLetter: preserveFirstLetterStyle,
      );
      final runScale = inline.effectiveFontScale(
        preserveFirstLetter: preserveFirstLetterStyle,
      );
      children.add(
        TextSpan(
          text: runText,
          style: TextStyle(
            fontWeight: runBold ? boldFontWeight : null,
            fontVariations: runBold ? boldFontVariations : null,
            fontStyle: inline.italic ? FontStyle.italic : null,
            decoration: inline.underline ? TextDecoration.underline : null,
            fontSize: (style.fontSize ?? 18) * runScale,
          ),
        ),
      );
    }
    span = TextSpan(style: style, children: children);
  }

  final testPainter = TextPainter(
    text: span,
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
    maxLines: 1,
  );
  if (indentPlaceholder.isNotEmpty) {
    testPainter.setPlaceholderDimensions(indentPlaceholder);
  }
  testPainter.layout();
  final fits = testPainter.width <= maxWidth;
  testPainter.dispose();
  return fits;
}

TextSpan _buildSpan({
  required String origText,
  required String displayText,
  required TextStyle style,
  required double firstLineIndentEm,
  required List<EpubInline> inlines,
  required FontWeight boldFontWeight,
  required List<FontVariation>? boldFontVariations,
  required bool preserveFirstLetterStyle,
}) {
  final fontSize = style.fontSize ?? 18.0;
  final indentSpan = buildFirstLineIndentSpan(firstLineIndentEm, fontSize);
  if (inlines.isEmpty) {
    return TextSpan(
      style: style,
      children: [
        ?indentSpan,
        TextSpan(text: displayText),
      ],
    );
  }

  final hasMarkers = displayText != origText;
  final children = <InlineSpan>[?indentSpan];
  var cursor = 0;
  for (final inline in inlines) {
    final runStart = cursor;
    cursor += inline.text.length;
    final runText = hasMarkers
        ? sliceDisplayByOriginalRange(displayText, runStart, cursor)
        : inline.text;
    final runBold = inline.effectiveBold(
      preserveFirstLetter: preserveFirstLetterStyle,
    );
    final runScale = inline.effectiveFontScale(
      preserveFirstLetter: preserveFirstLetterStyle,
    );
    children.add(
      TextSpan(
        text: runText,
        style: TextStyle(
          fontWeight: runBold ? boldFontWeight : null,
          fontVariations: runBold ? boldFontVariations : null,
          fontStyle: inline.italic ? FontStyle.italic : null,
          decoration: inline.underline ? TextDecoration.underline : null,
          fontSize: fontSize * runScale,
        ),
      ),
    );
  }
  return TextSpan(style: style, children: children);
}

/// Extracts exact `[start, end)` sub-runs from [inlines], preserving all inline
/// attributes (`href`, `bold`, `italic`, `underline`, `fontScale`, first-letter).
List<EpubInline> sliceEpubInlines(
  List<EpubInline> inlines,
  int start,
  int end,
) {
  if (inlines.isEmpty || start >= end) return const <EpubInline>[];
  final sliced = <EpubInline>[];
  var cursor = 0;
  for (final inline in inlines) {
    final runStart = cursor;
    final runEnd = cursor + inline.text.length;
    cursor = runEnd;
    if (runEnd <= start) continue;
    if (runStart >= end) break;
    final localStart = (start - runStart).clamp(0, inline.text.length);
    final localEnd = (end - runStart).clamp(0, inline.text.length);
    if (localStart >= localEnd) continue;
    sliced.add(
      EpubInline(
        text: inline.text.substring(localStart, localEnd),
        href: inline.href,
        bold: inline.bold,
        italic: inline.italic,
        underline: inline.underline,
        fontScale: inline.fontScale,
        isFirstLetter: inline.isFirstLetter && localStart == 0,
        firstLetterBold: inline.firstLetterBold && localStart == 0,
        firstLetterScale: localStart == 0 ? inline.firstLetterScale : 1.0,
      ),
    );
  }
  return sliced;
}
