import 'package:material_ui/material_ui.dart';

class PaginatedBlock {
  const PaginatedBlock({
    required this.paragraph,
    required this.text,
    required this.translation,
  });

  final int paragraph;
  final String text;
  final bool translation;
}

class ChapterPage {
  const ChapterPage({required this.blocks, required this.firstParagraph});

  final List<PaginatedBlock> blocks;
  final int firstParagraph;
}

/// Splits one chapter into pages by measuring text with TextPainter.
///
/// Pagination only covers the current chapter, which is what mainstream
/// readers do: neighbouring chapters are laid out when the reader reaches
/// them. That keeps opening a book and changing font size inexpensive.
class ChapterPaginator {
  const ChapterPaginator();

  List<ChapterPage> paginate({
    required List<String> paragraphs,
    required Map<int, String> translations,
    required TextStyle textStyle,
    required TextStyle translationStyle,
    required double width,
    required double height,
    required double paragraphGap,
    required double translationGap,
  }) {
    final pages = <ChapterPage>[];
    var blocks = <PaginatedBlock>[];
    var used = 0.0;
    var firstParagraph = 0;

    void flush() {
      if (blocks.isEmpty) return;
      pages.add(ChapterPage(blocks: blocks, firstParagraph: firstParagraph));
      blocks = <PaginatedBlock>[];
      used = 0;
    }

    for (var index = 0; index < paragraphs.length; index++) {
      final full = paragraphs[index];
      if (full.trim().isEmpty) continue;
      var remaining = full;
      var continued = false;
      while (remaining.isNotEmpty) {
        final available = height - used - (blocks.isEmpty ? 0 : paragraphGap);
        if (available < textStyle.fontSize! * 1.6) {
          flush();
          firstParagraph = index;
          continued = false;
          continue;
        }
        final fit = _fitPrefix(remaining, textStyle, width, available);
        if (fit.isEmpty) {
          flush();
          firstParagraph = index;
          continued = false;
          continue;
        }
        final text = fit;
        blocks.add(
          PaginatedBlock(
            paragraph: index,
            text: text,
            translation: false,
          ),
        );
        used += _measure(text, textStyle, width) + paragraphGap;
        final rest = remaining.substring(text.length).trimLeft();
        if (rest.isEmpty) {
          remaining = '';
          if (translations.containsKey(index)) {
            final translated = translations[index]!;
            final tHeight = _measure(translated, translationStyle, width - 30) +
                16;
            if (used + translationGap + tHeight > height) {
              flush();
              firstParagraph = index;
            }
            blocks.add(
              PaginatedBlock(
                paragraph: index,
                text: translated,
                translation: true,
              ),
            );
            used += translationGap + tHeight;
          }
        } else {
          remaining = rest;
          continued = true;
          flush();
          firstParagraph = index;
        }
      }
      if (continued && remaining.isEmpty) {
        // Continuation pages keep the same paragraph index.
      }
    }
    flush();
    if (pages.isEmpty) {
      pages.add(ChapterPage(blocks: const [], firstParagraph: 0));
    }
    return pages;
  }

  String _fitPrefix(String text, TextStyle style, double width, double height) {
    if (_measure(text, style, width) <= height) return text;
    var low = 0;
    var high = text.length;
    while (low < high) {
      final mid = (low + high + 1) ~/ 2;
      final candidate = text.substring(0, mid);
      if (_measure(candidate, style, width) <= height) {
        low = mid;
      } else {
        high = mid - 1;
      }
    }
    if (low <= 0) return '';
    // Prefer a word boundary.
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
