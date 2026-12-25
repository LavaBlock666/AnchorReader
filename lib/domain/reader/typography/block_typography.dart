import 'package:material_ui/material_ui.dart';

import '../epub/epub_document.dart';
import 'typography_settings.dart';

/// 解析阅读块的最终对齐方式。
/// 原生居中或右对齐的块始终保留其原生对齐；开启「强制居中」章节标题对齐时，
/// 标题块与目录指向的短标题段统一居中。
TextAlign resolveBlockTextAlign(
  EpubBlock block,
  TypographyAlignMode alignMode, {
  HeadingAlignMode headingAlignMode = HeadingAlignMode.followBook,
  bool isTocHeadingBlock = false,
}) {
  if (headingAlignMode == HeadingAlignMode.center &&
      (block.type == EpubBlockType.heading || isTocHeadingBlock)) {
    return TextAlign.center;
  }
  final bookAlign = switch (block.align) {
    'center' => TextAlign.center,
    'right' => TextAlign.end,
    'justify' => TextAlign.justify,
    _ => block.centered ? TextAlign.center : TextAlign.start,
  };
  if (bookAlign == TextAlign.center || bookAlign == TextAlign.end) {
    return bookAlign;
  }
  if (block.type != EpubBlockType.paragraph &&
      block.type != EpubBlockType.quote &&
      block.type != EpubBlockType.listItem) {
    return bookAlign;
  }
  return switch (alignMode) {
    TypographyAlignMode.followBook => bookAlign,
    TypographyAlignMode.start => TextAlign.start,
    TypographyAlignMode.justify => TextAlign.justify,
  };
}

/// 解析阅读块的首行缩进 em。
/// 仅普通左/两端对齐的正文段落使用首行缩进；居中/右对齐及居中章标题段不缩进。
double resolveBlockIndentEm(
  EpubBlock block,
  TypographySettings typography, {
  bool isTocHeadingBlock = false,
}) {
  if (block.type != EpubBlockType.paragraph) return 0;
  if (typography.headingAlignMode == HeadingAlignMode.center &&
      isTocHeadingBlock) {
    return 0;
  }
  if (block.centered || block.align == 'center' || block.align == 'right') {
    return 0;
  }
  if (typography.firstLineIndentMode == FirstLineIndentMode.custom) {
    return typography.firstLineIndentEm;
  }
  if (block.hasExplicitIndent) {
    return block.indentEm;
  }
  return block.indentEm > 0
      ? block.indentEm
      : typography.firstLineIndentFallbackEm;
}
