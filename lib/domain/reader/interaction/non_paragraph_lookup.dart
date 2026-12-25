import '../epub/epub_document.dart';
import '../typography/hyphenator.dart';
import 'lookup_token_rules.dart';

/// 阅读块的交互模式分类：区分普通正文、可译非段落块（引用/列表）与仅快速查词非段落块（标题/代码/分栏表格）。
enum BlockTapMode {
  bodyParagraph,
  translatableNonParagraph,
  lookupOnlyNonParagraph,
  nonText,
}

BlockTapMode blockTapModeFor(EpubBlockType type) {
  switch (type) {
    case EpubBlockType.paragraph:
      return BlockTapMode.bodyParagraph;
    case EpubBlockType.quote:
    case EpubBlockType.listItem:
      return BlockTapMode.translatableNonParagraph;
    case EpubBlockType.heading:
    case EpubBlockType.pre:
      return BlockTapMode.lookupOnlyNonParagraph;
    case EpubBlockType.tableRow:
      return BlockTapMode.translatableNonParagraph;
    case EpubBlockType.image:
      return BlockTapMode.nonText;
  }
}

bool isNonParagraphTextBlock(EpubBlockType type) =>
    type != EpubBlockType.paragraph && type != EpubBlockType.image;

/// 表格/分栏行的列间距与上下容器内边距（分页器、定位器与渲染器共同复用，确保高度与列宽 100% 一致）。
const double tableColumnGap = 12.0;
const double tableRowVerticalPadding = 8.0; // 4dp top + 4dp bottom

double tableCellWidth(double rowWidth, int cellCount) {
  if (cellCount <= 1) return rowWidth.clamp(24.0, rowWidth).toDouble();
  return ((rowWidth - tableColumnGap * (cellCount - 1)) / cellCount)
      .clamp(24.0, rowWidth)
      .toDouble();
}

String tableCellTranslationKey(int chapter, int paragraph, int cellIndex) =>
    'canvas:$chapter:$paragraph:c$cellIndex';

({int chapter, int paragraph, int cellIndex})? parseTableCellTranslationKey(
  String? raw,
) {
  if (raw == null || !raw.startsWith('canvas:')) return null;
  final parts = raw.split(':');
  if (parts.length != 4 || !parts[3].startsWith('c')) return null;
  final chapter = int.tryParse(parts[1]);
  final paragraph = int.tryParse(parts[2]);
  final cellIndex = int.tryParse(parts[3].substring(1));
  if (chapter == null || paragraph == null || cellIndex == null) return null;
  return (chapter: chapter, paragraph: paragraph, cellIndex: cellIndex);
}

/// 将渲染层 `sliceDisplay` 中的局部显示字符偏移映射回原始文本 `sourceText` 并提取目标单词。
({int start, int end, String word})? resolveWordInSource({
  required String sourceText,
  required int sliceStart,
  required String sliceDisplay,
  required int localDisplayOffset,
  required LookupTokenRules rules,
  bool allowPreviousFallback = true,
}) {
  if (sourceText.isEmpty) return null;
  final clampedDisplay = localDisplayOffset.clamp(0, sliceDisplay.length);
  final localOrigOffset =
      displayOffsetToOriginal(sliceDisplay, clampedDisplay);
  final offsetInSource = sliceStart + localOrigOffset;
  final range = findBodyWordRangeAtOffset(
    sourceText,
    offsetInSource,
    rules,
    allowPreviousFallback: allowPreviousFallback,
  );
  if (range == null) return null;
  final word = sourceText.substring(range.start, range.end);
  if (!RegExp('[A-Za-z]').hasMatch(word)) return null;
  return (start: range.start, end: range.end, word: word);
}
