import 'package:anchor_reader/domain/reader/epub_document.dart';
import 'package:anchor_reader/domain/reader/reading_locator.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const paginator = ChapterPaginator();
  const baseStyle = TextStyle(
    fontSize: 16,
    height: 1.5,
    fontFamily: 'monospace',
  );

  group('ReadingLocator serialization', () {
    test('encodes and parses arpos:3 round trip', () {
      const locator = ReadingLocator(
        chapter: 4,
        block: 12,
        offset: 85,
        pixel: 142,
      );
      final encoded = locator.encode();
      expect(encoded, 'arpos:3:4:12:85:142');
      expect(ReadingLocator.parse(encoded), locator);
    });

    test('parses legacy arpos:2 and arpos:1 formats', () {
      expect(
        ReadingLocator.parse('arpos:2:2:7:40'),
        const ReadingLocator(chapter: 2, block: 7, offset: 40, pixel: 0),
      );
      expect(
        ReadingLocator.parse('arpos:1:hash:3:9:12:0:1'),
        const ReadingLocator(
          chapter: 3,
          block: 9,
          offset: 12,
          translation: true,
        ),
      );
      expect(ReadingLocator.parse(''), isNull);
      expect(ReadingLocator.parse('epubcfi(/6/2)'), isNull);
    });
  });

  group('pageIndexForLocator', () {
    final longParagraph = List.generate(
      24,
      (i) => 'Sentence $i walks across the northern road in winter.',
    ).join(' ');

    final blocks = [
      const EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Opening paragraph before the long scene.',
      ),
      EpubBlock(type: EpubBlockType.paragraph, text: longParagraph),
      const EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Closing paragraph after the long scene.',
      ),
    ];

    List<ChapterPage> layout({
      required TextStyle style,
      Map<int, String> translations = const {},
      double width = 200,
      double height = 120,
    }) {
      return paginator.paginate(
        blocks: blocks,
        translations: translations,
        styleFor: (_) => style,
        translationStyle: style,
        width: width,
        height: height,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (_) => 8,
      );
    }

    test('keeps exact charOffset anchor across typography reflow', () {
      final smallPages = layout(style: baseStyle);
      expect(smallPages.length, greaterThan(3));

      // Pick a mid-paragraph page where block 1 continues with offset > 0.
      final midPageIndex = smallPages.indexWhere(
        (p) =>
            p.entries.isNotEmpty &&
            !p.entries.first.translation &&
            p.entries.first.index == 1 &&
            p.entries.first.startOffset > 0,
      );
      expect(midPageIndex, greaterThan(0));
      final entry = smallPages[midPageIndex].entries.first;
      final anchor = ReadingLocator(
        chapter: 0,
        block: entry.index,
        offset: entry.startOffset,
      );

      // Reflow with much larger font size and taller line height.
      const largeStyle = TextStyle(
        fontSize: 24,
        height: 2.0,
        fontFamily: 'monospace',
      );
      final largePages = layout(style: largeStyle);
      expect(largePages.length, greaterThan(smallPages.length));

      final resolvedPage = pageIndexForLocator(largePages, anchor);
      final matched = largePages[resolvedPage].entries.any(
        (e) =>
            !e.translation &&
            e.index == anchor.block &&
            anchor.offset >= e.startOffset &&
            anchor.offset < e.startOffset + e.text.length,
      );
      expect(matched, isTrue);
    });

    test('follows charOffset anchor when translation shifts earlier pages', () {
      final beforePages = layout(style: baseStyle);
      final targetPageIndex = beforePages.length - 1;
      final anchorEntry = beforePages[targetPageIndex].entries.first;
      final anchor = ReadingLocator(
        chapter: 0,
        block: anchorEntry.index,
        offset: anchorEntry.startOffset,
      );

      final afterPages = layout(
        style: baseStyle,
        translations: {
          0: List.filled(12, '第一段较长的中文译文内容用于撑开页面高度。').join(),
        },
      );
      expect(afterPages.length, greaterThan(beforePages.length));

      final resolvedPage = pageIndexForLocator(afterPages, anchor);
      expect(resolvedPage, greaterThan(targetPageIndex));
      final matched = afterPages[resolvedPage].entries.any(
        (e) =>
            !e.translation &&
            e.index == anchor.block &&
            anchor.offset >= e.startOffset &&
            anchor.offset < e.startOffset + e.text.length,
      );
      expect(matched, isTrue);
    });

    test('handles translation-anchored locator and hidden fallback', () {
      final withTranslation = layout(
        style: baseStyle,
        translations: {
          0: List.filled(10, '译文独立分页测试。').join(),
        },
        height: 80,
      );
      final tPage = withTranslation.indexWhere(
        (p) => p.entries.any((e) => e.translation && e.index == 0),
      );
      expect(tPage, greaterThanOrEqualTo(0));

      const tLocator = ReadingLocator(
        chapter: 0,
        block: 0,
        offset: 0,
        translation: true,
      );
      expect(pageIndexForLocator(withTranslation, tLocator), tPage);

      // When translations are hidden, falls back to the block itself.
      final withoutTranslation = layout(style: baseStyle, height: 80);
      expect(pageIndexForLocator(withoutTranslation, tLocator), 0);
    });
  });

  group('scroll intra-block offset measurement', () {
    final paragraph = List.generate(
      18,
      (i) => 'Line segment $i keeps the reader anchored during scroll.',
    ).join(' ');

    test('captures line charOffset and restores matching pixel with indent', () {
      final painter = TextPainter(
        text: TextSpan(text: '  $paragraph', style: baseStyle),
        textDirection: TextDirection.ltr,
        maxLines: null,
      )..layout(maxWidth: 220);
      final metrics = painter.computeLineMetrics();
      expect(metrics.length, greaterThan(5));

      final thirdLineTop = metrics[0].height + metrics[1].height + metrics[2].height;
      final measured = measureScrollOffset(
        text: paragraph,
        style: baseStyle,
        maxWidth: 220,
        indentEm: 1.5,
        scrolledPixelsInText: thirdLineTop + 2,
      );
      expect(measured.offset, greaterThan(0));
      expect(measured.offset, lessThan(paragraph.length));

      final restoredPixel = measurePixelForOffset(
        text: paragraph,
        style: baseStyle,
        maxWidth: 220,
        indentEm: 1.5,
        charOffset: measured.offset,
      );
      expect(restoredPixel, closeTo(thirdLineTop, 1.0));
    });

    test('recomputes pixel position when typography changes', () {
      final captured = measureScrollOffset(
        text: paragraph,
        style: baseStyle,
        maxWidth: 220,
        indentEm: 1.5,
        scrolledPixelsInText: 100,
      );
      expect(captured.offset, greaterThan(0));

      final pixelSmall = measurePixelForOffset(
        text: paragraph,
        style: baseStyle,
        maxWidth: 220,
        indentEm: 1.5,
        charOffset: captured.offset,
      );
      const largeStyle = TextStyle(
        fontSize: 24,
        height: 2.1,
        fontFamily: 'monospace',
      );
      final pixelLarge = measurePixelForOffset(
        text: paragraph,
        style: largeStyle,
        maxWidth: 220,
        indentEm: 1.5,
        charOffset: captured.offset,
      );

      expect(pixelLarge, greaterThan(pixelSmall));
    });

    test('converts pixel offset to negative ScrollablePositionedList alignment', () {
      expect(
        scrollAlignmentForPixel(blockPixelOffset: 0, viewportHeight: 800),
        0,
      );
      expect(
        scrollAlignmentForPixel(blockPixelOffset: 200, viewportHeight: 800),
        closeTo(-0.25, 1e-9),
      );
      expect(
        scrollAlignmentForPixel(blockPixelOffset: 100, viewportHeight: 0),
        0,
      );
    });
  });
}
