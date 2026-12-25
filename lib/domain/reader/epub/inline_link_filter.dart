import 'epub_document.dart';

/// 判断整章是否属于目录/索引类页面（链接占比高或文件名为 TOC/Nav），此类页面保留短链接可点击。
bool isTocLikeChapter(EpubChapter chapter) {
  final lowerHref = chapter.href.toLowerCase().split('/').last;
  if (lowerHref.contains('toc') ||
      lowerHref == 'nav.xhtml' ||
      lowerHref == 'nav.html' ||
      lowerHref.contains('contents')) {
    return true;
  }
  var nonEmpty = 0;
  var withLinks = 0;
  for (final block in chapter.blocks) {
    if (block.text.trim().isEmpty) continue;
    nonEmpty++;
    if (block.inlines.any((run) => run.href != null)) {
      withLinks++;
    }
  }
  return nonEmpty >= 3 && withLinks * 2 >= nonEmpty;
}

final RegExp _pureDigitsPattern = RegExp(r'^\d+$');
final RegExp _romanNumeralPattern = RegExp(r'^[ivxlcdmIVXLCDM]{1,7}$');
final RegExp _bracketedIndexPattern = RegExp(r'^[\[\(\{]?\d{1,4}[\]\)\}\.]?$');
final RegExp _punctuationOnlyPattern = RegExp(
  r'^[\s\*\†\‡\§\^\[\]\(\)\{\}\-\–\—\•\·#.,:;!?~`|/\\]+$',
);

/// 判断非目录页中的行内链接文本是否属于过短噪声/页码/符号标记（应屏蔽跳转）。
bool isShortNoiseInlineLink(String text, {required bool isTocLike}) {
  if (isTocLike) return false;
  final trimmed = text.trim();
  if (trimmed.isEmpty) return true;
  if (_pureDigitsPattern.hasMatch(trimmed)) return true;
  if (_romanNumeralPattern.hasMatch(trimmed)) return true;
  if (_bracketedIndexPattern.hasMatch(trimmed)) return true;
  if (_punctuationOnlyPattern.hasMatch(trimmed)) return true;
  if (trimmed.length <= 3) return true;
  return false;
}
