import 'package:material_ui/material_ui.dart';

import '../../domain/reader/epub_document.dart';

class PagedEntry {
  const PagedEntry({
    required this.block,
    required this.index,
    required this.text,
    this.translation = false,
    this.startsParagraph = true,
    this.startOffset = 0,
  });

  final EpubBlock block;
  final int index;
  final String text;
  final bool translation;
  final bool startsParagraph;
  final int startOffset;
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
    bool keepTranslationTogether = true,
  }) {
    if (width <= 40 || height <= 40) {
      return const [ChapterPage(entries: [], firstBlock: 0)];
    }
    final pages = <ChapterPage>[];
    var entries = <PagedEntry>[];
    var used = 0.0;
    var firstBlock = 0;

    void flush() {
      if (entries.isEmpty) return;
      pages.add(ChapterPage(entries: entries, firstBlock: firstBlock));
      entries = <PagedEntry>[];
      used = 0;
    }

    for (var index = 0; index < blocks.length; index++) {
      final block = blocks[index];
      if (block.type == EpubBlockType.image) {
        final imageHeight = _imageDisplayHeight(block, width) + 16 + 14;
        if (used + imageHeight > height && entries.isNotEmpty) {
          flush();
          firstBlock = index;
        }
        entries.add(PagedEntry(block: block, index: index, text: ''));
        used += imageHeight + gap;
        final translated = translations[index];
        if (translated != null) {
          final tHeight = _measure(translated, translationStyle, width - 30) + 30;
          if (used + tHeight > height) flush();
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
        if (used >= height) flush();
        continue;
      }

      final style = styleFor(block);
      final blockOuterPadding =
          14 + block.marginTopEm * (style.fontSize ?? 16);
      var remaining = block.text.trim();
      if (remaining.isEmpty) continue;
      var startsParagraph = true;
      var consumed = 0;
      var guard = 0;
      while (remaining.isNotEmpty) {
        guard++;
        if (guard > 500) {
          remaining = '';
          break;
        }
        final available = height -
            used -
            (entries.isEmpty ? 0 : gap) -
            blockOuterPadding;
        if (available < style.fontSize! * 1.4) {
          flush();
          firstBlock = index;
          continue;
        }
        var piece = _fitPrefix(remaining, style, width, available);
        if (piece.isEmpty) {
          if (entries.isEmpty) {
            piece = remaining.length > 60
                ? remaining.substring(0, 60)
                : remaining;
          } else {
            flush();
            firstBlock = index;
            continue;
          }
        }
        final rest = remaining.substring(piece.length).trimLeft();
        final translated = translations[index];
        if (keepTranslationTogether && rest.isEmpty && translated != null) {
          final tHeight =
              _measure(translated, translationStyle, width - 30) + 30;
          if (entries.isNotEmpty &&
              used +
                  _measure(piece, style, width) +
                  blockOuterPadding +
                  gap +
                  tHeight >
              height) {
            flush();
            firstBlock = index;
            continue;
          }
        }
        entries.add(
          PagedEntry(
            block: block,
            index: index,
            text: piece,
            startsParagraph: startsParagraph,
            startOffset: consumed,
          ),
        );
        consumed += piece.length;
        startsParagraph = false;
        used += _measure(piece, style, width) + blockOuterPadding + gap;
        remaining = rest;
        if (remaining.isNotEmpty) {
          flush();
          firstBlock = index;
        }
      }
      final translated = translations[index];
      if (translated != null) {
        final tHeight = _measure(translated, translationStyle, width - 30) + 30;
        if (used + tHeight > height) {
          flush();
          firstBlock = index;
        }
        entries.add(
          PagedEntry(
            block: block,
            index: index,
            text: translated,
            translation: true,
          ),
        );
        used += tHeight + gap;
      }
    }
    flush();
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

  String _fitPrefix(String text, TextStyle style, double width, double height) {
    if (_measure(text, style, width) <= height) return text;
    var low = 0;
    var high = text.length;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      if (_measure(text.substring(0, mid), style, width) <= height) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    if (low <= 0) return '';
    var cut = low;
    final boundary = text.lastIndexOf(RegExp(r'\s'), cut);
    if (boundary > cut ~/ 2) cut = boundary;
    if (cut <= 0) return '';
    return text.substring(0, cut).trim();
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
