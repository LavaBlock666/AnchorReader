import 'dart:io';

import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/navigation/reading_locator.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Hyphenator hyphenator;

  setUpAll(() {
    final dicContent = File('assets/hyphen/hyph_en_US.dic').readAsStringSync();
    hyphenator = Hyphenator.parse(dicContent);
  });

  group('Hyphenator dictionary & Liang rules', () {
    test('parses hyph_en_US.dic directives and finds valid breakpoints', () {
      expect(hyphenator.leftMin, 2);
      expect(hyphenator.rightMin, 3);

      expect(hyphenator.hyphenPoints('international'), isNotEmpty);
      expect(hyphenator.hyphenPoints('hyphenation'), isNotEmpty);
      expect(hyphenator.hyphenPoints('character'), isNotEmpty);
      expect(hyphenator.hyphenPoints('algorithm'), isNotEmpty);

      expect(
        hyphenator.hyphenateWord('international').split(softHyphen),
        ['in', 'ter', 'na', 'tional'],
      );
    });

    test('leaves short words, acronyms, numbers, and CJK untouched', () {
      expect(hyphenator.hyphenPoints('cat'), isEmpty);
      expect(hyphenator.hyphenPoints('book'), isEmpty);
      expect(hyphenator.hyphenPoints('NASA'), isEmpty);
      expect(hyphenator.hyphenPoints('HTML'), isEmpty);
      expect(hyphenator.hyphenateText('NASA 2026 中文测试 cat.'), 'NASA 2026 中文测试 cat.');
    });

    test('stripping soft hyphens always recovers exact original prose', () {
      const sample =
          'Extraordinary circumstances—specifically, counter-revolutionary '
          'communications and misinterpretations—rarely stay quiet in '
          "Winterfell's libraries; HTML5 & 中文混合 12345.";
      final hyphenated = hyphenator.hyphenateText(sample);
      expect(hyphenated, contains(softHyphen));
      expect(hyphenated.replaceAll(softHyphen, ''), sample);
      // Repeated call hits cache cleanly.
      expect(hyphenator.hyphenateText(sample), hyphenated);
    });
  });

  group('Soft-hyphen bidirectional offset mapping', () {
    const original = 'Internationalization helps readers.';
    late String display;

    setUp(() {
      display = hyphenator.hyphenateText(original);
      expect(display, contains(softHyphen));
      expect(display.replaceAll(softHyphen, ''), original);
    });

    test('round-trips every original and display index cleanly', () {
      for (var d = 0; d <= display.length; d++) {
        final orig = displayOffsetToOriginal(display, d);
        expect(orig, inInclusiveRange(0, original.length));
      }

      for (var o = 0; o <= original.length; o++) {
        final dStart = originalOffsetToDisplay(
          display,
          o,
          preferAfterSoftHyphen: true,
        );
        expect(displayOffsetToOriginal(display, dStart), o);
        if (o < original.length) {
          expect(display[dStart], isNot(softHyphen));
          expect(display[dStart], original[o]);
        }

        final dEnd = originalOffsetToDisplay(
          display,
          o,
          preferAfterSoftHyphen: false,
        );
        expect(displayOffsetToOriginal(display, dEnd), o);
      }
    });

    test('slices display ranges without leading or trailing soft hyphens', () {
      for (var start = 0; start < original.length; start += 3) {
        for (var end = start + 1; end <= original.length; end += 4) {
          final slice = sliceDisplayByOriginalRange(display, start, end);
          expect(slice.startsWith(softHyphen), isFalse);
          expect(slice.endsWith(softHyphen), isFalse);
          expect(slice.replaceAll(softHyphen, ''), original.substring(start, end));
        }
      }
    });
  });

  group('ChapterPaginator & ReadingLocator with hyphenation and justify', () {
    const paginator = ChapterPaginator();
    const style = TextStyle(
      fontSize: 16,
      height: 1.5,
      fontFamily: 'monospace',
    );

    final prose = List.generate(
      14,
      (i) =>
          'Internationalization #$i and unmistakable characterizations '
          'demonstrate multidimensional storytelling.',
    ).join(' ');

    test('merges same-block lines per page and preserves original text', () {
      final blocks = [EpubBlock(type: EpubBlockType.paragraph, text: prose)];
      final pages = paginator.paginate(
        blocks: blocks,
        translations: const {},
        styleFor: (_) => style,
        translationStyle: style,
        width: 180,
        height: 160,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (_) => 8,
        textAlignFor: (_) => TextAlign.justify,
        displayTextFor: (b) => hyphenator.hyphenateText(b.text),
      );

      expect(pages.length, greaterThan(2));
      // Each page should hold at most one merged PagedEntry for this single block.
      for (final page in pages) {
        expect(page.entries.length, 1);
        final entry = page.entries.single;
        expect(entry.text.contains(softHyphen), isFalse);
      }

      final rebuilt = pages.expand((p) => p.entries).map((e) => e.text).join();
      expect(rebuilt, prose);

      // Verify page height invariant with hyphenated display measurement.
      final display = hyphenator.hyphenateText(prose);
      for (final page in pages) {
        final entry = page.entries.single;
        final slice = sliceDisplayByOriginalRange(
          display,
          entry.startOffset,
          entry.startOffset + entry.text.length,
        );
        final indent = entry.startsParagraph ? '  ' : '';
        final painter = TextPainter(
          text: TextSpan(text: '$indent$slice', style: style),
          textAlign: TextAlign.justify,
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: 180);
        expect(painter.height, lessThanOrEqualTo(160.5));
      }

      // Locator anchor still resolves across hyphenated reflows.
      final midEntry = pages[1].entries.single;
      final anchor = ReadingLocator(
        chapter: 0,
        block: 0,
        offset: midEntry.startOffset + 5,
      );
      expect(pageIndexForLocator(pages, anchor), 1);
    });

    test('scroll intra-block measurement round-trips with hyphenated text', () {
      final display = hyphenator.hyphenateText(prose);
      final captured = measureScrollOffset(
        text: prose,
        displayText: display,
        textAlign: TextAlign.justify,
        style: style,
        maxWidth: 180,
        indentEm: 1.5,
        scrolledPixelsInText: 120,
      );
      expect(captured.offset, greaterThan(0));
      expect(captured.offset, lessThan(prose.length));

      final pixel = measurePixelForOffset(
        text: prose,
        displayText: display,
        textAlign: TextAlign.justify,
        style: style,
        maxWidth: 180,
        indentEm: 1.5,
        charOffset: captured.offset,
      );
      expect(pixel, greaterThan(0));
      expect(pixel, lessThanOrEqualTo(120.5));
    });
  });
}
