import 'package:material_ui/material_ui.dart';

import '../../domain/reader/epub_document.dart';
import '../../domain/reader/first_line_indent.dart';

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
        final translated = translations[index];
        if (translated != null) {
          final tHeight = _measure(translated, translationStyle, width - 30) + 30;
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
      final text = block.text;
      if (text.trim().isEmpty) continue;
      final indentEm = indentEmFor(block);
      final indent = firstLineIndentText(indentEm);
      final painter = TextPainter(
        text: TextSpan(text: '$indent$text', style: style),
        textDirection: TextDirection.ltr,
        maxLines: null,
      )..layout(maxWidth: width);
      final metrics = painter.computeLineMetrics();
      if (metrics.isEmpty) continue;

      if (entries.isNotEmpty) {
        if (used + paragraphSpacing + metrics.first.height > height) {
          flush(index);
        } else {
          used += paragraphSpacing;
        }
      }

      var y = 0.0;
      var lineIndex = 0;
      for (final metric in metrics) {
        final position =
            painter.getPositionForOffset(Offset(0, y + metric.height / 2));
        final range = painter.getLineBoundary(position);
        var lineStart = range.start;
        var lineEnd = range.end;
        lineStart = (lineStart - indent.length).clamp(0, text.length);
        lineEnd = (lineEnd - indent.length).clamp(0, text.length);
        lineEnd = lineEnd.clamp(lineStart, text.length);
        y += metric.height;
        lineIndex++;
        if (lineEnd <= lineStart) continue;
        if (entries.isNotEmpty && used + metric.height > height) {
          flush(index);
        }
        entries.add(
          PagedEntry(
            block: block,
            index: index,
            text: text.substring(lineStart, lineEnd),
            startsParagraph: lineIndex == 1,
            startOffset: lineStart,
            spacingBefore: lineIndex == 1
                ? (entries.isEmpty ? 0 : paragraphSpacing)
                : 0,
          ),
        );
        used += metric.height;
      }

      final translated = translations[index];
      if (translated != null) {
        final tHeight = _measure(translated, translationStyle, width - 30) + 30;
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
