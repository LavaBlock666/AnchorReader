import 'package:anchor_reader/domain/reader/epub_document.dart';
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
}
