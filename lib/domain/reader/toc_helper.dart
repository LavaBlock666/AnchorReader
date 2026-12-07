import 'epub_document.dart';

String _safeDecodeUri(String value) {
  try {
    return Uri.decodeFull(value);
  } catch (_) {
    return value;
  }
}

/// Resolves the target block index within [chapter] for a TOC entry [anchor].
int resolveTocBlockIndex(EpubChapter chapter, String? anchor) {
  if (anchor == null || anchor.isEmpty) return 0;
  for (var i = 0; i < chapter.blocks.length; i++) {
    if (chapter.blocks[i].hasAnchor(anchor)) return i;
  }
  final decoded = _safeDecodeUri(anchor);
  if (decoded != anchor) {
    for (var i = 0; i < chapter.blocks.length; i++) {
      if (chapter.blocks[i].hasAnchor(decoded)) return i;
    }
  }
  return 0;
}

/// Finds the most specific TOC entry index matching `(currentChapter, currentBlock)`.
///
/// Prefers the last TOC item whose resolved `(chapter, block)` is less than or
/// equal to the user's current reading position so multi-anchor chapters and
/// nested subchapters highlight accurately.
int activeTocIndex({
  required EpubDocument doc,
  required int currentChapter,
  required int currentBlock,
}) {
  if (doc.toc.isEmpty) return -1;
  var best = -1;
  for (var i = 0; i < doc.toc.length; i++) {
    final entry = doc.toc[i];
    if (entry.chapter < 0 || entry.chapter >= doc.chapters.length) continue;
    if (entry.chapter < currentChapter) {
      best = i;
    } else if (entry.chapter == currentChapter) {
      final targetBlock = resolveTocBlockIndex(
        doc.chapters[entry.chapter],
        entry.anchor,
      );
      if (targetBlock <= currentBlock) {
        best = i;
      }
    }
  }
  if (best >= 0) return best;
  final sameChapter = doc.toc.indexWhere((e) => e.chapter == currentChapter);
  return sameChapter >= 0 ? sameChapter : 0;
}
