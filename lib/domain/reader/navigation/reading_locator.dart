import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../features/reader/chapter_paginator.dart';
import '../epub/epub_document.dart';
import '../typography/first_line_indent.dart';
import '../typography/hyphenator.dart';
import '../interaction/non_paragraph_lookup.dart';

/// Persisted reading position anchored to chapter, block, character offset,
/// and (optionally) intra-block pixel offset for scroll calibration.
class ReadingLocator {
  const ReadingLocator({
    required this.chapter,
    required this.block,
    this.offset = 0,
    this.pixel = 0,
    this.translation = false,
  });

  final int chapter;
  final int block;

  /// Character offset inside [block] (`0..text.length`).
  final int offset;

  /// Pixel offset inside [block] measured under the active scroll layout.
  final int pixel;
  final bool translation;

  ReadingLocator copyWith({
    int? chapter,
    int? block,
    int? offset,
    int? pixel,
    bool? translation,
  }) {
    return ReadingLocator(
      chapter: chapter ?? this.chapter,
      block: block ?? this.block,
      offset: offset ?? this.offset,
      pixel: pixel ?? this.pixel,
      translation: translation ?? this.translation,
    );
  }

  String encode() => 'arpos:3:$chapter:$block:$offset:$pixel';

  static ReadingLocator? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('arpos:3:')) {
      final parts = raw.split(':');
      if (parts.length < 6) return null;
      final chapter = int.tryParse(parts[2]);
      final block = int.tryParse(parts[3]);
      final offset = int.tryParse(parts[4]);
      final pixel = int.tryParse(parts[5]);
      if (chapter == null || block == null) return null;
      return ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (offset ?? 0).clamp(0, 1 << 30),
        pixel: (pixel ?? 0).clamp(0, 1 << 30),
      );
    }
    if (raw.startsWith('arpos:2:')) {
      final parts = raw.split(':');
      if (parts.length < 5) return null;
      final chapter = int.tryParse(parts[2]);
      final block = int.tryParse(parts[3]);
      final offset = int.tryParse(parts[4]);
      if (chapter == null || block == null) return null;
      return ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (offset ?? 0).clamp(0, 1 << 30),
      );
    }
    if (raw.startsWith('arpos:1:')) {
      final parts = raw.split(':');
      if (parts.length != 8) return null;
      final chapter = int.tryParse(parts[3]);
      final block = int.tryParse(parts[4]);
      if (chapter == null || block == null) return null;
      return ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (int.tryParse(parts[5]) ?? 0).clamp(0, 1 << 30),
        translation: parts[7] == '1',
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReadingLocator &&
        other.chapter == chapter &&
        other.block == block &&
        other.offset == offset &&
        other.pixel == pixel &&
        other.translation == translation;
  }

  @override
  int get hashCode => Object.hash(chapter, block, offset, pixel, translation);

  @override
  String toString() =>
      'ReadingLocator(chapter: $chapter, block: $block, offset: $offset, '
      'pixel: $pixel, translation: $translation)';
}

class ScrollIntraBlockOffset {
  const ScrollIntraBlockOffset({
    required this.offset,
    required this.pixel,
  });

  final int offset;
  final int pixel;
}

/// Resolves the local page index inside [pages] for [locator] using
/// `block + charOffset` rather than old page numbers.
int pageIndexForLocator(List<ChapterPage> pages, ReadingLocator locator) {
  if (pages.isEmpty) return 0;

  if (locator.translation) {
    for (var i = 0; i < pages.length; i++) {
      if (pages[i]
          .entries
          .any((e) => e.translation && e.index == locator.block)) {
        return i;
      }
    }
  }

  if (locator.offset <= 0) {
    for (var i = 0; i < pages.length; i++) {
      PagedEntry? first;
      for (final entry in pages[i].entries) {
        if (entry.translation || entry.sourceChapterIndex != null) continue;
        first = entry;
        break;
      }
      if (first != null &&
          first.index == locator.block &&
          first.startOffset <= 0) {
        return i;
      }
    }
  }

  int? bestTablePage;
  var bestTableOffset = -1;
  int? lastBlockPage;
  for (var i = 0; i < pages.length; i++) {
    for (final entry in pages[i].entries) {
      if (entry.translation ||
          entry.sourceChapterIndex != null ||
          entry.index != locator.block) {
        continue;
      }
      lastBlockPage = i;
      if (entry.cellRanges != null) {
        if (entry.startOffset <= locator.offset &&
            entry.startOffset >= bestTableOffset) {
          bestTableOffset = entry.startOffset;
          bestTablePage = i;
        }
        continue;
      }
      if (entry.text.isEmpty) {
        if (locator.offset <= 0) return i;
        continue;
      }
      final end = entry.startOffset + entry.text.length;
      if (locator.offset >= entry.startOffset && locator.offset < end) {
        return i;
      }
    }
  }
  if (bestTablePage != null) return bestTablePage;
  if (lastBlockPage != null) return lastBlockPage;

  for (var i = 0; i < pages.length; i++) {
    final hasLaterEntry = pages[i].entries.any(
      (e) =>
          !e.translation &&
          e.sourceChapterIndex == null &&
          e.index > locator.block,
    );
    if (pages[i].firstBlock >= locator.block || hasLaterEntry) {
      return i;
    }
  }
  return pages.length - 1;
}

/// Captures a character-level [ReadingLocator] inside [page] anchored to the
/// first line intersecting the visible window `[visibleTopInPage, visibleBottomInPage]`.
///
/// Used both for normal page-top persistence (`0..pageHeight`) and for anchoring
/// the first exposed line below the top toolbar / above the settings sheet.
ReadingLocator captureVisiblePagedLocator({
  required ChapterPage page,
  required int chapterIndex,
  required double pageWidth,
  required double visibleTopInPage,
  required double visibleBottomInPage,
  required TextStyle Function(EpubBlock) styleFor,
  required TextStyle translationStyle,
  required double Function(EpubBlock) indentEmFor,
  required TextAlign Function(EpubBlock) textAlignFor,
  required String Function(EpubBlock) displayTextFor,
  required FontWeight boldFontWeight,
  List<FontVariation>? boldFontVariations,
  double translationHorizontalOverhead = 30.0,
  double translationVerticalOverhead = 30.0,
}) {
  if (page.entries.isEmpty) {
    return ReadingLocator(
      chapter: chapterIndex,
      block: page.firstBlock,
      offset: 0,
    );
  }

  final top = visibleTopInPage;
  final bottom = math.max(top, visibleBottomInPage);
  var y = 0.0;

  for (final entry in page.entries) {
    y += entry.spacingBefore;
    if (entry.translation) {
      y += ChapterPaginator.measureTextHeight(
            entry.text,
            translationStyle,
            (pageWidth - translationHorizontalOverhead)
                .clamp(40.0, pageWidth)
                .toDouble(),
          ) +
          translationVerticalOverhead;
      continue;
    }

    final block = entry.block;
    if (block.type == EpubBlockType.image) {
      y += ChapterPaginator.imageDisplayHeight(block, pageWidth) + 16;
      continue;
    }

    if (block.type == EpubBlockType.tableRow && block.cells.isNotEmpty) {
      final style = styleFor(block);
      final cellCount = block.cells.length;
      final cellWidth = tableCellWidth(pageWidth, cellCount);
      var rowHeight = 0.0;
      for (var c = 0; c < cellCount; c++) {
        final range = entry.cellRanges != null && c < entry.cellRanges!.length
            ? entry.cellRanges![c]
            : null;
        final span = _buildCellSliceSpan(
          block.cells[c],
          style,
          boldFontWeight,
          boldFontVariations,
          range: range,
        );
        if (span == null) continue;
        final painter = TextPainter(
          text: span,
          textDirection: TextDirection.ltr,
          maxLines: null,
        );
        try {
          painter.layout(maxWidth: cellWidth);
          rowHeight = math.max(rowHeight, painter.height);
        } finally {
          painter.dispose();
        }
      }
      rowHeight += tableRowVerticalPadding;
      if (y + rowHeight > top + 1 && y < bottom) {
        return ReadingLocator(
          chapter: entry.sourceChapterIndex ?? chapterIndex,
          block: entry.index,
          offset: entry.startOffset,
        );
      }
      y += rowHeight;
      continue;
    }

    final style = styleFor(block);
    final effectiveWidth =
        ChapterPaginator.effectiveWidthForBlock(block, style, pageWidth);
    final align = textAlignFor(block);
    final indentEm = entry.startsParagraph && entry.startOffset == 0
        ? indentEmFor(block)
        : 0.0;
    final indentChars = firstLineIndentCodeUnits(indentEm);
    final fontSize = style.fontSize ?? 18;
    final placeholders =
        firstLineIndentPlaceholderDimensions(indentEm, fontSize);
    final prePad = block.type == EpubBlockType.pre ? 8.0 : 0.0;

    final built = _buildEntrySliceSpan(
      entry: entry,
      style: style,
      indentEm: indentEm,
      displayText: displayTextFor(block),
      boldFontWeight: boldFontWeight,
      boldFontVariations: boldFontVariations,
    );

    final painter = TextPainter(
      text: built.span,
      textAlign: align,
      textDirection: TextDirection.ltr,
      maxLines: null,
    );
    try {
      if (placeholders.isNotEmpty) {
        painter.setPlaceholderDimensions(placeholders);
      }
      painter.layout(maxWidth: effectiveWidth);

      final metrics = painter.computeLineMetrics();
      var localY = 0.0;
      for (final metric in metrics) {
        final lineTop = y + prePad + localY;
        final lineMid = lineTop + metric.height * 0.5;
        if (lineMid >= top && lineTop < bottom) {
          final pos = painter.getPositionForOffset(
            Offset(0, localY + metric.height * 0.5),
          );
          final range = painter.getLineBoundary(pos);
          final displayStart =
              (range.start - indentChars).clamp(0, built.sliceDisplay.length);
          final origInSlice =
              displayOffsetToOriginal(built.sliceDisplay, displayStart)
                  .clamp(0, entry.text.length);
          return ReadingLocator(
            chapter: entry.sourceChapterIndex ?? chapterIndex,
            block: entry.index,
            offset: entry.startOffset + origInSlice,
          );
        }
        localY += metric.height;
      }
      y += prePad * 2 + painter.height;
    } finally {
      painter.dispose();
    }
  }

  for (final entry in page.entries) {
    if (!entry.translation) {
      return ReadingLocator(
        chapter: entry.sourceChapterIndex ?? chapterIndex,
        block: entry.index,
        offset: entry.startOffset,
      );
    }
  }
  return ReadingLocator(
    chapter: chapterIndex,
    block: page.firstBlock,
    offset: 0,
  );
}

TextSpan? _buildCellSliceSpan(
  List<EpubInline> runs,
  TextStyle style,
  FontWeight boldFontWeight,
  List<FontVariation>? boldFontVariations, {
  ({int start, int end})? range,
}) {
  if (range != null && range.end <= range.start) return null;
  final children = <InlineSpan>[];
  var cursor = 0;
  for (final run in runs) {
    final runStart = cursor;
    cursor += run.text.length;
    if (range != null) {
      if (runStart >= range.end) break;
      if (cursor <= range.start) continue;
    }
    final localStart =
        range == null || range.start <= runStart ? 0 : range.start - runStart;
    final localEnd = range == null
        ? run.text.length
        : (range.end - runStart).clamp(0, run.text.length);
    if (localStart >= localEnd) continue;
    children.add(
      TextSpan(
        text: run.text.substring(localStart, localEnd),
        style: TextStyle(
          fontWeight: run.bold ? boldFontWeight : null,
          fontVariations: run.bold ? boldFontVariations : null,
          fontStyle: run.italic ? FontStyle.italic : null,
          decoration: run.underline ? TextDecoration.underline : null,
        ),
      ),
    );
  }
  if (children.isEmpty) return null;
  return TextSpan(style: style, children: children);
}

({TextSpan span, String sliceDisplay}) _buildEntrySliceSpan({
  required PagedEntry entry,
  required TextStyle style,
  required double indentEm,
  required String displayText,
  required FontWeight boldFontWeight,
  List<FontVariation>? boldFontVariations,
}) {
  final block = entry.block;
  final origText = block.text;
  final start = entry.startOffset.clamp(0, origText.length);
  final end = (start + entry.text.length).clamp(start, origText.length);
  final baseFontSize = style.fontSize ?? 18;
  final indentSpan = buildFirstLineIndentSpan(indentEm, baseFontSize);
  final usesInlines =
      (block.type == EpubBlockType.paragraph ||
              block.type == EpubBlockType.quote ||
              block.type == EpubBlockType.listItem) &&
          block.inlines.isNotEmpty;

  if (!usesInlines || block.inlines.map((i) => i.text).join() != origText) {
    final sliceDisplay = displayText == origText
        ? entry.text
        : sliceDisplayByOriginalRange(displayText, start, end);
    return (
      span: indentSpan == null
          ? TextSpan(text: sliceDisplay, style: style)
          : TextSpan(
              style: style,
              children: [indentSpan, TextSpan(text: sliceDisplay)],
            ),
      sliceDisplay: sliceDisplay,
    );
  }

  final children = <InlineSpan>[
    ?indentSpan,
  ];
  final buffer = StringBuffer();
  var cursor = 0;
  for (final inline in block.inlines) {
    final runStart = cursor;
    cursor += inline.text.length;
    if (runStart >= end) break;
    if (cursor <= start) continue;
    final localStart = start <= runStart ? 0 : start - runStart;
    final localEnd = (end - runStart).clamp(0, inline.text.length);
    if (localStart >= localEnd) continue;
    final runText = displayText == origText
        ? inline.text.substring(localStart, localEnd)
        : sliceDisplayByOriginalRange(
            displayText,
            runStart + localStart,
            runStart + localEnd,
          );
    buffer.write(runText);
    children.add(
      TextSpan(
        text: runText,
        style: TextStyle(
          fontWeight: inline.bold ? boldFontWeight : null,
          fontVariations: inline.bold ? boldFontVariations : null,
          fontStyle: inline.italic ? FontStyle.italic : null,
          decoration: inline.underline ? TextDecoration.underline : null,
          fontSize: baseFontSize * inline.fontScale,
        ),
      ),
    );
  }
  return (
    span: TextSpan(style: style, children: children),
    sliceDisplay: buffer.toString(),
  );
}

/// Maps how many pixels of a text block have scrolled past the anchor line to
/// the visible line's character offset in [text].
ScrollIntraBlockOffset measureScrollOffset({
  required String text,
  required TextStyle style,
  required double maxWidth,
  required double indentEm,
  required double scrolledPixelsInText,
  String? displayText,
  TextAlign textAlign = TextAlign.start,
}) {
  if (text.isEmpty || maxWidth <= 20 || scrolledPixelsInText <= 0.5) {
    return const ScrollIntraBlockOffset(offset: 0, pixel: 0);
  }
  final rendered = displayText ?? text;
  final fontSize = style.fontSize ?? 18;
  final indentSpan = buildFirstLineIndentSpan(indentEm, fontSize);
  final indentChars = firstLineIndentCodeUnits(indentEm);
  final placeholders =
      firstLineIndentPlaceholderDimensions(indentEm, fontSize);
  final painter = TextPainter(
    text: indentSpan == null
        ? TextSpan(text: rendered, style: style)
        : TextSpan(
            style: style,
            children: [indentSpan, TextSpan(text: rendered)],
          ),
    textAlign: textAlign,
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  try {
    if (placeholders.isNotEmpty) {
      painter.setPlaceholderDimensions(placeholders);
    }
    painter.layout(maxWidth: maxWidth);
    final metrics = painter.computeLineMetrics();
    if (metrics.isEmpty) {
      return ScrollIntraBlockOffset(
        offset: 0,
        pixel: scrolledPixelsInText.round().clamp(0, 1 << 30),
      );
    }

    var y = 0.0;
    var selectedTop = 0.0;
    var selectedHeight = metrics.first.height;
    var found = false;
    for (final metric in metrics) {
      if (y + metric.height > scrolledPixelsInText) {
        selectedTop = y;
        selectedHeight = metric.height;
        found = true;
        break;
      }
      y += metric.height;
    }
    if (!found) {
      final last = metrics.last;
      selectedTop = (y - last.height).clamp(0.0, y);
      selectedHeight = last.height;
    }

    final position = painter.getPositionForOffset(
      Offset(0, selectedTop + selectedHeight / 2),
    );
    final range = painter.getLineBoundary(position);
    final displayOffset = (range.start - indentChars).clamp(0, rendered.length);
    final charOffset = displayText == null
        ? displayOffset
        : displayOffsetToOriginal(displayText, displayOffset)
            .clamp(0, text.length);
    final clampedPixel = scrolledPixelsInText
        .round()
        .clamp(0, painter.height.ceil().clamp(0, 1 << 30));
    return ScrollIntraBlockOffset(offset: charOffset, pixel: clampedPixel);
  } finally {
    painter.dispose();
  }
}

/// Computes the vertical pixel top offset inside [text] for [charOffset] under
/// the current typography metrics.
double measurePixelForOffset({
  required String text,
  required TextStyle style,
  required double maxWidth,
  required double indentEm,
  required int charOffset,
  String? displayText,
  TextAlign textAlign = TextAlign.start,
}) {
  if (text.isEmpty || maxWidth <= 20 || charOffset <= 0) return 0;
  final rendered = displayText ?? text;
  final fontSize = style.fontSize ?? 18;
  final indentSpan = buildFirstLineIndentSpan(indentEm, fontSize);
  final indentChars = firstLineIndentCodeUnits(indentEm);
  final placeholders =
      firstLineIndentPlaceholderDimensions(indentEm, fontSize);
  final painter = TextPainter(
    text: indentSpan == null
        ? TextSpan(text: rendered, style: style)
        : TextSpan(
            style: style,
            children: [indentSpan, TextSpan(text: rendered)],
          ),
    textAlign: textAlign,
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  try {
    if (placeholders.isNotEmpty) {
      painter.setPlaceholderDimensions(placeholders);
    }
    painter.layout(maxWidth: maxWidth);
    final metrics = painter.computeLineMetrics();
    if (metrics.isEmpty) return 0;

    final displayCharOffset = displayText == null
        ? charOffset
        : originalOffsetToDisplay(
            displayText,
            charOffset,
            preferAfterSoftHyphen: true,
          );
    final target =
        (displayCharOffset + indentChars).clamp(0, indentChars + rendered.length);
    var y = 0.0;
    for (var i = 0; i < metrics.length; i++) {
      final metric = metrics[i];
      final position = painter.getPositionForOffset(
        Offset(0, y + metric.height / 2),
      );
      final range = painter.getLineBoundary(position);
      if (target < range.end || i == metrics.length - 1) {
        return y;
      }
      y += metric.height;
    }
    return 0;
  } finally {
    painter.dispose();
  }
}

/// Converts a pixel offset inside a scrolled list item into the `alignment`
/// expected by `ScrollablePositionedList` so that the target line sits at
/// [originFraction] of the scroll viewport height.
double scrollAlignmentForPixel({
  required double blockPixelOffset,
  required double viewportHeight,
  double originFraction = 0.0,
}) {
  if (viewportHeight <= 0) return originFraction.clamp(0.0, 1.0);
  return originFraction - (blockPixelOffset / viewportHeight);
}
