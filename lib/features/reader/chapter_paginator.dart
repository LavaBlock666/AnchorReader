import 'package:material_ui/material_ui.dart';

import '../../domain/reader/epub_document.dart';
import '../../domain/reader/first_line_indent.dart';
import '../../domain/reader/hyphenator.dart';

class PagedEntry {
  const PagedEntry({
    required this.block,
    required this.index,
    required this.text,
    this.translation = false,
    this.startsParagraph = true,
    this.startOffset = 0,
    this.spacingBefore = 0,
  });

  final EpubBlock block;
  final int index;
  final String text;
  final bool translation;
  final bool startsParagraph;
  final int startOffset;
  final double spacingBefore;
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
        final imageHeight = _imageDisplayHeight(block, width) + 16;
        final translated = translations[index];
        final tHeight = translated == null
            ? 0.0
            : _measure(translated, translationStyle, width - 30) + 30;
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

      final style = styleFor(block);
      final origText = block.text;
      if (origText.trim().isEmpty) continue;
      final displayText = displayTextFor?.call(block) ?? origText;
      final align = textAlignFor?.call(block) ?? TextAlign.start;
      final indentEm = indentEmFor(block);
      final indent = firstLineIndentText(indentEm);
      final painter = TextPainter(
        text: TextSpan(text: '$indent$displayText', style: style),
        textAlign: align,
        textDirection: TextDirection.ltr,
        maxLines: null,
      )..layout(maxWidth: width);
      final metrics = painter.computeLineMetrics();
      if (metrics.isEmpty) continue;

      final translated = translations[index];
      final tHeight = translated == null
          ? 0.0
          : _measure(translated, translationStyle, width - 30) + 30;
      if (keepTranslationTogether && translated != null && entries.isNotEmpty) {
        final blockTotalHeight =
            metrics.fold<double>(0.0, (sum, m) => sum + m.height);
        if (blockTotalHeight + tHeight <= height &&
            used + paragraphSpacing + blockTotalHeight + tHeight > height) {
          flush(index);
        }
      }

      if (entries.isNotEmpty) {
        if (used + paragraphSpacing + metrics.first.height > height) {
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
            (range.start - indent.length).clamp(0, displayText.length);
        final displayLineEnd = (range.end - indent.length)
            .clamp(displayLineStart, displayText.length);
        final origLineStart =
            displayOffsetToOriginal(displayText, displayLineStart)
                .clamp(0, origText.length);
        final origLineEnd = displayOffsetToOriginal(displayText, displayLineEnd)
            .clamp(origLineStart, origText.length);
        y += metric.height;
        lineIndex++;
        if (origLineEnd <= origLineStart) continue;
        if ((entries.isNotEmpty || chunkStart != null) &&
            used + metric.height > height) {
          emitChunk();
          flush(index);
        }
        if (chunkStart == null) {
          chunkStart = origLineStart;
          chunkEnd = origLineEnd;
          chunkStartsParagraph = lineIndex == 1;
          chunkSpacingBefore =
              lineIndex == 1 ? (entries.isEmpty ? 0 : paragraphSpacing) : 0;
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

  double _imageDisplayHeight(EpubBlock block, double width) {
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

  double _measure(String text, TextStyle style, double width) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: width);
    return painter.height;
  }
}
