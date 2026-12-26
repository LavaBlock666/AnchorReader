import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../domain/glossary/glossary_term.dart';
import '../../domain/reader/epub/epub_document.dart';
import '../../domain/reader/typography/first_line_indent.dart';
import '../../domain/reader/typography/forced_hyphenation.dart';
import '../../domain/reader/typography/hyphenator.dart';
import '../../domain/reader/typography/image_layout.dart';
import '../../domain/reader/interaction/non_paragraph_lookup.dart';
import '../../domain/reader/translation/translation_rich_text.dart';
import '../../domain/reader/typography/visible_hyphenation.dart';
import '../../domain/translation/inline_format_tags.dart';
import '../../domain/translation/sentence_splitter.dart';

class PagedCarryoverBlock {
  const PagedCarryoverBlock({
    required this.sourceChapterIndex,
    required this.blockIndex,
    required this.block,
  });

  final int sourceChapterIndex;
  final int blockIndex;
  final EpubBlock block;
}

class PagedEntry {
  const PagedEntry({
    required this.block,
    required this.index,
    required this.text,
    this.translation = false,
    this.startsParagraph = true,
    this.startOffset = 0,
    this.spacingBefore = 0,
    this.trailingHyphen = false,
    this.sourceChapterIndex,
    this.sentenceIndex,
    this.sourceSliceStart,
    this.sourceSliceEnd,
    this.cellRanges,
    this.cellTranslations,
    this.cellTrailingHyphens,
  });

  final EpubBlock block;
  final int index;
  final String text;
  final bool translation;
  final bool startsParagraph;
  final int startOffset;
  final double spacingBefore;
  final bool trailingHyphen;
  final int? sourceChapterIndex;
  final int? sentenceIndex;
  final int? sourceSliceStart;
  final int? sourceSliceEnd;
  final List<({int start, int end})>? cellRanges;
  final Map<int, String>? cellTranslations;
  final Map<int, bool>? cellTrailingHyphens;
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
    Map<int, Map<int, String>> tableCellTranslations = const {},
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
    Set<int> pageBreakBeforeBlocks = const <int>{},
    bool preserveFirstLetterStyle = true,
    double translationHorizontalOverhead = 30.0,
    double translationVerticalOverhead = 30.0,
    double translationIndentEm = 0.0,
    TextStyle Function(EpubBlock, TextStyle)? translationStyleForBlock,
    List<PagedCarryoverBlock> leadingCarryoverBlocks =
        const <PagedCarryoverBlock>[],
    bool interleaveSentences = false,
    SentenceMergeMode sentenceMergeMode = SentenceMergeMode.balanced,
    Map<int, List<String>> sentenceTranslations = const <int, List<String>>{},
    Map<int, String> carryoverTranslations = const <int, String>{},
    List<GlossaryTerm> activeTerms = const <GlossaryTerm>[],
    int maxTermsPerChunk = SentenceSplitter.defaultSafeTermsPerChunk,
    bool preserveInlineFormatTags = true,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    if (width <= 40 || height <= 40) {
      return const [ChapterPage(entries: [], firstBlock: 0)];
    }
    final translationWidth =
        (width - translationHorizontalOverhead).clamp(40.0, width).toDouble();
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

    bool currentPageHasOnlyHeader() =>
        entries.isNotEmpty &&
        entries.any(
          (e) => !e.translation && e.block.type == EpubBlockType.heading,
        ) &&
        entries.every(
          (e) =>
              !e.translation &&
              (e.block.type == EpubBlockType.heading ||
                  e.block.type == EpubBlockType.image),
        );

    for (final carryover in leadingCarryoverBlocks) {
      final block = carryover.block;
      final paragraphSpacing = paragraphSpacingFor(block);
      final carryTranslated = carryoverTranslations[carryover.blockIndex];
      final carryTStyle = carryTranslated == null
          ? null
          : (translationStyleForBlock?.call(block, translationStyle) ??
              translationStyle);
      final carryTHeight = (carryTranslated == null || carryTStyle == null)
          ? 0.0
          : ChapterPaginator.measureTextHeight(
                carryTranslated,
                carryTStyle,
                translationWidth,
                indentEm: indentEmFor(block),
              ) +
              translationVerticalOverhead;
      if (block.type == EpubBlockType.image) {
        final maxImageHeight = (height - 16.0).clamp(80.0, double.infinity);
        final imageHeight =
            ChapterPaginator.imageDisplayHeight(
              block,
              width,
              maxHeight: maxImageHeight,
            ) +
            16;
        if (keepTranslationTogether &&
            carryTranslated != null &&
            entries.isNotEmpty &&
            imageHeight + carryTHeight <= height &&
            used + paragraphSpacing + imageHeight + carryTHeight > height) {
          flush(0);
        }
        if (entries.isNotEmpty) {
          if (used + paragraphSpacing + imageHeight > height) {
            flush(0);
          } else {
            used += paragraphSpacing;
          }
        }
        entries.add(
          PagedEntry(
            block: block,
            index: carryover.blockIndex,
            text: '',
            spacingBefore: entries.isEmpty ? 0 : paragraphSpacing,
            sourceChapterIndex: carryover.sourceChapterIndex,
          ),
        );
        used += imageHeight;
        if (carryTranslated != null) {
          if (entries.isNotEmpty && used + carryTHeight > height) {
            flush(0);
          }
          entries.add(
            PagedEntry(
              block: block,
              index: carryover.blockIndex,
              text: carryTranslated,
              translation: true,
              sourceChapterIndex: carryover.sourceChapterIndex,
            ),
          );
          used += carryTHeight;
        }
        continue;
      }

      final style = styleFor(block);
      final origText = block.text;
      if (origText.trim().isEmpty) continue;
      final effectiveWidth = effectiveWidthForBlock(block, style, width);
      final displayText = displayTextFor?.call(block) ?? origText;
      final align = textAlignFor?.call(block) ?? TextAlign.start;
      final indentEm = indentEmFor(block);
      final indentChars = firstLineIndentCodeUnits(indentEm);
      final fontSize = style.fontSize ?? 18;
      final placeholders =
          firstLineIndentPlaceholderDimensions(indentEm, fontSize);
      final builtSpan = buildMeasuredSpan(
        block: block,
        origText: origText,
        displayText: displayText,
        style: style,
        indentEm: indentEm,
        boldFontWeight: boldFontWeight ?? FontWeight.bold,
        boldFontVariations: boldFontVariations,
        preserveFirstLetterStyle: preserveFirstLetterStyle,
      );
      final painter = TextPainter(
        text: builtSpan.span,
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
        if (metrics.isEmpty) continue;
        if (entries.isNotEmpty) {
          if (used + paragraphSpacing + metrics.first.height > height) {
            flush(0);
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
        void emitCarryChunk() {
          final start = chunkStart;
          if (start == null || chunkEnd <= start) return;
          entries.add(
            PagedEntry(
              block: block,
              index: carryover.blockIndex,
              text: origText.substring(start, chunkEnd),
              startsParagraph: chunkStartsParagraph,
              startOffset: start,
              spacingBefore: chunkSpacingBefore,
              sourceChapterIndex: carryover.sourceChapterIndex,
            ),
          );
          chunkStart = null;
          chunkEnd = 0;
          chunkStartsParagraph = false;
          chunkSpacingBefore = 0;
        }
        for (final metric in metrics) {
          final pos = painter.getPositionForOffset(
            Offset(0, y + metric.height / 2),
          );
          final range = painter.getLineBoundary(pos);
          final dispStart =
              (range.start - indentChars).clamp(0, builtSpan.measuredDisplayText.length);
          final dispEnd = (range.end - indentChars)
              .clamp(dispStart, builtSpan.measuredDisplayText.length);
          final origStart = displayOffsetToOriginal(
            builtSpan.measuredDisplayText,
            dispStart,
          ).clamp(0, origText.length);
          final origEnd = displayOffsetToOriginal(
            builtSpan.measuredDisplayText,
            dispEnd,
          ).clamp(origStart, origText.length);
          y += metric.height;
          lineIndex++;
          if (origEnd <= origStart) continue;
          if ((entries.isNotEmpty || chunkStart != null) &&
              used + metric.height > height) {
            emitCarryChunk();
            flush(0);
          }
          if (chunkStart == null) {
            chunkStart = origStart;
            chunkEnd = origEnd;
            chunkStartsParagraph = lineIndex == 1;
            chunkSpacingBefore =
                lineIndex == 1 ? (entries.isEmpty ? 0 : paragraphSpacing) : 0;
          } else {
            chunkEnd = origEnd;
          }
          used += metric.height;
        }
        emitCarryChunk();
      } finally {
        painter.dispose();
      }
      if (carryTranslated != null && carryTranslated.trim().isNotEmpty) {
        if (entries.isNotEmpty && used + carryTHeight > height) {
          flush(0);
        }
        entries.add(
          PagedEntry(
            block: block,
            index: carryover.blockIndex,
            text: carryTranslated,
            translation: true,
            sourceChapterIndex: carryover.sourceChapterIndex,
          ),
        );
        used += carryTHeight;
      }
    }

    for (var index = 0; index < blocks.length; index++) {
      if (index > 0 &&
          entries.isNotEmpty &&
          pageBreakBeforeBlocks.contains(index)) {
        flush(index);
      }
      final block = blocks[index];
      final paragraphSpacing = paragraphSpacingFor(block);

      if (block.type == EpubBlockType.image) {
        final maxImageHeight = (height - 16.0).clamp(80.0, double.infinity);
        final imageHeight =
            ChapterPaginator.imageDisplayHeight(
              block,
              width,
              maxHeight: maxImageHeight,
            ) +
            16;
        final translated = translations[index];
        final blockTStyle =
            translationStyleForBlock?.call(block, translationStyle) ??
                translationStyle;
        final tHeight = translated == null
            ? 0.0
            : ChapterPaginator.measureTextHeight(
                  translated,
                  blockTStyle,
                  translationWidth,
                  indentEm: indentEmFor(block),
                ) +
                translationVerticalOverhead;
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
        final effectiveBoldWeight = boldFontWeight ?? FontWeight.bold;
        final cellCount = block.cells.length;
        final cellWidth = tableCellWidth(width, cellCount);
        final cellDisplayTexts = <String>[];
        final cellLines = <List<({int start, int end, double height})>>[];
        final cellHeights = <double>[];

        for (final runs in block.cells) {
          final plain = runs.map((r) => r.text).join();
          if (plain.isEmpty) {
            cellDisplayTexts.add('');
            cellLines.add(const []);
            cellHeights.add(0.0);
            continue;
          }
          final hasBold = runs.any((r) => r.bold);
          final measureStyle = hasBold
              ? style.copyWith(
                  fontWeight: effectiveBoldWeight,
                  fontVariations: boldFontVariations,
                )
              : style;
          final candidateCell = insertForcedWordHyphens(
            plain,
            style: measureStyle,
            maxWidth: cellWidth,
            hyphenator: Hyphenator.shared,
          );
          final displayCell = materializeVisibleHyphens(
            origText: plain,
            candidateText: candidateCell,
            style: measureStyle,
            maxWidth: cellWidth,
            textScaler: textScaler,
          );
          cellDisplayTexts.add(displayCell);

          final spanChildren = <InlineSpan>[];
          var cursor = 0;
          for (final run in runs) {
            final runStart = cursor;
            cursor += run.text.length;
            final runDisplay = displayCell == plain
                ? run.text
                : sliceDisplayByOriginalRange(displayCell, runStart, cursor);
            spanChildren.add(
              TextSpan(
                text: runDisplay,
                style: TextStyle(
                  fontWeight: run.bold ? effectiveBoldWeight : null,
                  fontVariations: run.bold ? boldFontVariations : null,
                  fontStyle: run.italic ? FontStyle.italic : null,
                  decoration: run.underline ? TextDecoration.underline : null,
                ),
              ),
            );
          }

          final painter = TextPainter(
            text: TextSpan(style: style, children: spanChildren),
            textDirection: TextDirection.ltr,
            textScaler: textScaler,
            maxLines: null,
          );
          final lines = <({int start, int end, double height})>[];
          var cellHeight = 0.0;
          try {
            painter.layout(maxWidth: cellWidth);
            final metrics = painter.computeLineMetrics();
            var y = 0.0;
            for (final metric in metrics) {
              final pos = painter.getPositionForOffset(
                Offset(0, y + metric.height / 2),
              );
              final range = painter.getLineBoundary(pos);
              final dStart = range.start.clamp(0, displayCell.length);
              final dEnd = range.end.clamp(dStart, displayCell.length);
              final start = displayCell == plain
                  ? dStart
                  : displayOffsetToOriginal(displayCell, dStart);
              final end = displayCell == plain
                  ? dEnd
                  : displayOffsetToOriginal(displayCell, dEnd);
              y += metric.height;
              if (end > start) {
                lines.add((start: start, end: end, height: metric.height));
                cellHeight += metric.height;
              }
            }
          } finally {
            painter.dispose();
          }
          cellLines.add(lines);
          cellHeights.add(cellHeight);
        }

        final maxSourceHeight = cellHeights.fold<double>(0.0, math.max);
        if (maxSourceHeight <= 0) continue;

        final cellTrans = tableCellTranslations[index];
        final hasCellTrans = cellTrans != null && cellTrans.isNotEmpty;
        final translated = translations[index];

        final cellTransTexts = List<String?>.filled(cellCount, null);
        final cellTransLines =
            List<List<({int start, int end, double height})>>.generate(
          cellCount,
          (_) => const [],
        );
        final innerCellWidth = (cellWidth - 19.0).clamp(24.0, cellWidth);
        var maxCombinedColHeight = maxSourceHeight;

        if (hasCellTrans) {
          for (var c = 0; c < cellCount; c++) {
            final rawCell = cellTrans[c];
            if (rawCell == null || rawCell.trim().isEmpty) continue;
            final rawTr = stripInlineFormatTags(rawCell);
            if (rawTr.trim().isEmpty) continue;
            cellTransTexts[c] = rawTr;
            final tPainter = TextPainter(
              text: TextSpan(text: rawTr, style: translationStyle),
              textDirection: TextDirection.ltr,
              maxLines: null,
            );
            final tLines = <({int start, int end, double height})>[];
            var tColHeight = 0.0;
            try {
              tPainter.layout(maxWidth: innerCellWidth);
              final tMetrics = tPainter.computeLineMetrics();
              var ty = 0.0;
              for (final metric in tMetrics) {
                final pos = tPainter.getPositionForOffset(
                  Offset(0, ty + metric.height / 2),
                );
                final range = tPainter.getLineBoundary(pos);
                final start = range.start.clamp(0, rawTr.length);
                final end = range.end.clamp(start, rawTr.length);
                ty += metric.height;
                if (end > start) {
                  tLines.add((start: start, end: end, height: metric.height));
                  tColHeight += metric.height;
                }
              }
            } finally {
              tPainter.dispose();
            }
            if (tLines.isNotEmpty) {
              cellTransLines[c] = tLines;
              final combined = cellHeights[c] + 20.0 + tColHeight;
              if (combined > maxCombinedColHeight) {
                maxCombinedColHeight = combined;
              }
            }
          }
        }

        final legacyRowTHeight = (!hasCellTrans && translated != null)
            ? ChapterPaginator.measureTextHeight(
                  translated,
                  translationStyleForBlock?.call(block, translationStyle) ??
                      translationStyle,
                  translationWidth,
                  indentEm: indentEmFor(block),
                ) +
                translationVerticalOverhead
            : 0.0;
        final hasAnyRowTrans =
            hasCellTrans || (!hasCellTrans && translated != null);
        final combinedRowHeight = hasCellTrans
            ? tableRowVerticalPadding + maxCombinedColHeight
            : tableRowVerticalPadding + maxSourceHeight + legacyRowTHeight;
        if (keepTranslationTogether &&
            hasAnyRowTrans &&
            entries.isNotEmpty &&
            combinedRowHeight <= height &&
            used + paragraphSpacing + combinedRowHeight > height) {
          flush(index);
        }

        final lineCursors = List<int>.filled(cellCount, 0);
        final transCursors = List<int>.filled(cellCount, 0);
        var firstSlice = true;
        while (true) {
          var minStepHeight = 0.0;
          var hasRemaining = false;
          for (var c = 0; c < cellCount; c++) {
            final cur = lineCursors[c];
            final tCur = transCursors[c];
            if (cur < cellLines[c].length) {
              hasRemaining = true;
              minStepHeight =
                  math.max(minStepHeight, cellLines[c][cur].height);
            } else if (tCur < cellTransLines[c].length) {
              hasRemaining = true;
              final tOverhead = tCur == 0 ? 14.0 : 14.0;
              minStepHeight = math.max(
                minStepHeight,
                tOverhead + cellTransLines[c][tCur].height,
              );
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
          final sliceCellTranslations = <int, String>{};
          final sliceTrailingHyphens = <int, bool>{};
          var sliceHeight = 0.0;

          for (var c = 0; c < cellCount; c++) {
            final lines = cellLines[c];
            var cur = lineCursors[c];
            var colHeight = 0.0;
            if (cur >= lines.length) {
              cellRanges.add(const (start: 0, end: 0));
            } else {
              final startIdx = lines[cur].start;
              var endIdx = startIdx;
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
              if (cur < lines.length &&
                  hasSyntheticHyphenAtOriginalOffset(
                    cellDisplayTexts[c],
                    endIdx,
                  )) {
                sliceTrailingHyphens[c] = true;
              }
            }

            final tLines = cellTransLines[c];
            var tCur = transCursors[c];
            if (lineCursors[c] >= lines.length && tCur < tLines.length) {
              final rawTr = cellTransTexts[c]!;
              final hasSourceInSlice = colHeight > 0;
              final topMargin = (tCur == 0 && hasSourceInSlice) ? 6.0 : 0.0;
              final boxOverhead = topMargin + 14.0;
              final tStart = tLines[tCur].start;
              var tEnd = tStart;
              var tHeightUsed = 0.0;
              final initialT = tCur;
              while (tCur < tLines.length) {
                final lineH = tLines[tCur].height;
                final needed =
                    colHeight + boxOverhead + tHeightUsed + lineH;
                if ((entries.isNotEmpty || colHeight > 0 || tCur > initialT) &&
                    needed > available + 0.01) {
                  break;
                }
                tEnd = tLines[tCur].end;
                tHeightUsed += lineH;
                tCur++;
              }
              if (tEnd > tStart) {
                transCursors[c] = tCur;
                colHeight += boxOverhead + tHeightUsed;
                final trSlice = rawTr.substring(tStart, tEnd).trimRight();
                if (trSlice.isNotEmpty) {
                  sliceCellTranslations[c] = trSlice;
                }
              }
            }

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
              cellTranslations: sliceCellTranslations.isEmpty
                  ? null
                  : Map<int, String>.unmodifiable(sliceCellTranslations),
              cellTrailingHyphens: sliceTrailingHyphens.isEmpty
                  ? null
                  : Map<int, bool>.unmodifiable(sliceTrailingHyphens),
            ),
          );
          used += tableRowVerticalPadding + sliceHeight;
          firstSlice = false;

          var stillMore = false;
          for (var c = 0; c < cellCount; c++) {
            if (lineCursors[c] < cellLines[c].length ||
                transCursors[c] < cellTransLines[c].length) {
              stillMore = true;
              break;
            }
          }
          if (stillMore) {
            flush(index);
          }
        }

        if (!hasCellTrans && translated != null) {
          if (entries.isNotEmpty && used + legacyRowTHeight > height) {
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
          used += legacyRowTHeight;
        }
        continue;
      }

      final style = styleFor(block);
      final origText = block.text;
      if (origText.trim().isEmpty) continue;
      final effectiveWidth = effectiveWidthForBlock(block, style, width);
      final baseDisplay = displayTextFor?.call(block) ?? origText;
      final align = textAlignFor?.call(block) ?? TextAlign.start;
      final indentEm = indentEmFor(block);

      void layoutSegment({
        required EpubBlock measureBlock,
        required String segOrigText,
        required String segBaseDisplay,
        required double segIndentEm,
        required bool segStartsParagraph,
        required bool segPreserveFirstLetter,
        required int segOffsetBase,
        required double segSpacingBefore,
        required String? segTranslated,
        int? sentenceIndex,
        int? sourceSliceStart,
        int? sourceSliceEnd,
        bool checkOrphanHeading = false,
      }) {
        final candidateDisplay = measureBlock.type == EpubBlockType.pre
            ? segBaseDisplay
            : insertForcedWordHyphens(
                segBaseDisplay,
                style: style,
                maxWidth: effectiveWidth,
                hyphenator: Hyphenator.shared,
              );
        final displayText = measureBlock.type == EpubBlockType.pre
            ? candidateDisplay
            : materializeVisibleHyphens(
                origText: segOrigText,
                candidateText: candidateDisplay,
                style: style,
                maxWidth: effectiveWidth,
                textAlign: align,
                textScaler: textScaler,
                firstLineIndentEm: segIndentEm,
                inlines: (measureBlock.type == EpubBlockType.paragraph ||
                        measureBlock.type == EpubBlockType.quote ||
                        measureBlock.type == EpubBlockType.listItem)
                    ? measureBlock.inlines
                    : const <EpubInline>[],
                boldFontWeight: boldFontWeight ?? FontWeight.bold,
                boldFontVariations: boldFontVariations,
                preserveFirstLetterStyle: segPreserveFirstLetter,
              );
        final indentChars = firstLineIndentCodeUnits(segIndentEm);
        final fontSize = style.fontSize ?? 18;
        final placeholders =
            firstLineIndentPlaceholderDimensions(segIndentEm, fontSize);
        final preVerticalPadding =
            measureBlock.type == EpubBlockType.pre ? 16.0 : 0.0;

        final builtSpan = buildMeasuredSpan(
          block: measureBlock,
          origText: segOrigText,
          displayText: displayText,
          style: style,
          indentEm: segIndentEm,
          boldFontWeight: boldFontWeight ?? FontWeight.bold,
          boldFontVariations: boldFontVariations,
          preserveFirstLetterStyle: segPreserveFirstLetter,
        );
        final measuredDisplayText = builtSpan.measuredDisplayText;

        final painter = TextPainter(
          text: builtSpan.span,
          textAlign: align,
          textDirection: TextDirection.ltr,
          textScaler: textScaler,
          maxLines: null,
        );
        try {
          if (placeholders.isNotEmpty) {
            painter.setPlaceholderDimensions(placeholders);
          }
          painter.layout(maxWidth: effectiveWidth);
          final metrics = painter.computeLineMetrics();
          if (metrics.isEmpty) return;

          final blockTStyle =
              translationStyleForBlock?.call(block, translationStyle) ??
                  translationStyle;
          final tHeight = (segTranslated == null || segTranslated.trim().isEmpty)
              ? 0.0
              : measureTextHeight(
                    segTranslated,
                    blockTStyle,
                    translationWidth,
                    indentEm: segStartsParagraph ? segIndentEm : 0.0,
                    textScaler: textScaler,
                  ) +
                  translationVerticalOverhead;
          if (keepTranslationTogether &&
              segTranslated != null &&
              segTranslated.trim().isNotEmpty &&
              entries.isNotEmpty) {
            final blockTotalHeight =
                preVerticalPadding +
                metrics.fold<double>(0.0, (sum, m) => sum + m.height);
            final firstLineFits =
                used +
                    segSpacingBefore +
                    preVerticalPadding +
                    metrics.first.height <=
                height;
            if (!(segStartsParagraph &&
                    currentPageHasOnlyHeader() &&
                    firstLineFits) &&
                blockTotalHeight + tHeight <= height &&
                used + segSpacingBefore + blockTotalHeight + tHeight > height) {
              flush(index);
            }
          }

          if (checkOrphanHeading &&
              block.type == EpubBlockType.heading &&
              entries.isNotEmpty &&
              index + 1 < blocks.length &&
              !pageBreakBeforeBlocks.contains(index + 1)) {
            var followIdx = index + 1;
            while (followIdx < blocks.length &&
                blocks[followIdx].type != EpubBlockType.image &&
                blocks[followIdx].type != EpubBlockType.tableRow &&
                blocks[followIdx].text.trim().isEmpty &&
                !pageBreakBeforeBlocks.contains(followIdx)) {
              followIdx++;
            }
            if (followIdx < blocks.length &&
                !pageBreakBeforeBlocks.contains(followIdx)) {
              final headingHeight =
                  preVerticalPadding +
                  metrics.fold<double>(0.0, (sum, m) => sum + m.height);
              final nextBlock = blocks[followIdx];
              final nextSpacing = paragraphSpacingFor(nextBlock);
              var minFollowHeight = 0.0;
              if (nextBlock.type == EpubBlockType.image) {
                final maxImgH = (height - 16.0).clamp(80.0, double.infinity);
                final imgH = ChapterPaginator.imageDisplayHeight(
                      nextBlock,
                      width,
                      maxHeight: maxImgH,
                    ) +
                    16;
                minFollowHeight = nextSpacing + imgH;
                if (imgH <= 80.0 &&
                    followIdx + 1 < blocks.length &&
                    !pageBreakBeforeBlocks.contains(followIdx + 1) &&
                    blocks[followIdx + 1].type != EpubBlockType.image) {
                  final b2 = blocks[followIdx + 1];
                  final s2 = styleFor(b2);
                  final line2 = (s2.fontSize ?? 18.0) * (s2.height ?? 1.5);
                  minFollowHeight += paragraphSpacingFor(b2) +
                      line2 +
                      (b2.type == EpubBlockType.pre ? 16.0 : 0.0);
                }
              } else {
                final nextStyle = styleFor(nextBlock);
                final firstLineH =
                    (nextStyle.fontSize ?? 18.0) * (nextStyle.height ?? 1.5);
                minFollowHeight = nextSpacing +
                    firstLineH +
                    (nextBlock.type == EpubBlockType.pre ? 16.0 : 0.0);
              }
              if (used + segSpacingBefore + headingHeight + minFollowHeight >
                      height &&
                  headingHeight + minFollowHeight <= height) {
                flush(index);
              }
            }
          }

          if (entries.isNotEmpty) {
            if (used + segSpacingBefore + preVerticalPadding + metrics.first.height >
                height) {
              flush(index);
            } else {
              used += segSpacingBefore;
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
            final trailingHyphen = chunkEnd < segOrigText.length &&
                hasSyntheticHyphenAtOriginalOffset(
                  measuredDisplayText,
                  chunkEnd,
                );
            entries.add(
              PagedEntry(
                block: block,
                index: index,
                text: segOrigText.substring(start, chunkEnd),
                startsParagraph: chunkStartsParagraph,
                startOffset: segOffsetBase + start,
                spacingBefore: chunkSpacingBefore,
                trailingHyphen: trailingHyphen,
                sentenceIndex: sentenceIndex,
                sourceSliceStart: sourceSliceStart,
                sourceSliceEnd: sourceSliceEnd,
              ),
            );
            chunkStart = null;
            chunkEnd = 0;
            chunkStartsParagraph = false;
            chunkSpacingBefore = 0;
          }

          for (final metric in metrics) {
            final position = painter.getPositionForOffset(
              Offset(0, y + metric.height / 2),
            );
            final range = painter.getLineBoundary(position);
            final displayLineStart =
                (range.start - indentChars).clamp(0, measuredDisplayText.length);
            final displayLineEnd = (range.end - indentChars)
                .clamp(displayLineStart, measuredDisplayText.length);
            final origLineStart =
                displayOffsetToOriginal(measuredDisplayText, displayLineStart)
                    .clamp(0, segOrigText.length);
            final origLineEnd =
                displayOffsetToOriginal(measuredDisplayText, displayLineEnd)
                    .clamp(origLineStart, segOrigText.length);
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
              chunkStartsParagraph = segStartsParagraph && lineIndex == 1;
              chunkSpacingBefore =
                  lineIndex == 1 ? (entries.isEmpty ? 0 : segSpacingBefore) : 0;
              used += preVerticalPadding;
            } else {
              chunkEnd = origLineEnd;
            }
            used += metric.height;
          }
          emitChunk();

          if (segTranslated != null && segTranslated.trim().isNotEmpty) {
            if (entries.isNotEmpty && used + tHeight > height) {
              flush(index);
            }
            entries.add(
              PagedEntry(
                block: block,
                index: index,
                text: segTranslated,
                translation: true,
                sentenceIndex: sentenceIndex,
                sourceSliceStart: sourceSliceStart,
                sourceSliceEnd: sourceSliceEnd,
              ),
            );
            used += tHeight;
          }
        } finally {
          painter.dispose();
        }
      }

      final fullTranslation = translations[index];
      final supportsInterleave = interleaveSentences &&
          fullTranslation != null &&
          fullTranslation.trim().isNotEmpty &&
          (block.type == EpubBlockType.paragraph ||
              block.type == EpubBlockType.quote ||
              block.type == EpubBlockType.listItem);
      final interleaveItems = supportsInterleave
          ? resolveSentenceInterleaveItems(
              sourceText: origText,
              fullTranslation: fullTranslation,
              sentenceTargets: sentenceTranslations[index],
              mergeMode: sentenceMergeMode,
              activeTerms: activeTerms,
              maxTermsPerChunk: maxTermsPerChunk,
              sourceInlines: preserveInlineFormatTags ? block.inlines : null,
              preserveInlineFormatTags: preserveInlineFormatTags,
            )
          : null;

      if (interleaveItems != null && interleaveItems.length >= 2) {
        for (final item in interleaveItems) {
          final isFirstSent =
              item.sentenceIndex == 0 && item.source.start == 0;
          final slicedBlock = _sliceBlockForPagedSentence(
            block,
            item.source.start,
            item.source.end,
            keepFirstLetter: isFirstSent,
          );
          final rawSegBaseDisp = sliceDisplayByOriginalRange(
            baseDisplay,
            item.source.start,
            item.source.end,
          );
          final segBaseDisp = rawSegBaseDisp.replaceAll(
            RegExp('^$softHyphen+|$softHyphen+\$'),
            '',
          );
          layoutSegment(
            measureBlock: slicedBlock,
            segOrigText: item.source.text,
            segBaseDisplay: segBaseDisp,
            segIndentEm: isFirstSent ? indentEm : 0.0,
            segStartsParagraph: isFirstSent,
            segPreserveFirstLetter: preserveFirstLetterStyle && isFirstSent,
            segOffsetBase: item.source.start,
            segSpacingBefore: item.sentenceIndex == 0 ? paragraphSpacing : 4.0,
            segTranslated: item.translation,
            sentenceIndex: item.sentenceIndex,
            sourceSliceStart: item.source.start,
            sourceSliceEnd: item.source.end,
          );
        }
      } else {
        layoutSegment(
          measureBlock: block,
          segOrigText: origText,
          segBaseDisplay: baseDisplay,
          segIndentEm: indentEm,
          segStartsParagraph: true,
          segPreserveFirstLetter: preserveFirstLetterStyle,
          segOffsetBase: 0,
          segSpacingBefore: paragraphSpacing,
          segTranslated: fullTranslation,
          checkOrphanHeading: true,
        );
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
        );
        final double bulletWidth;
        try {
          bulletPainter.layout();
          bulletWidth = bulletPainter.width;
        } finally {
          bulletPainter.dispose();
        }
        final bulletReserve =
            math.max(bulletWidth, (style.fontSize ?? 18) * 0.8);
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
    bool preserveFirstLetterStyle = true,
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
            fontSize: baseFontSize * runScale,
          ),
        ),
      );
    }
    return (
      span: TextSpan(style: style, children: children),
      measuredDisplayText: buffer.toString(),
    );
  }

  static double imageDisplayHeight(
    EpubBlock block,
    double width, {
    double maxHeight = 420.0,
  }) {
    return computeReaderImageSize(
      intrinsicWidth: block.imageWidth,
      intrinsicHeight: block.imageHeight,
      maxWidth: width,
      maxHeight: maxHeight,
    ).height;
  }

  static EpubBlock _sliceBlockForPagedSentence(
    EpubBlock block,
    int sliceStart,
    int sliceEnd, {
    required bool keepFirstLetter,
  }) {
    final s = sliceStart.clamp(0, block.text.length);
    final e = sliceEnd.clamp(s, block.text.length);
    final clipped = <EpubInline>[];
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
      clipped.add(
        EpubInline(
          text: inline.text.substring(lStart, lEnd),
          bold: inline.bold,
          italic: inline.italic,
          underline: inline.underline,
          href: inline.href,
          fontScale: inline.fontScale,
          isFirstLetter: keepFirstLetter && inline.isFirstLetter,
          firstLetterScale: inline.firstLetterScale,
          firstLetterBold: inline.firstLetterBold,
        ),
      );
    }
    return EpubBlock(
      type: block.type,
      text: block.text.substring(s, e),
      inlines: clipped,
      centered: block.centered,
      align: block.align,
      indentEm: block.indentEm,
      hasExplicitIndent: block.hasExplicitIndent,
      marginTopEm: block.marginTopEm,
      fontScale: block.fontScale,
      lineHeight: block.lineHeight,
      fontFamily: block.fontFamily,
      colorValue: block.colorValue,
    );
  }

  static double measureTextHeight(
    String text,
    TextStyle style,
    double width, {
    double indentEm = 0.0,
    TextScaler textScaler = TextScaler.noScaling,
  }) {
    final measured = stripInlineFormatTags(text);
    final fontSize = style.fontSize ?? 14.0;
    final indentSpan = buildFirstLineIndentSpan(indentEm, fontSize);
    final placeholders =
        firstLineIndentPlaceholderDimensions(indentEm, fontSize);
    final painter = TextPainter(
      text: indentSpan == null
          ? TextSpan(text: measured, style: style)
          : TextSpan(
              style: style,
              children: [indentSpan, TextSpan(text: measured)],
            ),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: null,
    );
    try {
      if (placeholders.isNotEmpty) {
        painter.setPlaceholderDimensions(placeholders);
      }
      painter.layout(maxWidth: width);
      return painter.height;
    } finally {
      painter.dispose();
    }
  }
}
