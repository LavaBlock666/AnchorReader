typedef VisibleScrollItem = ({
  int index,
  double leadingEdge,
  double trailingEdge,
});

typedef ScrollAnchorCompensation = ({int index, double alignment});

/// 判断在全局索引 [insertedGlobalIndex] 处插入译文块时，是否需要在渲染后恢复视口锚点。
/// 若插入块严格位于当前主要可见首项之上，返回该可见首项的 `(index, leadingEdge)`；
/// 否则返回 `null`，允许视口内及下方段落自然展开。
ScrollAnchorCompensation? selectScrollAnchorForInsertion({
  required Iterable<VisibleScrollItem> visibleItems,
  required int insertedGlobalIndex,
  double topVisibilityThreshold = 0.05,
}) {
  final sorted = visibleItems.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  if (sorted.isEmpty) return null;

  var anchor = sorted.first;
  for (final item in sorted) {
    if (item.trailingEdge > topVisibilityThreshold) {
      anchor = item;
      break;
    }
  }
  if (insertedGlobalIndex < anchor.index) {
    return (index: anchor.index, alignment: anchor.leadingEdge);
  }
  return null;
}

/// 判断缓存译文键 `canvas:<chapter>:<block>` 在超出 [chapterWindow] 时是否应被驱逐。
bool shouldEvictTranslationKey(
  String key, {
  required int currentChapter,
  int chapterWindow = 6,
}) {
  final parts = key.split(':');
  if (parts.length < 3 || parts[0] != 'canvas') return true;
  final chapter = int.tryParse(parts[1]);
  if (chapter == null) return true;
  return (chapter - currentChapter).abs() > chapterWindow;
}

/// 为滚动模式连续预译收集目标段落，临近章尾时平滑跨越到后续章节（最多跨 [maxChapterSpan] 章）。
List<({int chapter, int block})> collectScrollAutoTranslateTargets({
  required List<int> chapterBlockCounts,
  required bool Function(int chapter, int block) isTranslatable,
  required int startChapter,
  required int startBlock,
  int maxTargets = 12,
  int maxChapterSpan = 2,
}) {
  if (chapterBlockCounts.isEmpty || maxTargets <= 0 || maxChapterSpan <= 0) {
    return const [];
  }
  final firstChapter = startChapter.clamp(0, chapterBlockCounts.length - 1);
  final endChapter =
      (firstChapter + maxChapterSpan).clamp(firstChapter, chapterBlockCounts.length);
  final targets = <({int chapter, int block})>[];

  for (var c = firstChapter; c < endChapter && targets.length < maxTargets; c++) {
    final count = chapterBlockCounts[c];
    final initialBlock = c == firstChapter ? startBlock.clamp(0, count) : 0;
    for (var b = initialBlock; b < count && targets.length < maxTargets; b++) {
      if (isTranslatable(c, b)) {
        targets.add((chapter: c, block: b));
      }
    }
  }
  return targets;
}

/// 返回滚动视口中第一个未从顶部被裁切掉的块索引。
/// 若顶部块仅在视口顶端露出一截 (`leadingEdge < topCutoff`)，则视为正在滑出的上方上下文，
/// 返回下一块完整或顶边进入视口的块索引；若单个超长段落占满屏幕，回退到主要可见块。
int? firstUnclippedScrollIndex(
  Iterable<VisibleScrollItem> visibleItems, {
  double topCutoff = 0.0,
}) {
  final sorted = visibleItems.toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  if (sorted.isEmpty) return null;

  for (final item in sorted) {
    if (item.leadingEdge >= topCutoff - 0.001) {
      return item.index;
    }
  }
  for (final item in sorted) {
    if (item.trailingEdge > 0.25) {
      return item.index;
    }
  }
  return sorted.first.index;
}

/// 判断滚动模式下新完成的译文是否位于当前阅读位置之上，应延后至回滚再展开（防止跳位）。
bool shouldDeferScrollTranslation({
  required Iterable<VisibleScrollItem> visibleItems,
  required int translatedGlobalIndex,
  double topCutoff = 0.0,
}) {
  final anchorIndex = firstUnclippedScrollIndex(
    visibleItems,
    topCutoff: topCutoff,
  );
  if (anchorIndex == null) return false;
  return translatedGlobalIndex < anchorIndex;
}

/// 判断翻页模式下新完成的译文是否属于当前页之前的页面，应暂存而不打断当前页排版。
bool shouldDeferPagedTranslation({
  required int currentChapter,
  required int currentPageFirstBlock,
  required int translatedChapter,
  required int translatedBlock,
}) {
  if (translatedChapter < currentChapter) return true;
  if (translatedChapter == currentChapter &&
      translatedBlock < currentPageFirstBlock) {
    return true;
  }
  return false;
}

/// 分层批量翻译队列剪枝规则：
/// - 人工双击/重译任务仅在跨章后取消；
/// - 尚未开始的自动排队任务超出当前窗口即立刻移除；
/// - 正在推理中的自动任务仅在远离当前阅读位置时强制中止底层生成。
bool shouldCancelTranslationTask({
  required String? key,
  required bool manual,
  required bool isActive,
  required bool verticalScroll,
  required int currentChapter,
  required int currentBlock,
  required int currentPageIndex,
  required int queueWindow,
  required int Function(int chapter, int block) toGlobalBlock,
  int? Function(int chapter, int block)? pageIndexForBlock,
}) {
  if (key == null) return false;
  final parts = key.split(':');
  if (parts.length < 3 || parts[0] != 'canvas') return false;
  final taskChapter = int.tryParse(parts[1]);
  final taskBlock = int.tryParse(parts[2]);
  if (taskChapter == null || taskBlock == null) return false;

  if (manual) {
    return taskChapter != currentChapter;
  }

  final taskGlobal = toGlobalBlock(taskChapter, taskBlock);
  final currentGlobal = toGlobalBlock(currentChapter, currentBlock);
  final horizon = (queueWindow * 3).clamp(12, 48);

  if (!isActive) {
    if (!verticalScroll) {
      return taskChapter != currentChapter ||
          taskBlock < currentBlock ||
          taskBlock > currentBlock + horizon;
    }
    return taskGlobal < currentGlobal || taskGlobal > currentGlobal + horizon;
  }

  if (!verticalScroll) {
    if (taskChapter != currentChapter) return true;
    final taskPage = pageIndexForBlock?.call(taskChapter, taskBlock);
    if (taskPage != null) {
      return (taskPage - currentPageIndex).abs() > 1;
    }
    return (taskBlock - currentBlock).abs() > 8;
  }

  return (taskChapter - currentChapter).abs() > 1 ||
      taskGlobal < currentGlobal - 3 ||
      taskGlobal > currentGlobal + 10;
}

