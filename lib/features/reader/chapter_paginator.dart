import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../domain/reader/epub_document.dart';
import '../../domain/reader/first_line_indent.dart';
import '../../domain/reader/hyphenator.dart';
import '../../domain/reader/non_paragraph_lookup.dart';

class PagedEntry {
  const PagedEntry({
    required this.block,
    required this.index,
    required this.text,
    this.translation = false,
    this.startsParagraph = true,
    this.startOffset = 0,
    this.spacingBefore = 0,
    this.cellRanges,
  });

  final EpubBlock block;
  final int index;
  final String text;
  final bool translation;
  final bool startsParagraph;
  final int startOffset;
  final double spacingBefore;
  final List<({int start, int end})>? cellRanges;
}

class ChapterPage {
  const ChapterPage({required this.entries, required this.firstBlock});

  final List<PagedEntry> entries;
  final int firstBlock;
}

/// Splits one chapter into pages by measuring text with TextPainter.
/// Only the current chapter is laid out, matching mainstream readers.
class ChapterPaginator {
  const ChapterPaginator();

  List<ChapterPage> paginate({
    required List<EpubBlock> blocks,
    required Map<int, String> translations,
    required TextStyle Function(EpubBlock) styleFor,
    required TextStyle translationStyle,
    required double width,
    required double height,
    required double gap,
    required double Function(EpubBlock) indentEmFor,
    required double Function(EpubBlock) paragraphSpacingFor,
    TextAlign Function(EpubBlock)? textAlignFor,
    String Function(EpubBlock)? displayTextFor,
    FontWeight? boldFontWeight,
    List<FontVariation>? boldFontVariations,
    bool keepTranslationTogether = true,
  }) {
    if (width <= 40 || height <= 40) {
      return const [ChapterPage(entries: [], firstBlock: 0)];
    }
    final pages = <ChapterPage>[];
    var entries = <PagedEntry>[];
    var used = 0.0;
    var firstBlock = 0;

    void flush(int nextFirstBlock) {
      if (entries.isEmpty) return;
      pages.add(ChapterPage(entries: entries, firstBlock: firstBlock));
      entries = <PagedEntry>[];
      used = 0;
      firstBlock = nextFirstBlock;
    }

    for (var index = 0; index < blocks.length; index++) {
      final block = blocks[index];
      final paragraphSpacing = paragraphSpacingFor(block);

      if (block.type == EpubBlockType.image) {
        final imageHeight = ChapterPaginator.imageDisplayHeight(block, width) + 16;
        final translated = translations[index];
        final tHeight = translated == null
            ? 0.0
            : ChapterPaginator.measureTextHeight(
                  translated,
                  translationStyle,
                  width - 30,
                ) +
                30;
        if (keepTranslationTogether &&
            translated != null &&
            entries.isNotEmpty &&
            imageHeight + tHeight <= height &&
            used + paragraphSpacing + imageHeight + tHeight > height) {
          flush(index);
        }
        if (entries.isNotEmpty) {
          if (used + paragraphSpacing + imageHeight > height) {
            flush(index);
          } else {
            used += paragraphSpacing;
          }
        }
        entries.add(PagedEntry(
          block: block,
          index: index,
          text: '',
          spacingBefore: entries.isEmpty ? 0 : paragraphSpacing,
        ));
        used += imageHeight;
        if (translated != null) {
          if (entries.isNotEmpty && used + tHeight > height) {
            flush(index);
          }
          entries.add(
            PagedEntry(
              block: block,
              index: index,
              text: translated,
              translation: true,
            ),
          );
          used += tHeight;
        }
        continue;
      }

      if (block.type == EpubBlockType.tableRow && block.cells.isNotEmpty) {
        final style = styleFor(block);
        final cellCount = block.cells.length;
        final cellWidth = tableCellWidth(width, cellCount);
        final cellLines = <List<({int start, int end, double height})>>[];
        var totalRowHeight = 0.0;

        for (final runs in block.cells) {
          final plain = runs.map((r) => r.text).join();
          if (plain.isEmpty) {
            cellLines.add(const []);
            continue;
          }
          final painter = TextPainter(
            text: TextSpan(
              style: style,
              children: [
                for (final run in runs)
                  TextSpan(
                    text: run.text,
                    style: TextStyle(
                      fontWeight: run.bold
                          ? (boldFontWeight ?? FontWeight.bold)
                          : null,
                      fontVariations: run.bold ? boldFontVariations : null,
                      fontStyle: run.italic ? FontStyle.italic : null,
                      decoration:
                          run.underline ? TextDecoration.underline : null,
                    ),
                  ),
              ],
            ),
            textDirection: TextDirection.ltr,
            maxLines: null,
          )..layout(maxWidth: cellWidth);

          final metrics = painter.computeLineMetrics();
          final lines = <({int start, int end, double height})>[];
          var y = 0.0;
          var cellHeight = 0.0;
          for (final metric in metrics) {
            final pos = painter.getPositionForOffset(
              Offset(0, y + metric.height / 2),
            );
            final range = painter.getLineBoundary(pos);
            final start = range.start.clamp(0, plain.length);
            final end = range.end.clamp(start, plain.length);
            y += metric.height;
            if (end > start) {
              lines.add((start: start, end: end, height: metric.height));
              cellHeight += metric.height;
            }
          }
          cellLines.add(lines);
          totalRowHeight = math.max(totalRowHeight, cellHeight);
        }

        if (totalRowHeight <= 0) continue;

        final translated = translations[index];
        final tHeight = translated == null
            ? 0.0
            : ChapterPaginator.measureTextHeight(
                  translated,
                  translationStyle,
                  width - 30,
                ) +
                30;
        if (keepTranslationTogether &&
            translated != null &&
            entries.isNotEmpty &&
            tableRowVerticalPadding + totalRowHeight + tHeight <= height &&
            used +
                    paragraphSpacing +
                    tableRowVerticalPadding +
                    totalRowHeight +
                    tHeight >
                height) {
          flush(index);
        }

        final lineCursors = List<int>.filled(cellCount, 0);
        var firstSlice = true;
        while (true) {
          var minStepHeight = 0.0;
          var hasRemaining = false;
          for (var c = 0; c < cellCount; c++) {
            final cur = lineCursors[c];
            if (cur < cellLines[c].length) {
              hasRemaining = true;
              minStepHeight =
                  math.max(minStepHeight, cellLines[c][cur].height);
            }
          }
          if (!hasRemaining) break;

          var spacingBefore = 0.0;
          if (entries.isNotEmpty) {
            final extra = firstSlice ? paragraphSpacing : 0.0;
            if (used + extra + tableRowVerticalPadding + minStepHeight > height) {
              flush(index);
            } else if (firstSlice) {
              used += paragraphSpacing;
              spacingBefore = paragraphSpacing;
            }
          }

          final available =
              (height - used - tableRowVerticalPadding).clamp(0.0, height).toDouble();
          final cellRanges = <({int start, int end})>[];
          var sliceHeight = 0.0;

          for (var c = 0; c < cellCount; c++) {
            final lines = cellLines[c];
            var cur = lineCursors[c];
            if (cur >= lines.length) {
              cellRanges.add(const (start: 0, end: 0));
              continue;
            }
            final startIdx = lines[cur].start;
            var endIdx = startIdx;
            var colHeight = 0.0;
            while (cur < lines.length) {
              final lineH = lines[cur].height;
              if ((entries.isNotEmpty || colHeight > 0) &&
                  colHeight + lineH > available + 0.01) {
                break;
              }
              endIdx = lines[cur].end;
              colHeight += lineH;
              cur++;
            }
            lineCursors[c] = cur;
            cellRanges.add((start: startIdx, end: endIdx));
            sliceHeight = math.max(sliceHeight, colHeight);
          }

          final sliceStartOffset = firstSlice
              ? 0
              : cellRanges.fold<int>(0, (sum, r) => sum + r.start);
          entries.add(
            PagedEntry(
              block: block,
              index: index,
              text: block.text,
              startsParagraph: firstSlice,
              startOffset: sliceStartOffset,
              spacingBefore: spacingBefore,
              cellRanges: cellRanges,
            ),
          );
          used += tableRowVerticalPadding + sliceHeight;
          firstSlice = false;

          var stillMore = false;
          for (var c = 0; c < cellCount; c++) {
            if (lineCursors[c] < cellLines[c].length) {
              stillMore = true;
              break;
            }
          }
          if (stillMore) {
            flush(index);
          }
        }

        if (translated != null) {
          if (entries.isNotEmpty && used + tHeight > height) {
            flush(index);
          }
          entries.add(
            PagedEntry(
              block: block,
              index: index,
              text: translated,
              translation: true,
            ),
          );
          used += tHeight;
        }
        continue;
      }

      final style = styleFor(block);
      final origText = block.text;
      if (origText.trim().isEmpty) continue;
      final displayText = displayTextFor?.call(block) ?? origText;
      final align = textAlignFor?.call(block) ?? TextAlign.start;
      final indentEm = indentEmFor(block);
      final indentChars = firstLineIndentCodeUnits(indentEm);
      final fontSize = style.fontSize ?? 18;
      final placeholders =
          firstLineIndentPlaceholderDimensions(indentEm, fontSize);
      final effectiveWidth = effectiveWidthForBlock(block, style, width);
      final preVerticalPadding = block.type == EpubBlockType.pre ? 16.0 : 0.0;

      final builtSpan = buildMeasuredSpan(
        block: block,
        origText: origText,
        displayText: displayText,
        style: style,
        indentEm: indentEm,
        boldFontWeight: boldFontWeight ?? FontWeight.bold,
        boldFontVariations: boldFontVariations,
      );
      final measuredDisplayText = builtSpan.measuredDisplayText;

      final painter = TextPainter(
        text: builtSpan.span,
        textAlign: align,
        textDirection: TextDirection.ltr,
        maxLines: null,
      );
      if (placeholders.isNotEmpty) {
        painter.setPlaceholderDimensions(placeholders);
      }
      painter.layout(maxWidth: effectiveWidth);
      final metrics = painter.computeLineMetrics();
      if (metrics.isEmpty) continue;

      final translated = translations[index];
      final tHeight = translated == null
          ? 0.0
          : measureTextHeight(translated, translationStyle, width - 30) + 30;
      if (keepTranslationTogether && translated != null && entries.isNotEmpty) {
        final blockTotalHeight =
            preVerticalPadding +
            metrics.fold<double>(0.0, (sum, m) => sum + m.height);
        if (blockTotalHeight + tHeight <= height &&
            used + paragraphSpacing + blockTotalHeight + tHeight > height) {
          flush(index);
        }
      }

      if (entries.isNotEmpty) {
        if (used + paragraphSpacing + preVerticalPadding + metrics.first.height >
            height) {
          flush(index);
        } else {
          used += paragraphSpacing;
        }
      }

      var y = 0.0;
      var lineIndex = 0;
      int? chunkStart;
      var chunkEnd = 0;
      var chunkStartsParagraph = false;
      var chunkSpacingBefore = 0.0;

      void emitChunk() {
        final start = chunkStart;
        if (start == null || chunkEnd <= start) return;
        entries.add(
          PagedEntry(
            block: block,
            index: index,
            text: origText.substring(start, chunkEnd),
            startsParagraph: chunkStartsParagraph,
            startOffset: start,
            spacingBefore: chunkSpacingBefore,
          ),
        );
        chunkStart = null;
        chunkEnd = 0;
        chunkStartsParagraph = false;
        chunkSpacingBefore = 0;
      }

      for (final metric in metrics) {
        final position =
            painter.getPositionForOffset(Offset(0, y + metric.height / 2));
        final range = painter.getLineBoundary(position);
        final displayLineStart =
            (range.start - indentChars).clamp(0, measuredDisplayText.length);
        final displayLineEnd = (range.end - indentChars)
            .clamp(displayLineStart, measuredDisplayText.length);
        final origLineStart =
            displayOffsetToOriginal(measuredDisplayText, displayLineStart)
                .clamp(0, origText.length);
        final origLineEnd =
            displayOffsetToOriginal(measuredDisplayText, displayLineEnd)
                .clamp(origLineStart, origText.length);
        y += metric.height;
        lineIndex++;
        if (origLineEnd <= origLineStart) continue;
        final chunkExtra = chunkStart == null ? preVerticalPadding : 0.0;
        if ((entries.isNotEmpty || chunkStart != null) &&
            used + chunkExtra + metric.height > height) {
          emitChunk();
          flush(index);
        }
        if (chunkStart == null) {
          chunkStart = origLineStart;
          chunkEnd = origLineEnd;
          chunkStartsParagraph = lineIndex == 1;
          chunkSpacingBefore =
              lineIndex == 1 ? (entries.isEmpty ? 0 : paragraphSpacing) : 0;
          used += preVerticalPadding;
        } else {
          chunkEnd = origLineEnd;
        }
        used += metric.height;
      }
      emitChunk();

      if (translated != null) {
        if (entries.isNotEmpty && used + tHeight > height) {
          flush(index);
        }
        entries.add(
          PagedEntry(
            block: block,
            index: index,
            text: translated,
            translation: true,
          ),
        );
        used += tHeight;
      }
    }
    flush(blocks.length - 1);
    if (pages.isEmpty) {
      pages.add(const ChapterPage(entries: [], firstBlock: 0));
    }
    return pages;
  }

  static double effectiveWidthForBlock(
    EpubBlock block,
    TextStyle style,
    double width,
  ) {
    switch (block.type) {
      case EpubBlockType.quote:
        return (width - 15).clamp(40.0, width).toDouble();
      case EpubBlockType.pre:
        return (width - 16).clamp(40.0, width).toDouble();
      case EpubBlockType.listItem:
        final bulletPainter = TextPainter(
          text: TextSpan(text: '• ', style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        final bulletReserve =
            math.max(bulletPainter.width, (style.fontSize ?? 18) * 0.8);
        return (width - bulletReserve).clamp(40.0, width).toDouble();
      default:
        return width;
    }
  }

  static ({TextSpan span, String measuredDisplayText}) buildMeasuredSpan({
    required EpubBlock block,
    required String origText,
    required String displayText,
    required TextStyle style,
    required double indentEm,
    required FontWeight boldFontWeight,
    List<FontVariation>? boldFontVariations,
  }) {
    final baseFontSize = style.fontSize ?? 18;
    final indentSpan = buildFirstLineIndentSpan(indentEm, baseFontSize);
    final usesInlines =
        (block.type == EpubBlockType.paragraph ||
                block.type == EpubBlockType.quote ||
                block.type == EpubBlockType.listItem) &&
            block.inlines.isNotEmpty;
    if (!usesInlines) {
      return (
        span: indentSpan == null
            ? TextSpan(text: displayText, style: style)
            : TextSpan(
                style: style,
                children: [indentSpan, TextSpan(text: displayText)],
              ),
        measuredDisplayText: displayText,
      );
    }

    final joined = block.inlines.map((i) => i.text).join();
    if (joined != origText) {
      return (
        span: indentSpan == null
            ? TextSpan(text: displayText, style: style)
            : TextSpan(
                style: style,
                children: [indentSpan, TextSpan(text: displayText)],
              ),
        measuredDisplayText: displayText,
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
      final runText = displayText == origText
          ? inline.text
          : sliceDisplayByOriginalRange(displayText, runStart, cursor);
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
      measuredDisplayText: buffer.toString(),
    );
  }

  static double imageDisplayHeight(EpubBlock block, double width) {
    final w = block.imageWidth;
    final h = block.imageHeight;
    if (w > 0 && h > 0) {
      // Tiny decorative images render at their intrinsic size.
      if (w < 40 || h < 40) return h.toDouble().clamp(1.0, 220.0);
      final natural = width * h / w;
      return natural.clamp(40.0, 420.0);
    }
    return 220;
  }

  static double measureTextHeight(String text, TextStyle style, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: width);
    return painter.height;
  }
}
