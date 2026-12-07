import 'dart:io';

import 'package:anchor_reader/domain/reader/epub_document.dart';
import 'package:anchor_reader/domain/reader/hyphenator.dart';
import 'package:anchor_reader/domain/reader/reading_locator.dart';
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
}
