import '../epub/epub_document.dart';

final RegExp _letterRegex = RegExp(r'\p{L}', unicode: true);
final RegExp _sentencePunctRegex = RegExp(r'[.!?,;:\u2026]');
final RegExp _wsSplitRegex = RegExp(r'\s+');

/// 是否为纯分隔符或无字母的装饰行（如 `* * *`、`***`、`—`、`42`）。
bool isDecorativeDividerText(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return true;
  return !_letterRegex.hasMatch(trimmed);
}

/// 表格单元格是否适合参与自动批量翻译（非空且包含真实文字而非纯数字/符号）。
bool isAutoTranslatableTableCell(String text) => !isDecorativeDividerText(text);

/// P2.6 自动批量翻译范围判定：
/// - 覆盖 `paragraph` / `quote` / `listItem` / `tableRow`（按有文字单元格）；
/// - 严格排除 `heading`、`image`、`pre`、纯符号分隔符以及短居中标签行。
bool isAutoTranslatableBlock(EpubBlock block) {
  switch (block.type) {
    case EpubBlockType.heading:
    case EpubBlockType.image:
    case EpubBlockType.pre:
      return false;
    case EpubBlockType.paragraph:
      final trimmed = block.text.trim();
      if (isDecorativeDividerText(trimmed)) return false;
      if (block.centered) {
        final wordCount = trimmed
            .split(_wsSplitRegex)
            .where((w) => w.isNotEmpty)
            .length;
        return trimmed.length >= 24 ||
            (_sentencePunctRegex.hasMatch(trimmed) && wordCount >= 4);
      }
      return true;
    case EpubBlockType.quote:
    case EpubBlockType.listItem:
      return !isDecorativeDividerText(block.text);
    case EpubBlockType.tableRow:
      return block.cells.any(
        (cell) => isAutoTranslatableTableCell(cell.map((r) => r.text).join()),
      );
  }
}
