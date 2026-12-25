import '../epub/epub_document.dart';
import 'scroll_chapter_progress.dart';
import '../epub/toc_helper.dart';

class LogicalChapterAnchor {
  const LogicalChapterAnchor({
    required this.chapter,
    required this.block,
    required this.globalBlock,
    required this.title,
    this.tocIndex,
  });

  final int chapter;
  final int block;
  final int globalBlock;
  final String title;
  final int? tocIndex;
}

({int chapter, int block}) resolveGlobalBlockPosition(
  EpubDocument doc,
  List<int> chapterStarts,
  int globalBlock,
) {
  if (doc.chapters.isEmpty || chapterStarts.isEmpty) {
    return (chapter: 0, block: 0);
  }
  final total = chapterStarts.last;
  if (total <= 0) return (chapter: 0, block: 0);
  final g = globalBlock.clamp(0, total - 1);
  var lo = 0;
  var hi = doc.chapters.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (chapterStarts[mid] <= g) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  final ch = lo;
  final blkCount = doc.chapters[ch].blocks.length;
  final blk = blkCount <= 0 ? 0 : (g - chapterStarts[ch]).clamp(0, blkCount - 1);
  return (chapter: ch, block: blk);
}

List<LogicalChapterAnchor> buildLogicalChapterAnchors(
  EpubDocument doc,
  ScrollProgressIndex? index,
  List<int> chapterStarts,
) {
  if (doc.chapters.isEmpty || chapterStarts.isEmpty) {
    return const <LogicalChapterAnchor>[];
  }
  final total = chapterStarts.last;
  if (total <= 0) return const <LogicalChapterAnchor>[];

  final bounds = (index != null && index.boundaries.isNotEmpty)
      ? index.boundaries
      : [
          for (var ch = 0; ch < doc.chapters.length; ch++)
            if (doc.chapters[ch].blocks.isNotEmpty) chapterStarts[ch],
        ];
  if (bounds.isEmpty) {
    return const <LogicalChapterAnchor>[];
  }

  final anchors = <LogicalChapterAnchor>[];
  for (final globalBlk in bounds) {
    final pos = resolveGlobalBlockPosition(doc, chapterStarts, globalBlk);
    final tocIdx = activeTocIndex(
      doc: doc,
      currentChapter: pos.chapter,
      currentBlock: pos.block,
    );
    String title = '';
    if (tocIdx >= 0 &&
        tocIdx < doc.toc.length &&
        doc.toc[tocIdx].chapter == pos.chapter) {
      title = doc.toc[tocIdx].title.trim();
    }
    if (title.isEmpty) {
      final rawTitle = doc.chapters[pos.chapter].title.trim();
      title = rawTitle.isNotEmpty ? rawTitle : '第 ${pos.chapter + 1} 章';
    }
    anchors.add(
      LogicalChapterAnchor(
        chapter: pos.chapter,
        block: pos.block,
        globalBlock: globalBlk,
        title: title,
        tocIndex: (tocIdx >= 0 &&
                tocIdx < doc.toc.length &&
                doc.toc[tocIdx].chapter == pos.chapter)
            ? tocIdx
            : null,
      ),
    );
  }
  return anchors;
}

int findAnchorIndexForGlobalBlock(
  List<LogicalChapterAnchor> anchors,
  int currentGlobalBlock,
) {
  if (anchors.isEmpty) return -1;
  var lo = 0;
  var hi = anchors.length - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (anchors[mid].globalBlock <= currentGlobalBlock) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo;
}

LogicalChapterAnchor? findPreviousChapterAnchor(
  List<LogicalChapterAnchor> anchors,
  int currentGlobalBlock,
) {
  final idx = findAnchorIndexForGlobalBlock(anchors, currentGlobalBlock);
  if (idx <= 0) return null;
  return anchors[idx - 1];
}

LogicalChapterAnchor? findNextChapterAnchor(
  List<LogicalChapterAnchor> anchors,
  int currentGlobalBlock,
) {
  final idx = findAnchorIndexForGlobalBlock(anchors, currentGlobalBlock);
  if (idx < 0 || idx + 1 >= anchors.length) return null;
  return anchors[idx + 1];
}

({
  int chapter,
  int block,
  int globalBlock,
  String chapterTitle,
  double progress,
  int? tocIndex,
}) resolveBookProgressTarget({
  required EpubDocument doc,
  required List<int> chapterStarts,
  required int totalBlocks,
  required double fraction,
  ScrollProgressIndex? index,
  List<LogicalChapterAnchor>? anchors,
}) {
  final clamped = fraction.clamp(0.0, 1.0).toDouble();
  if (doc.chapters.isEmpty || totalBlocks <= 0 || chapterStarts.isEmpty) {
    return (
      chapter: 0,
      block: 0,
      globalBlock: 0,
      chapterTitle: '',
      progress: clamped,
      tocIndex: null,
    );
  }

  int targetGlobal;
  if (index != null &&
      index.prefixWeights.length == totalBlocks + 1 &&
      index.prefixWeights.last > 0) {
    final targetWeight = clamped * index.prefixWeights.last;
    var lo = 0;
    var hi = totalBlocks - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (index.prefixWeights[mid + 1] < targetWeight) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    targetGlobal = lo;
  } else {
    targetGlobal = (clamped * (totalBlocks - 1)).round().clamp(0, totalBlocks - 1);
  }

  final pos = resolveGlobalBlockPosition(doc, chapterStarts, targetGlobal);
  final effectiveAnchors =
      anchors ?? buildLogicalChapterAnchors(doc, index, chapterStarts);
  final anchorIdx = findAnchorIndexForGlobalBlock(effectiveAnchors, targetGlobal);
  final anchor = anchorIdx >= 0 ? effectiveAnchors[anchorIdx] : null;
  final title = anchor?.title ??
      (doc.chapters[pos.chapter].title.trim().isNotEmpty
          ? doc.chapters[pos.chapter].title.trim()
          : '第 ${pos.chapter + 1} 章');
  return (
    chapter: pos.chapter,
    block: pos.block,
    globalBlock: targetGlobal,
    chapterTitle: title,
    progress: clamped,
    tocIndex: anchor?.tocIndex,
  );
}

/// Parses user percentage strings (`"42"`, `"42.5"`, `"42.5%"`) to `0.0..1.0`.
double? parsePercentageInput(String raw) {
  final trimmed = raw.trim().replaceAll('%', '').trim();
  if (trimmed.isEmpty) return null;
  final value = double.tryParse(trimmed);
  if (value == null || !value.isFinite || value < 0 || value > 100) {
    return null;
  }
  return (value / 100.0).clamp(0.0, 1.0).toDouble();
}

/// Session-scoped history stack tracking slider drag jumps for `<` / `>`.
class QuickJumpHistory<T> {
  final List<T> _entries = <T>[];
  int _cursor = -1;

  bool get isEmpty => _entries.isEmpty;
  bool get canGoBack => _cursor > 0;
  bool get canGoForward => _cursor >= 0 && _cursor + 1 < _entries.length;
  T? get current =>
      (_cursor >= 0 && _cursor < _entries.length) ? _entries[_cursor] : null;
  int get length => _entries.length;
  int get cursor => _cursor;

  void reset([T? initial]) {
    _entries.clear();
    if (initial != null) {
      _entries.add(initial);
      _cursor = 0;
    } else {
      _cursor = -1;
    }
  }

  void push(T target) {
    if (_cursor >= 0 && _entries[_cursor] == target) {
      return;
    }
    if (_cursor + 1 < _entries.length) {
      _entries.removeRange(_cursor + 1, _entries.length);
    }
    _entries.add(target);
    _cursor = _entries.length - 1;
  }

  T? goBack() {
    if (!canGoBack) return null;
    _cursor--;
    return _entries[_cursor];
  }

  T? goForward() {
    if (!canGoForward) return null;
    _cursor++;
    return _entries[_cursor];
  }
}
