import 'dart:io';

import 'package:anchor_reader/domain/reader/typography/block_typography.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/first_line_indent.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/interaction/non_paragraph_lookup.dart';
import 'package:anchor_reader/domain/reader/navigation/reading_locator.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const style = TextStyle(fontSize: 16, height: 1.5, fontFamily: 'monospace');
  const paginator = ChapterPaginator();

  List<ChapterPage> paginate(List<EpubBlock> blocks, {double height = 120}) {
    return paginator.paginate(
      blocks: blocks,
      translations: const {},
      styleFor: (_) => style,
      translationStyle: style,
      width: 180,
      height: height,
      gap: 0,
      indentEmFor: (_) => 0,
      paragraphSpacingFor: (_) => 0,
    );
  }

  test('line pagination preserves every character', () {
    const text =
        'Arya Stark crossed the frozen yard before dawn. The old gods watched '
        'from the weirwood, and the wind carried the smell of snow.';
    final blocks = [EpubBlock(type: EpubBlockType.paragraph, text: text)];
    final pages = paginate(blocks);
    final rebuilt = StringBuffer();
    for (final page in pages) {
      for (final entry in page.entries) {
        if (!entry.translation) rebuilt.write(entry.text);
      }
    }
    expect(rebuilt.toString(), text);
  });

  test('entries never split a rendered line beyond page height', () {
    final text = List.filled(30, 'one two three four five six seven').join(' ');
    final blocks = [EpubBlock(type: EpubBlockType.paragraph, text: text)];
    final pages = paginate(blocks, height: 100);
    expect(pages.length, greaterThan(1));
    for (final page in pages) {
      final used = page.entries
          .where((entry) => !entry.translation)
          .map((entry) {
            final painter = TextPainter(
              text: TextSpan(text: entry.text, style: style),
              textDirection: TextDirection.ltr,
            )..layout(maxWidth: 180);
            return painter.height;
          })
          .fold<double>(0, (sum, height) => sum + height);
      expect(used, lessThanOrEqualTo(100.5));
    }
  });

  test('first line indent is included in measurement but not offset', () {
    const text = 'The pack survives, and the lone wolf dies.';
    final blocks = [EpubBlock(type: EpubBlockType.paragraph, text: text)];
    final pages = paginator.paginate(
      blocks: blocks,
      translations: const {},
      styleFor: (_) => style,
      translationStyle: style,
      width: 180,
      height: 200,
      gap: 0,
      indentEmFor: (_) => 1.5,
      paragraphSpacingFor: (_) => 0,
    );
    final entries = pages
        .expand((page) => page.entries)
        .where((entry) => !entry.translation)
        .toList();
    expect(entries.first.startOffset, 0);
    expect(entries.map((entry) => entry.text).join(), text);
  });

  test('keepTranslationTogether moves short block and translation together', () {
    const blocks = [
      EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'First block fills most of the opening page cleanly.',
      ),
      EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Second short line.',
      ),
    ];
    const translations = {1: '第二段较长译文，与原文加起来需要换行才能放下。'};

    final together = paginator.paginate(
      blocks: blocks,
      translations: translations,
      styleFor: (_) => style,
      translationStyle: style,
      width: 180,
      height: 180,
      gap: 0,
      indentEmFor: (_) => 0,
      paragraphSpacingFor: (_) => 8,
      keepTranslationTogether: true,
    );
    final split = paginator.paginate(
      blocks: blocks,
      translations: translations,
      styleFor: (_) => style,
      translationStyle: style,
      width: 180,
      height: 180,
      gap: 0,
      indentEmFor: (_) => 0,
      paragraphSpacingFor: (_) => 8,
      keepTranslationTogether: false,
    );

    final pageWithBlock1Together = together.indexWhere(
      (p) => p.entries.any((e) => !e.translation && e.index == 1),
    );
    final pageWithTrans1Together = together.indexWhere(
      (p) => p.entries.any((e) => e.translation && e.index == 1),
    );
    expect(pageWithBlock1Together, pageWithTrans1Together);

    final pageWithBlock1Split = split.indexWhere(
      (p) => p.entries.any((e) => !e.translation && e.index == 1),
    );
    final pageWithTrans1Split = split.indexWhere(
      (p) => p.entries.any((e) => e.translation && e.index == 1),
    );
    expect(pageWithBlock1Split, lessThan(pageWithTrans1Split));
  });

  test('mixed chapter regression and cross-book locator recovery', () {
    final hyphenator = Hyphenator.parse(
      File('assets/hyphen/hyph_en_US.dic').readAsStringSync(),
    );
    const blocks = [
      EpubBlock(type: EpubBlockType.heading, text: 'Chapter One: Beginnings'),
      EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Internationalization and extraordinary circumstances converged '
            'across the courtyard while snow settled on every stone.',
      ),
      EpubBlock(
        type: EpubBlockType.quote,
        text: 'Remember the ancient promises kept beneath the mountain.',
      ),
      EpubBlock(
        type: EpubBlockType.listItem,
        text: 'First itemized observation with unmistakable significance.',
      ),
      EpubBlock(
        type: EpubBlockType.pre,
        text: 'anchor_reader --verify\nstatus=ok',
      ),
      EpubBlock(
        type: EpubBlockType.image,
        imageWidth: 600,
        imageHeight: 300,
      ),
      EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Closing narrative paragraph restores accurately across books.',
      ),
    ];

    List<ChapterPage> layoutFor(double fontSize, double lineHeight) {
      final s = TextStyle(
        fontSize: fontSize,
        height: lineHeight,
        fontFamily: 'monospace',
      );
      return paginator.paginate(
        blocks: blocks,
        translations: const {},
        styleFor: (b) => b.type == EpubBlockType.heading
            ? s.copyWith(fontSize: fontSize * 1.2, fontWeight: FontWeight.w600)
            : b.type == EpubBlockType.pre
                ? s.copyWith(fontSize: fontSize * 0.9)
                : s,
        translationStyle: s,
        width: 200,
        height: 260,
        gap: 0,
        indentEmFor: (b) => b.type == EpubBlockType.paragraph ? 1.5 : 0,
        paragraphSpacingFor: (_) => 10,
        textAlignFor: (_) => TextAlign.justify,
        displayTextFor: (b) => b.type == EpubBlockType.paragraph ||
                b.type == EpubBlockType.quote ||
                b.type == EpubBlockType.listItem
            ? hyphenator.hyphenateText(b.text)
            : b.text,
      );
    }

    final initialPages = layoutFor(16, 1.5);
    for (var i = 0; i < blocks.length; i++) {
      if (blocks[i].type == EpubBlockType.image) continue;
      final rebuilt = initialPages
          .expand((p) => p.entries)
          .where((e) => !e.translation && e.index == i)
          .map((e) => e.text)
          .join();
      expect(rebuilt, blocks[i].text);
    }

    // Saved locator from another book at block 6 offset 12 recovers after
    // global typography changes.
    const savedOtherBookLocator = ReadingLocator(chapter: 0, block: 6, offset: 12);
    final resizedPages = layoutFor(22, 1.9);
    final targetPage = pageIndexForLocator(resizedPages, savedOtherBookLocator);
    expect(
      resizedPages[targetPage].entries.any(
        (e) =>
            !e.translation &&
            e.index == 6 &&
            12 >= e.startOffset &&
            12 < e.startOffset + e.text.length,
      ),
      isTrue,
    );
  });

  test('2-column tableRow splits across pages cleanly without overflow or lost text', () {
    final longRightCol = List.generate(
      14,
      (i) => 'House Vassal $i sworn under the northern banner.',
    ).join(' ');
    final blocks = [
      const EpubBlock(
        type: EpubBlockType.heading,
        text: 'ALLEGIANCES',
      ),
      EpubBlock(
        type: EpubBlockType.tableRow,
        text: 'HOUSE STARK  $longRightCol',
        cells: [
          [const EpubInline(text: 'HOUSE STARK', bold: true)],
          [EpubInline(text: longRightCol)],
        ],
      ),
      const EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Aftermath paragraph.',
      ),
    ];

    final pages = paginator.paginate(
      blocks: blocks,
      translations: const {},
      styleFor: (_) => style,
      translationStyle: style,
      width: 240,
      height: 160,
      gap: 0,
      indentEmFor: (_) => 0,
      paragraphSpacingFor: (_) => 8,
      boldFontWeight: FontWeight.w700,
    );

    expect(pages.length, greaterThan(2));
    final col0Rebuilt = StringBuffer();
    final col1Rebuilt = StringBuffer();
    for (final page in pages) {
      var pageHeight = 0.0;
      for (final entry in page.entries) {
        pageHeight += entry.spacingBefore;
        if (entry.block.type == EpubBlockType.tableRow &&
            entry.cellRanges != null) {
          final ranges = entry.cellRanges!;
          final col0 = 'HOUSE STARK'.substring(ranges[0].start, ranges[0].end);
          final col1 = longRightCol.substring(ranges[1].start, ranges[1].end);
          col0Rebuilt.write(col0);
          col1Rebuilt.write(col1);

          double cellHeight(String t, {bool bold = false}) {
            if (t.isEmpty) return 0;
            final p = TextPainter(
              text: TextSpan(
                text: t,
                style: style.copyWith(fontWeight: bold ? FontWeight.w700 : null),
              ),
              textDirection: TextDirection.ltr,
            )..layout(maxWidth: tableCellWidth(240, 2));
            return p.height;
          }

          final h0 = cellHeight(col0, bold: true);
          final h1 = cellHeight(col1);
          pageHeight += tableRowVerticalPadding + (h0 > h1 ? h0 : h1);
        } else {
          final p = TextPainter(
            text: TextSpan(text: entry.text, style: style),
            textDirection: TextDirection.ltr,
          )..layout(maxWidth: 240);
          pageHeight += p.height;
        }
      }
      expect(pageHeight, lessThanOrEqualTo(160.5));
    }

    expect(col0Rebuilt.toString(), 'HOUSE STARK');
    expect(col1Rebuilt.toString(), longRightCol);
  });

  test('quote, listItem and pre padding/width accounting never exceeds page height', () {
    final longLine = List.filled(10, 'narrow padded layout verification text').join(' ');
    final blocks = [
      EpubBlock(type: EpubBlockType.quote, text: longLine),
      EpubBlock(type: EpubBlockType.listItem, text: longLine),
      EpubBlock(type: EpubBlockType.pre, text: longLine),
    ];

    final pages = paginator.paginate(
      blocks: blocks,
      translations: const {},
      styleFor: (_) => style,
      translationStyle: style,
      width: 200,
      height: 150,
      gap: 0,
      indentEmFor: (_) => 0,
      paragraphSpacingFor: (_) => 8,
    );

    for (final page in pages) {
      var pageHeight = 0.0;
      for (final entry in page.entries) {
        pageHeight += entry.spacingBefore;
        final double effectiveW;
        var extraH = 0.0;
        if (entry.block.type == EpubBlockType.quote) {
          effectiveW = 200 - 15;
        } else if (entry.block.type == EpubBlockType.pre) {
          effectiveW = 200 - 16;
          extraH = 16;
        } else {
          final bullet = TextPainter(
            text: const TextSpan(text: '• ', style: style),
            textDirection: TextDirection.ltr,
          )..layout();
          final reserve = bullet.width > 16 * 0.8 ? bullet.width : 16 * 0.8;
          effectiveW = 200 - reserve;
        }
        final p = TextPainter(
          text: TextSpan(text: entry.text, style: style),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: effectiveW);
        pageHeight += p.height + extraH;
      }
      expect(pageHeight, lessThanOrEqualTo(150.5));
    }
  });

  test('WidgetSpan first-line indent is preserved under TextAlign.justify', () {
    const body =
        'Arya Stark walked steadily down the long narrow cobble lane before '
        'dawn while the cold mist lifted over the harbor rooftops.';
    final indentSpan = buildFirstLineIndentSpan(2.0, 20.0)!;
    final painter = TextPainter(
      text: TextSpan(
        style: const TextStyle(fontSize: 20, height: 1.5, fontFamily: 'monospace'),
        children: [indentSpan, const TextSpan(text: body)],
      ),
      textAlign: TextAlign.justify,
      textDirection: TextDirection.ltr,
      maxLines: null,
    );
    painter.setPlaceholderDimensions(
      firstLineIndentPlaceholderDimensions(2.0, 20.0),
    );
    painter.layout(maxWidth: 260);

    // Code unit 0 is the 40px inline placeholder; code unit 1 is 'A'.
    final firstCharBoxes = painter.getBoxesForSelection(
      const TextSelection(baseOffset: 1, extentOffset: 2),
    );
    expect(firstCharBoxes, isNotEmpty);
    expect(firstCharBoxes.first.left, greaterThanOrEqualTo(39.5));

    // Line 2 starts at left edge (close to 0), verifying only first line is indented.
    final secondLineStart = painter.getOffsetForCaret(
      const TextPosition(offset: 1),
      Rect.zero,
    );
    expect(secondLineStart.dx, greaterThanOrEqualTo(39.5));
  });

  test('justified paragraph pagination preserves text and monotonic startOffset', () {
    final text = List.generate(
      10,
      (i) => 'Word$i crosses the frostbound courtyard smoothly under starlight.',
    ).join(' ');
    final blocks = [EpubBlock(type: EpubBlockType.paragraph, text: text)];
    final pages = paginator.paginate(
      blocks: blocks,
      translations: const {},
      styleFor: (_) => style,
      translationStyle: style,
      width: 200,
      height: 120,
      gap: 0,
      indentEmFor: (_) => 2.0,
      paragraphSpacingFor: (_) => 8,
      textAlignFor: (_) => TextAlign.justify,
    );
    final entries = pages
        .expand((p) => p.entries)
        .where((e) => !e.translation)
        .toList();
    expect(entries.length, greaterThan(1));
    expect(entries.map((e) => e.text).join(), text);
    for (var i = 1; i < entries.length; i++) {
      expect(entries[i].startOffset, greaterThan(entries[i - 1].startOffset));
    }
  });

  test('native centered and right-aligned blocks keep alignment and zero indent under start/justify', () {
    const centeredParagraph = EpubBlock(
      type: EpubBlockType.paragraph,
      text: '* * *',
      centered: true,
      align: 'center',
    );
    const rightParagraph = EpubBlock(
      type: EpubBlockType.paragraph,
      text: '— Signature',
      align: 'right',
    );
    const normalParagraph = EpubBlock(
      type: EpubBlockType.paragraph,
      text: 'Regular body text.',
    );

    const customStart = TypographySettings(
      alignMode: TypographyAlignMode.start,
      firstLineIndentMode: FirstLineIndentMode.custom,
      firstLineIndentEm: 2.0,
    );
    const customJustify = TypographySettings(
      alignMode: TypographyAlignMode.justify,
      firstLineIndentMode: FirstLineIndentMode.custom,
      firstLineIndentEm: 2.0,
    );

    for (final mode in TypographyAlignMode.values) {
      expect(
        resolveBlockTextAlign(centeredParagraph, mode),
        TextAlign.center,
      );
      expect(
        resolveBlockTextAlign(rightParagraph, mode),
        TextAlign.end,
      );
    }
    expect(resolveBlockTextAlign(normalParagraph, TypographyAlignMode.start), TextAlign.start);
    expect(resolveBlockTextAlign(normalParagraph, TypographyAlignMode.justify), TextAlign.justify);

    expect(resolveBlockIndentEm(centeredParagraph, customStart), 0);
    expect(resolveBlockIndentEm(centeredParagraph, customJustify), 0);
    expect(resolveBlockIndentEm(rightParagraph, customStart), 0);
    expect(resolveBlockIndentEm(normalParagraph, customStart), 2.0);
    expect(resolveBlockIndentEm(normalParagraph, customJustify), 2.0);
  });
}
