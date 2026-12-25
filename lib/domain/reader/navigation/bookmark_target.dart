import 'dart:math' as math;

import '../../../features/reader/chapter_paginator.dart';

/// Viewport item bounds for scroll-mode bookmark targeting.
class ScrollVisibleItem {
  const ScrollVisibleItem({
    required this.index,
    required this.leadingEdge,
    required this.trailingEdge,
  });

  final int index;
  final double leadingEdge;
  final double trailingEdge;
}

/// Picks the paragraph block to bookmark in scroll mode:
/// 1) The first paragraph fully visible within [visibleTop..visibleBottom].
/// 2) Otherwise, the paragraph covering the largest vertical fraction of the viewport.
int? pickScrollBookmarkItemIndex(
  Iterable<ScrollVisibleItem> items, {
  required int totalBlocks,
  double visibleTop = 0.0,
  double visibleBottom = 1.0,
}) {
  if (totalBlocks <= 0) return null;
  final visible = items
      .where(
        (item) =>
            item.index >= 0 &&
            item.index < totalBlocks &&
            item.trailingEdge > visibleTop &&
            item.leadingEdge < visibleBottom,
      )
      .toList()
    ..sort((a, b) => a.index.compareTo(b.index));
  if (visible.isEmpty) return null;

  const eps = 0.001;
  for (final item in visible) {
    if (item.leadingEdge >= visibleTop - eps &&
        item.trailingEdge <= visibleBottom + eps) {
      return item.index;
    }
  }

  ScrollVisibleItem? best;
  var bestCoverage = -1.0;
  for (final item in visible) {
    final overlap = math.min(item.trailingEdge, visibleBottom) -
        math.max(item.leadingEdge, visibleTop);
    if (overlap > bestCoverage) {
      bestCoverage = overlap;
      best = item;
    }
  }
  return best?.index;
}

/// Picks the paragraph entry to bookmark on a paginated page:
/// 1) The first non-translation paragraph wholly contained on [page].
/// 2) Otherwise, the non-translation paragraph occupying the largest portion of [page].
PagedEntry? pickPagedBookmarkEntry(
  ChapterPage page, {
  ChapterPage? nextPage,
}) {
  final bodyEntries =
      page.entries.where((e) => !e.translation).toList(growable: false);
  if (bodyEntries.isEmpty) return null;

  final continuedOnNext = nextPage == null
      ? const <int>{}
      : {
          for (final nextEntry in nextPage.entries)
            if (!nextEntry.translation && !nextEntry.startsParagraph)
              nextEntry.index,
        };

  for (final entry in bodyEntries) {
    final isComplete = entry.startsParagraph &&
        entry.startOffset == 0 &&
        !continuedOnNext.contains(entry.index);
    if (isComplete) {
      return entry;
    }
  }

  PagedEntry? best;
  var bestScore = -1;
  for (final entry in bodyEntries) {
    final score = entry.block.type.name == 'image'
        ? math.max(200, entry.text.trim().length)
        : entry.text.trim().length;
    if (score > bestScore) {
      bestScore = score;
      best = entry;
    }
  }
  return best ?? bodyEntries.first;
}
