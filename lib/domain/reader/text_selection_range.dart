import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'lookup_token_rules.dart';

final RegExp _asciiLetterOrDigitRegex = RegExp(r'[A-Za-z0-9]');
final RegExp _whitespaceCharRegex = RegExp(r'\s');

bool _isHighSurrogate(int codeUnit) => codeUnit >= 0xD800 && codeUnit <= 0xDBFF;
bool _isLowSurrogate(int codeUnit) => codeUnit >= 0xDC00 && codeUnit <= 0xDFFF;

/// Returns `true` if [codeUnit] is horizontal/vertical/invisible whitespace
/// (including NBSP, ideographic space, ZWSP, and BOM) that should never form
/// a standalone highlight or trailing blank selection.
bool isSelectionWhitespace(int codeUnit) {
  if (codeUnit == 0x0020 ||
      codeUnit == 0x0009 ||
      codeUnit == 0x000A ||
      codeUnit == 0x000D ||
      codeUnit == 0x000B ||
      codeUnit == 0x000C ||
      codeUnit == 0x00A0 ||
      codeUnit == 0x1680 ||
      (codeUnit >= 0x2000 && codeUnit <= 0x200B) ||
      codeUnit == 0x2028 ||
      codeUnit == 0x2029 ||
      codeUnit == 0x202F ||
      codeUnit == 0x205F ||
      codeUnit == 0x3000 ||
      codeUnit == 0xFEFF) {
    return true;
  }
  return _whitespaceCharRegex.hasMatch(String.fromCharCode(codeUnit));
}

bool _isSoftHyphen(int codeUnit) => codeUnit == 0x00AD;

bool _isWordCoreChar(int codeUnit) {
  if (codeUnit >= 0x41 && codeUnit <= 0x5A) return true; // A-Z
  if (codeUnit >= 0x61 && codeUnit <= 0x7A) return true; // a-z
  if (codeUnit >= 0x30 && codeUnit <= 0x39) return true; // 0-9
  // CJK Unified Ideographs / Hiragana / Katakana / Hangul
  if ((codeUnit >= 0x4E00 && codeUnit <= 0x9FFF) ||
      (codeUnit >= 0x3400 && codeUnit <= 0x4DBF) ||
      (codeUnit >= 0x3040 && codeUnit <= 0x30FF) ||
      (codeUnit >= 0xAC00 && codeUnit <= 0xD7AF)) {
    return true;
  }
  return false;
}

bool _isBoundaryPunctuation(int codeUnit) {
  if (isSelectionWhitespace(codeUnit) ||
      _isSoftHyphen(codeUnit) ||
      _isWordCoreChar(codeUnit)) {
    return false;
  }
  return true;
}

bool _isStrictOpeningPunctuation(int codeUnit) =>
    codeUnit == 0x201C || // “
    codeUnit == 0x2018 || // ‘
    codeUnit == 0x0028 || // (
    codeUnit == 0x005B || // [
    codeUnit == 0x007B || // {
    codeUnit == 0x00AB || // «
    codeUnit == 0x2039 || // ‹
    codeUnit == 0x300C || // 「
    codeUnit == 0x300E || // 『
    codeUnit == 0xFF08 || // （
    codeUnit == 0x3010 || // 【
    codeUnit == 0x300A || // 《
    codeUnit == 0x00BF || // ¿
    codeUnit == 0x00A1; // ¡

int? _findNearestWordCoreIndex(
  String text,
  int index, {
  required bool searchRightFirst,
  required bool alternateOutward,
}) {
  if (alternateOutward) {
    for (var dist = 1; dist < text.length; dist++) {
      final left = index - dist;
      if (left >= 0 && _isWordCoreChar(text.codeUnitAt(left))) {
        return left;
      }
      final right = index + dist;
      if (right < text.length && _isWordCoreChar(text.codeUnitAt(right))) {
        return right;
      }
    }
    return null;
  }

  if (searchRightFirst) {
    for (var i = index + 1; i < text.length; i++) {
      if (_isWordCoreChar(text.codeUnitAt(i))) return i;
    }
    for (var i = index - 1; i >= 0; i--) {
      if (_isWordCoreChar(text.codeUnitAt(i))) return i;
    }
    return null;
  }

  for (var i = index - 1; i >= 0; i--) {
    if (_isWordCoreChar(text.codeUnitAt(i))) return i;
  }
  for (var i = index + 1; i < text.length; i++) {
    if (_isWordCoreChar(text.codeUnitAt(i))) return i;
  }
  return null;
}

/// Snaps [offset] inside [text] to a coherent unit range `[start, end)`.
///
/// Never returns a whitespace-only range or a standalone punctuation range:
/// touching/nearby punctuation snaps to the adjacent word/unit, returning `null`
/// if [text] contains no selectable word/character core.
({int start, int end})? snapUnitRangeAtOffset(
  String text,
  int offset,
  LookupTokenRules rules, {
  bool allowWhitespaceFallback = false,
}) {
  if (text.isEmpty) return null;
  var index = offset.clamp(0, text.length - 1);

  final bodyWord = findBodyWordRangeAtOffset(
    text,
    index,
    rules,
    stripTrailingPossessive: false,
  );
  if (bodyWord != null) return bodyWord;

  final cu = text.codeUnitAt(index);
  if (!_isWordCoreChar(cu)) {
    if (isSelectionWhitespace(cu) || _isSoftHyphen(cu)) {
      if (index + 1 < text.length) {
        final nextWord = findBodyWordRangeAtOffset(
          text,
          index + 1,
          rules,
          stripTrailingPossessive: false,
        );
        if (nextWord != null) return nextWord;
      }
      if (!allowWhitespaceFallback) return null;
      final found = _findNearestWordCoreIndex(
        text,
        index,
        searchRightFirst: true,
        alternateOutward: true,
      );
      if (found == null) return null;
      index = found;
    } else {
      final isQuoteOpen = (cu == 0x0022 || cu == 0x0027) &&
          (index == 0 || isSelectionWhitespace(text.codeUnitAt(index - 1)));
      final openRightFirst = _isStrictOpeningPunctuation(cu) || isQuoteOpen;
      final found = _findNearestWordCoreIndex(
        text,
        index,
        searchRightFirst: openRightFirst,
        alternateOutward: false,
      );
      if (found == null) return null;
      index = found;
    }
    final snappedWord = findBodyWordRangeAtOffset(
      text,
      index,
      rules,
      stripTrailingPossessive: false,
    );
    if (snappedWord != null) return snappedWord;
  }

  // Group contiguous digits such as years or numbers.
  if (text.codeUnitAt(index) >= 0x30 && text.codeUnitAt(index) <= 0x39) {
    var start = index;
    var end = index + 1;
    while (start > 0 &&
        text.codeUnitAt(start - 1) >= 0x30 &&
        text.codeUnitAt(start - 1) <= 0x39) {
      start--;
    }
    while (end < text.length &&
        text.codeUnitAt(end) >= 0x30 &&
        text.codeUnitAt(end) <= 0x39) {
      end++;
    }
    return (start: start, end: end);
  }

  // Handle UTF-16 surrogate pairs as an atomic code point.
  var start = index;
  var end = index + 1;
  final unit = text.codeUnitAt(index);
  if (_isLowSurrogate(unit) &&
      start > 0 &&
      _isHighSurrogate(text.codeUnitAt(start - 1))) {
    start--;
  } else if (_isHighSurrogate(unit) &&
      end < text.length &&
      _isLowSurrogate(text.codeUnitAt(end))) {
    end++;
  }

  if (_asciiLetterOrDigitRegex.hasMatch(text[start]) && !allowWhitespaceFallback) {
    return (start: start, end: end);
  }

  return (start: start, end: end);
}

/// Splits `[start, end)` in [text] at newlines and trims leading/trailing
/// whitespace on every line segment so blank lines, `\n`, and trailing spaces
/// in non-paragraph blocks (`pre`, `tableRow`, etc.) are never highlighted.
List<({int start, int end})> computeTrimmedHighlightLineRanges(
  String text,
  int start,
  int end,
) {
  if (text.isEmpty) return const <({int start, int end})>[];
  final lo = start.clamp(0, text.length);
  final hi = end.clamp(lo, text.length);
  if (hi <= lo) return const <({int start, int end})>[];

  final out = <({int start, int end})>[];
  var segStart = lo;

  void emitSegment(int rawStart, int rawEnd) {
    var s = rawStart;
    var e = rawEnd;
    while (s < e &&
        (isSelectionWhitespace(text.codeUnitAt(s)) ||
            _isSoftHyphen(text.codeUnitAt(s)))) {
      s++;
    }
    while (e > s &&
        (isSelectionWhitespace(text.codeUnitAt(e - 1)) ||
            _isSoftHyphen(text.codeUnitAt(e - 1)))) {
      e--;
    }
    if (e > s) {
      out.add((start: s, end: e));
    }
  }

  for (var i = lo; i < hi; i++) {
    if (text.codeUnitAt(i) == 0x000A) {
      emitSegment(segStart, i);
      segStart = i + 1;
    }
  }
  emitSegment(segStart, hi);
  return out;
}

/// Returns the trimmed visible `[start, end)` bounds of [sourceText], or `null`
/// if [sourceText] contains only whitespace/soft hyphens.
({int start, int end})? trimmedBlockBounds(String sourceText) {
  var start = 0;
  var end = sourceText.length;
  while (start < end &&
      (isSelectionWhitespace(sourceText.codeUnitAt(start)) ||
          _isSoftHyphen(sourceText.codeUnitAt(start)))) {
    start++;
  }
  while (end > start &&
      (isSelectionWhitespace(sourceText.codeUnitAt(end - 1)) ||
          _isSoftHyphen(sourceText.codeUnitAt(end - 1)))) {
    end--;
  }
  if (end <= start) return null;
  return (start: start, end: end);
}

/// Metadata describing one selectable text block or table cell.
@immutable
class SelectableBlockRef {
  const SelectableBlockRef({
    required this.id,
    required this.order,
    required this.sourceText,
    int? sliceStart,
    int? sliceEnd,
    this.leadingIndentChars = 0,
  })  : sliceStart = sliceStart ?? 0,
        sliceEnd = sliceEnd ?? sourceText.length;

  final String id;
  final int order;
  final String sourceText;
  final int sliceStart;
  final int sliceEnd;
  final int leadingIndentChars;
}

/// One end of a [ReaderTextSelection] in document coordinates.
@immutable
class ReaderSelectionEndpoint {
  const ReaderSelectionEndpoint({
    required this.blockId,
    required this.order,
    required this.start,
    required this.end,
  });

  final String blockId;
  final int order;
  final int start;
  final int end;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ReaderSelectionEndpoint &&
            other.blockId == blockId &&
            other.order == order &&
            other.start == start &&
            other.end == end);
  }

  @override
  int get hashCode => Object.hash(blockId, order, start, end);
}

/// Cross-block (or intra-block) word-snapped selection range.
@immutable
class ReaderTextSelection {
  const ReaderTextSelection({
    required this.anchor,
    required this.focus,
  });

  final ReaderSelectionEndpoint anchor;
  final ReaderSelectionEndpoint focus;

  bool get isBackward {
    if (focus.order != anchor.order) {
      return focus.order < anchor.order;
    }
    return focus.start < anchor.start ||
        (focus.start == anchor.start && focus.end < anchor.end);
  }

  ReaderSelectionEndpoint get first => isBackward ? focus : anchor;
  ReaderSelectionEndpoint get last => isBackward ? anchor : focus;

  /// Returns the selected `[start, end)` slice within [block.sourceText],
  /// clamped to `[block.sliceStart, block.sliceEnd)`, or `null` if [block]
  /// does not intersect the selection.
  ({int start, int end})? rangeForBlock(SelectableBlockRef block) {
    final lo = first;
    final hi = last;
    if (block.order < lo.order || block.order > hi.order) return null;

    final maxEnd = math.min(block.sliceEnd, block.sourceText.length);
    final minStart = math.max(0, block.sliceStart);
    if (maxEnd <= minStart) return null;

    int rawStart;
    int rawEnd;
    if (lo.blockId == hi.blockId) {
      if (block.id != lo.blockId) return null;
      rawStart = math.min(anchor.start, focus.start);
      rawEnd = math.max(anchor.end, focus.end);
    } else if (block.id == lo.blockId) {
      rawStart = lo.start;
      rawEnd = maxEnd;
    } else if (block.id == hi.blockId) {
      rawStart = minStart;
      rawEnd = hi.end;
    } else {
      rawStart = minStart;
      rawEnd = maxEnd;
    }

    final clampedStart = rawStart.clamp(minStart, maxEnd);
    final clampedEnd = rawEnd.clamp(minStart, maxEnd);
    if (clampedEnd <= clampedStart) return null;
    return (start: clampedStart, end: clampedEnd);
  }

  /// Extracts the ordered plain text across all intersecting [blocks].
  ///
  /// When duplicate [SelectableBlockRef.id] slices exist (for example two
  /// mounted fragments of one paginated block), they are merged in slice order
  /// so no text is duplicated or dropped.
  String extractSelectedText(Iterable<SelectableBlockRef> blocks) {
    final byId = <String, List<SelectableBlockRef>>{};
    for (final block in blocks) {
      byId.putIfAbsent(block.id, () => <SelectableBlockRef>[]).add(block);
    }
    final orderedGroups = byId.values.toList()
      ..sort((a, b) => a.first.order.compareTo(b.first.order));

    final parts = <String>[];
    for (final group in orderedGroups) {
      final full = group.where(
        (b) => b.sliceStart == 0 && b.sliceEnd >= b.sourceText.length,
      );
      if (full.isNotEmpty) {
        final range = rangeForBlock(full.first);
        if (range == null) continue;
        final piece =
            full.first.sourceText.substring(range.start, range.end).trim();
        if (piece.isNotEmpty) parts.add(piece);
        continue;
      }

      group.sort((a, b) => a.sliceStart.compareTo(b.sliceStart));
      final buf = StringBuffer();
      var coveredUntil = -1;
      for (final slice in group) {
        final range = rangeForBlock(slice);
        if (range == null) continue;
        if (coveredUntil >= 0 && range.start > coveredUntil) {
          final gap = slice.sourceText.substring(coveredUntil, range.start);
          if (gap.trim().isEmpty) {
            buf.write(gap);
          }
        }
        final s = math.max(range.start, coveredUntil);
        if (range.end <= s) continue;
        buf.write(slice.sourceText.substring(s, range.end));
        coveredUntil = range.end;
      }
      final piece = buf.toString().trim();
      if (piece.isNotEmpty) parts.add(piece);
    }
    return parts.join('\n');
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ReaderTextSelection &&
            other.anchor == anchor &&
            other.focus == focus);
  }

  @override
  int get hashCode => Object.hash(anchor, focus);
}

Map<String, SelectableBlockRef> _fullBlockMap(
  Iterable<SelectableBlockRef> blocks,
) {
  final map = <String, SelectableBlockRef>{};
  for (final b in blocks) {
    final existing = map[b.id];
    if (existing == null ||
        (b.sliceStart == 0 && b.sliceEnd >= b.sourceText.length)) {
      map[b.id] = SelectableBlockRef(
        id: b.id,
        order: b.order,
        sourceText: b.sourceText,
        sliceStart: 0,
        sliceEnd: b.sourceText.length,
        leadingIndentChars: b.leadingIndentChars,
      );
    }
  }
  return map;
}

/// Returns `true` when [selection] covers only a single word/atomic token
/// without internal whitespace or cross-block spans.
bool isSingleWordSelection(
  ReaderTextSelection selection,
  Iterable<SelectableBlockRef> blocks,
) {
  final lo = selection.first;
  final hi = selection.last;
  if (lo.blockId != hi.blockId) return false;
  final block = _fullBlockMap(blocks)[lo.blockId];
  if (block == null) {
    return selection.anchor == selection.focus;
  }
  final s = math.min(selection.anchor.start, selection.focus.start).clamp(
    0,
    block.sourceText.length,
  );
  final e = math.max(selection.anchor.end, selection.focus.end).clamp(
    s,
    block.sourceText.length,
  );
  final text = block.sourceText.substring(s, e).trim();
  if (text.isEmpty) return true;
  if (_whitespaceCharRegex.hasMatch(text)) return false;

  if (selection.anchor == selection.focus) return true;
  final singleWord = findBodyWordRangeAtOffset(text, 0, LookupTokenRules.defaults);
  if (singleWord != null && singleWord.start == 0 && singleWord.end == text.length) {
    return true;
  }
  return text.runes.length <= 1;
}

/// Applies the punctuation rule to [raw]:
/// - A single word does NOT automatically absorb adjacent leading/trailing
///   punctuation.
/// - Any multi-word / multi-block phrase automatically expands its start and
///   end outward to include immediately touching punctuation (quotes, brackets,
///   commas, periods, dashes, CJK punctuation) without crossing whitespace.
ReaderTextSelection applySelectionPunctuationRule(
  ReaderTextSelection raw,
  Iterable<SelectableBlockRef> blocks,
) {
  if (isSingleWordSelection(raw, blocks)) return raw;

  final blockMap = _fullBlockMap(blocks);
  final lo = raw.first;
  final hi = raw.last;
  final loBlock = blockMap[lo.blockId];
  final hiBlock = blockMap[hi.blockId];

  var newLoStart = lo.start;
  var newLoEnd = lo.end;
  if (loBlock != null) {
    final text = loBlock.sourceText;
    newLoStart = newLoStart.clamp(0, text.length);
    newLoEnd = newLoEnd.clamp(newLoStart, text.length);
    while (newLoStart > 0 &&
        _isBoundaryPunctuation(text.codeUnitAt(newLoStart - 1))) {
      newLoStart--;
    }
    if (lo.blockId != hi.blockId && newLoEnd < newLoStart) {
      newLoEnd = newLoStart;
    }
  }

  var newHiStart = hi.start;
  var newHiEnd = hi.end;
  if (hiBlock != null) {
    final text = hiBlock.sourceText;
    newHiStart = newHiStart.clamp(0, text.length);
    newHiEnd = newHiEnd.clamp(newHiStart, text.length);
    while (newHiEnd < text.length &&
        _isBoundaryPunctuation(text.codeUnitAt(newHiEnd))) {
      newHiEnd++;
    }
  }

  final newFirst = ReaderSelectionEndpoint(
    blockId: lo.blockId,
    order: lo.order,
    start: newLoStart,
    end: lo.blockId == hi.blockId ? newHiEnd : newLoEnd,
  );
  final newLast = ReaderSelectionEndpoint(
    blockId: hi.blockId,
    order: hi.order,
    start: lo.blockId == hi.blockId ? newLoStart : newHiStart,
    end: newHiEnd,
  );

  return raw.isBackward
      ? ReaderTextSelection(anchor: newLast, focus: newFirst)
      : ReaderTextSelection(anchor: newFirst, focus: newLast);
}

bool _isSentenceTerminator(int codeUnit) =>
    codeUnit == 0x002E || // .
    codeUnit == 0x0021 || // !
    codeUnit == 0x003F || // ?
    codeUnit == 0x3002 || // 。
    codeUnit == 0xFF01 || // ！
    codeUnit == 0xFF1F || // ？
    codeUnit == 0x2026; // …

bool _isClosingWrapper(int codeUnit) =>
    codeUnit == 0x0022 || // "
    codeUnit == 0x0027 || // '
    codeUnit == 0x201D || // ”
    codeUnit == 0x2019 || // ’
    codeUnit == 0x0029 || // )
    codeUnit == 0x005D || // ]
    codeUnit == 0x007D || // }
    codeUnit == 0x00BB || // »
    codeUnit == 0x203A || // ›
    codeUnit == 0x300D || // 」
    codeUnit == 0x300F || // 』
    codeUnit == 0x300B || // 》
    codeUnit == 0xFF09 || // ）
    codeUnit == 0x3011; // 】

const Set<String> _nonTerminatingAbbrLower = {
  'mr',
  'mrs',
  'ms',
  'dr',
  'prof',
  'sr',
  'jr',
  'st',
  'vs',
  'etc',
  'fig',
  'no',
  'vol',
  'pp',
  'ch',
};

bool _isSentenceEndAt(String text, int terminatorIdx) {
  final cu = text.codeUnitAt(terminatorIdx);
  if (!_isSentenceTerminator(cu)) return false;

  if (cu == 0x002E) {
    // Decimal like 3.14 or ellipsis `...`
    if (terminatorIdx > 0 &&
        terminatorIdx + 1 < text.length &&
        text.codeUnitAt(terminatorIdx - 1) >= 0x30 &&
        text.codeUnitAt(terminatorIdx - 1) <= 0x39 &&
        text.codeUnitAt(terminatorIdx + 1) >= 0x30 &&
        text.codeUnitAt(terminatorIdx + 1) <= 0x39) {
      return false;
    }
    if (terminatorIdx + 1 < text.length &&
        text.codeUnitAt(terminatorIdx + 1) == 0x002E) {
      return false;
    }
    // Check abbreviations such as Mr., Dr., e.g., i.e., single initial J.
    var wordStart = terminatorIdx;
    while (wordStart > 0 &&
        ((text.codeUnitAt(wordStart - 1) >= 0x41 &&
                text.codeUnitAt(wordStart - 1) <= 0x5A) ||
            (text.codeUnitAt(wordStart - 1) >= 0x61 &&
                text.codeUnitAt(wordStart - 1) <= 0x7A) ||
            text.codeUnitAt(wordStart - 1) == 0x002E)) {
      wordStart--;
    }
    final token = text.substring(wordStart, terminatorIdx).toLowerCase();
    if (_nonTerminatingAbbrLower.contains(token) ||
        token == 'e.g' ||
        token == 'i.e') {
      return false;
    }
    if (token.length == 1 &&
        token.codeUnitAt(0) >= 0x41 &&
        token.codeUnitAt(0) <= 0x7A &&
        terminatorIdx + 2 < text.length &&
        isSelectionWhitespace(text.codeUnitAt(terminatorIdx + 1)) &&
        text.codeUnitAt(terminatorIdx + 2) >= 0x41 &&
        text.codeUnitAt(terminatorIdx + 2) <= 0x5A) {
      // Initial like "J. R. R. Tolkien"
      return false;
    }
  }

  // Must be followed (after optional closing quotes/brackets) by whitespace or end.
  var after = terminatorIdx + 1;
  while (after < text.length && _isClosingWrapper(text.codeUnitAt(after))) {
    after++;
  }
  return after >= text.length || isSelectionWhitespace(text.codeUnitAt(after));
}

/// Computes trimmed `[start, end)` bounds of the sentence containing [offset]
/// inside [text].
({int start, int end}) sentenceBoundsAt(String text, int offset) {
  final bounds = trimmedBlockBounds(text);
  if (bounds == null) return (start: 0, end: 0);

  final idx = offset.clamp(bounds.start, bounds.end - 1);

  var lineStart = bounds.start;
  for (var i = idx; i > bounds.start; i--) {
    if (text.codeUnitAt(i - 1) == 0x000A) {
      lineStart = i;
      break;
    }
  }
  var lineEnd = bounds.end;
  for (var i = idx; i < bounds.end; i++) {
    if (text.codeUnitAt(i) == 0x000A) {
      lineEnd = i;
      break;
    }
  }

  var sentStart = lineStart;
  for (var i = idx - 1; i >= lineStart; i--) {
    if (_isSentenceEndAt(text, i)) {
      var after = i + 1;
      while (after < lineEnd && _isClosingWrapper(text.codeUnitAt(after))) {
        after++;
      }
      sentStart = after;
      break;
    }
  }

  var sentEnd = lineEnd;
  for (var i = idx; i < lineEnd; i++) {
    if (_isSentenceEndAt(text, i)) {
      var after = i + 1;
      while (after < lineEnd && _isClosingWrapper(text.codeUnitAt(after))) {
        after++;
      }
      sentEnd = after;
      break;
    }
  }

  while (sentStart < sentEnd &&
      (isSelectionWhitespace(text.codeUnitAt(sentStart)) ||
          _isSoftHyphen(text.codeUnitAt(sentStart)))) {
    sentStart++;
  }
  while (sentEnd > sentStart &&
      (isSelectionWhitespace(text.codeUnitAt(sentEnd - 1)) ||
          _isSoftHyphen(text.codeUnitAt(sentEnd - 1)))) {
    sentEnd--;
  }

  if (sentEnd <= sentStart) return bounds;
  return (start: sentStart, end: sentEnd);
}

/// Returns `true` if 「扩选」 can still grow [selection] up to full sentence(s)
/// or full spanned paragraph(s). Returns `false` once complete paragraph(s) are
/// already covered.
bool canExpandSelection(
  ReaderTextSelection selection,
  Iterable<SelectableBlockRef> blocks,
) {
  final blockMap = _fullBlockMap(blocks);
  final lo = selection.first;
  final hi = selection.last;
  final loBlock = blockMap[lo.blockId];
  final hiBlock = blockMap[hi.blockId];
  if (loBlock == null || hiBlock == null) return false;
  final loBounds = trimmedBlockBounds(loBlock.sourceText);
  final hiBounds = trimmedBlockBounds(hiBlock.sourceText);
  if (loBounds == null || hiBounds == null) return false;

  if (lo.blockId == hi.blockId) {
    final s = math.min(selection.anchor.start, selection.focus.start);
    final e = math.max(selection.anchor.end, selection.focus.end);
    return s > loBounds.start || e < loBounds.end;
  }
  return lo.start > loBounds.start || hi.end < hiBounds.end;
}

/// Expands [selection] step-by-step:
/// - `< 1 sentence` within one paragraph -> entire sentence
/// - `>= 1 sentence` (or spanning multiple sentences) within one paragraph -> entire paragraph
/// - cross-paragraph partial selection -> entire spanned paragraphs
/// - already complete paragraph(s) -> returns `null`.
ReaderTextSelection? expandSelection(
  ReaderTextSelection selection,
  Iterable<SelectableBlockRef> blocks,
) {
  final blockMap = _fullBlockMap(blocks);
  final lo = selection.first;
  final hi = selection.last;
  final loBlock = blockMap[lo.blockId];
  final hiBlock = blockMap[hi.blockId];
  if (loBlock == null || hiBlock == null) return null;
  final loBounds = trimmedBlockBounds(loBlock.sourceText);
  final hiBounds = trimmedBlockBounds(hiBlock.sourceText);
  if (loBounds == null || hiBounds == null) return null;

  if (lo.blockId != hi.blockId) {
    if (lo.start <= loBounds.start && hi.end >= hiBounds.end) {
      return null;
    }
    final expandedFirst = ReaderSelectionEndpoint(
      blockId: lo.blockId,
      order: lo.order,
      start: loBounds.start,
      end: loBounds.end,
    );
    final expandedLast = ReaderSelectionEndpoint(
      blockId: hi.blockId,
      order: hi.order,
      start: hiBounds.start,
      end: hiBounds.end,
    );
    return selection.isBackward
        ? ReaderTextSelection(anchor: expandedLast, focus: expandedFirst)
        : ReaderTextSelection(anchor: expandedFirst, focus: expandedLast);
  }

  final s = math.min(selection.anchor.start, selection.focus.start);
  final e = math.max(selection.anchor.end, selection.focus.end);
  if (s <= loBounds.start && e >= loBounds.end) return null;

  final sStart = sentenceBoundsAt(loBlock.sourceText, s);
  final sEnd = sentenceBoundsAt(
    loBlock.sourceText,
    math.max(s, e - 1),
  );

  final ({int start, int end}) target;
  if (sStart == sEnd && (s > sStart.start || e < sStart.end)) {
    target = sStart;
  } else {
    target = loBounds;
  }

  final endpoint = ReaderSelectionEndpoint(
    blockId: lo.blockId,
    order: lo.order,
    start: target.start,
    end: target.end,
  );
  return ReaderTextSelection(anchor: endpoint, focus: endpoint);
}

bool _isEnglishSelectionCodeUnit(int cu) {
  if (cu >= 0x20 && cu <= 0x7E) return true;
  if (cu == 0x00A0 || cu == 0x00AD) return true;
  // Common English typographic dashes, quotes, and ellipsis.
  return cu == 0x2013 ||
      cu == 0x2014 ||
      cu == 0x2018 ||
      cu == 0x2019 ||
      cu == 0x201C ||
      cu == 0x201D ||
      cu == 0x2026;
}

/// Returns `true` if [text] is pure English text within the doubled word and
/// character limits (single paragraph, <= 24 words, <= 160 characters) so the
///「查词」quick lookup/translate button can be offered.
bool isSelectionLookupEligible(
  String text, {
  int maxChars = 160,
  int maxWords = 24,
}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  if (trimmed.contains('\n')) return false;
  if (trimmed.length > maxChars) return false;

  var hasAsciiLetter = false;
  for (var i = 0; i < trimmed.length; i++) {
    final cu = trimmed.codeUnitAt(i);
    if (!_isEnglishSelectionCodeUnit(cu)) return false;
    if ((cu >= 0x41 && cu <= 0x5A) || (cu >= 0x61 && cu <= 0x7A)) {
      hasAsciiLetter = true;
    }
  }
  if (!hasAsciiLetter) return false;

  final wordCount =
      trimmed.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
  return wordCount <= maxWords;
}

/// Extracts a clean unit/word endpoint from either the start ([fromStart] = `true`)
/// or end ([fromStart] = `false`) of [selection], stripping boundary punctuation
/// so handle-drag resizing re-evaluates punctuation identically to fresh drag.
ReaderSelectionEndpoint extractEdgeUnitEndpoint(
  ReaderTextSelection selection,
  Iterable<SelectableBlockRef> blocks,
  LookupTokenRules rules, {
  required bool fromStart,
}) {
  final blockMap = _fullBlockMap(blocks);
  if (fromStart) {
    final lo = selection.first;
    final block = blockMap[lo.blockId];
    if (block == null || block.sourceText.isEmpty) return lo;
    final text = block.sourceText;
    final searchEnd = lo.blockId == selection.last.blockId
        ? selection.last.end.clamp(0, text.length)
        : text.length;
    var idx = lo.start.clamp(0, text.length - 1);
    while (idx < searchEnd && !_isWordCoreChar(text.codeUnitAt(idx))) {
      idx++;
    }
    if (idx >= searchEnd) {
      idx = lo.start.clamp(0, text.length - 1);
    }
    final snapped = snapUnitRangeAtOffset(
      text,
      idx,
      rules,
      allowWhitespaceFallback: true,
    );
    if (snapped == null) return lo;
    return ReaderSelectionEndpoint(
      blockId: lo.blockId,
      order: lo.order,
      start: snapped.start,
      end: snapped.end,
    );
  }

  final hi = selection.last;
  final block = blockMap[hi.blockId];
  if (block == null || block.sourceText.isEmpty) return hi;
  final text = block.sourceText;
  final searchStart = hi.blockId == selection.first.blockId
      ? selection.first.start.clamp(0, text.length)
      : 0;
  var idx = (hi.end - 1).clamp(0, text.length - 1);
  while (idx > searchStart && !_isWordCoreChar(text.codeUnitAt(idx))) {
    idx--;
  }
  final snapped = snapUnitRangeAtOffset(
    text,
    idx,
    rules,
    allowWhitespaceFallback: true,
  );
  if (snapped == null) return hi;
  return ReaderSelectionEndpoint(
    blockId: hi.blockId,
    order: hi.order,
    start: snapped.start,
    end: snapped.end,
  );
}
