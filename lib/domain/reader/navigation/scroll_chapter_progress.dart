import 'dart:math' as math;

import 'bookmark_target.dart';
import '../epub/epub_document.dart';
import '../epub/toc_helper.dart';

/// 基于 TOC 逻辑章节区间的滚动进度索引：
/// 解决多逻辑章合在同一个 XHTML 或长短段悬殊导致的“章节剩余 %”失真与章尾不归零问题。
class ScrollProgressIndex {
  ScrollProgressIndex._({
    required this.totalBlocks,
    required this.boundaries,
    required this.blockWeights,
    required this.prefixWeights,
  })  : _boundarySet = Set<int>.unmodifiable(boundaries),
        _chapterEndBlocks = _buildChapterEndBlocks(boundaries, totalBlocks);

  final int totalBlocks;
  final List<int> boundaries;
  final List<double> blockWeights;
  final List<double> prefixWeights;
  final Set<int> _boundarySet;
  final Set<int> _chapterEndBlocks;

  static Set<int> _buildChapterEndBlocks(
    List<int> boundaries,
    int totalBlocks,
  ) {
    if (totalBlocks <= 1 || boundaries.length < 2) return const <int>{};
    final ends = <int>{};
    for (var i = 1; i < boundaries.length; i++) {
      final endIdx = boundaries[i] - 1;
      if (endIdx >= 0 && endIdx < totalBlocks - 1) {
        ends.add(endIdx);
      }
    }
    return Set<int>.unmodifiable(ends);
  }

  bool isLogicalChapterStart(int globalIndex) =>
      _boundarySet.contains(globalIndex);

  bool isLogicalChapterEnd(int globalIndex) =>
      _chapterEndBlocks.contains(globalIndex);

  Set<int> localPageBreakBlocksForChapter(
    int chapterIndex,
    List<int> chapterStarts,
  ) {
    if (chapterIndex < 0 || chapterIndex + 1 >= chapterStarts.length) {
      return const <int>{};
    }
    final chStart = chapterStarts[chapterIndex];
    final chEnd = chapterStarts[chapterIndex + 1];
    final breaks = <int>{};
    for (final b in boundaries) {
      if (b > chStart && b < chEnd) {
        breaks.add(b - chStart);
      }
    }
    return breaks;
  }

  /// 检测物理章节 [chapterIndex] 末尾是否因文件拆分残留了“仅含章首图片/标题、正文落在下一物理章”
  /// 的逻辑章开头；若是，返回应移交到下一物理章页首的起始本地块索引。
  int? trailingHeaderCarryoverStart(
    EpubDocument doc,
    int chapterIndex,
    List<int> chapterStarts,
  ) {
    if (chapterIndex < 0 ||
        chapterIndex + 1 >= doc.chapters.length ||
        chapterIndex + 1 >= chapterStarts.length) {
      return null;
    }
    final blocks = doc.chapters[chapterIndex].blocks;
    final nextBlocks = doc.chapters[chapterIndex + 1].blocks;
    if (blocks.length < 2 || nextBlocks.isEmpty) return null;
    if (isLogicalChapterStart(chapterStarts[chapterIndex + 1])) return null;

    final chStart = chapterStarts[chapterIndex];
    int? tailStart;
    for (var local = blocks.length - 1; local >= 1; local--) {
      if (isLogicalChapterStart(chStart + local)) {
        tailStart = local;
        break;
      }
    }
    if (tailStart == null) return null;

    var hasHeading = false;
    for (var i = tailStart; i < blocks.length; i++) {
      final type = blocks[i].type;
      if (type == EpubBlockType.heading) {
        hasHeading = true;
      } else if (type != EpubBlockType.image) {
        return null;
      }
    }
    return hasHeading ? tailStart : null;
  }

  int computePagedRemainingPages({
    required int currentChapter,
    required int currentPage,
    required List<int> chapterStarts,
    required List<int> currentChapterPageBlocks,
    required int Function(int chapterIndex) pageCountForChapter,
    List<int>? Function(int chapterIndex)? cachedPageBlocksForChapter,
    List<int>? currentChapterPageGlobalBlocks,
  }) {
    if (totalBlocks <= 0 ||
        currentChapter < 0 ||
        currentChapter + 1 >= chapterStarts.length ||
        currentChapterPageBlocks.isEmpty) {
      return 0;
    }
    final pageIdx = currentPage.clamp(0, currentChapterPageBlocks.length - 1);
    final chStart = chapterStarts[currentChapter];
    final chEnd = chapterStarts[currentChapter + 1];
    int globalForPage(int p) {
      if (currentChapterPageGlobalBlocks != null &&
          p < currentChapterPageGlobalBlocks.length) {
        return currentChapterPageGlobalBlocks[p].clamp(0, totalBlocks - 1);
      }
      return (chStart + currentChapterPageBlocks[p]).clamp(0, totalBlocks - 1);
    }

    final currentGlobal = globalForPage(pageIdx);
    final span = logicalSpanForBlock(currentGlobal);

    if (span.end <= chEnd) {
      if (span.end == chEnd) {
        return currentChapterPageBlocks.length - 1 - pageIdx;
      }
      var lastLogicalPage = pageIdx;
      for (var p = pageIdx + 1; p < currentChapterPageBlocks.length; p++) {
        if (globalForPage(p) < span.end) {
          lastLogicalPage = p;
        } else {
          break;
        }
      }
      return (lastLogicalPage - pageIdx).clamp(
        0,
        currentChapterPageBlocks.length - 1,
      );
    }

    var remaining = currentChapterPageBlocks.length - 1 - pageIdx;
    var c = currentChapter + 1;
    while (c + 1 < chapterStarts.length && chapterStarts[c] < span.end) {
      final cStart = chapterStarts[c];
      final cEnd = chapterStarts[c + 1];
      if (cEnd <= span.end) {
        remaining += math.max(0, pageCountForChapter(c));
        c++;
        continue;
      }
      final cached = cachedPageBlocksForChapter?.call(c);
      if (cached != null && cached.isNotEmpty) {
        final limitLocal = span.end - cStart;
        var count = 0;
        for (final firstBlk in cached) {
          if (firstBlk < limitLocal) {
            count++;
          } else {
            break;
          }
        }
        remaining += count;
      } else {
        final cBlocks = math.max(1, cEnd - cStart);
        final covered = (span.end - cStart).clamp(1, cBlocks);
        final cPages = math.max(1, pageCountForChapter(c));
        remaining += ((cPages * covered) / cBlocks).ceil().clamp(1, cPages);
      }
      break;
    }
    return remaining;
  }

  factory ScrollProgressIndex.fromDocument(
    EpubDocument doc,
    List<int> chapterStarts,
  ) {
    final total = chapterStarts.isEmpty ? 0 : chapterStarts.last;
    if (doc.chapters.isEmpty || total <= 0) {
      return ScrollProgressIndex._(
        totalBlocks: 0,
        boundaries: const <int>[0],
        blockWeights: const <double>[],
        prefixWeights: const <double>[0.0],
      );
    }

    final weights = List<double>.filled(total, 32.0);
    for (var ch = 0; ch < doc.chapters.length; ch++) {
      final start = chapterStarts[ch];
      final blocks = doc.chapters[ch].blocks;
      for (var blk = 0; blk < blocks.length; blk++) {
        final b = blocks[blk];
        final g = start + blk;
        if (g >= total) break;
        if (b.type == EpubBlockType.image) {
          final w = b.imageWidth;
          final h = b.imageHeight;
          final est = (w > 0 && h > 0)
              ? (360.0 * (h / w)).clamp(120.0, 640.0)
              : 280.0;
          weights[g] = est.toDouble();
        } else {
          weights[g] = math.max(32.0, b.text.trim().length.toDouble());
        }
      }
    }

    final prefix = List<double>.filled(total + 1, 0.0);
    for (var i = 0; i < total; i++) {
      prefix[i + 1] = prefix[i] + weights[i];
    }

    final rawBounds = <int>{};
    for (final entry in doc.toc) {
      if (entry.chapter < 0 || entry.chapter >= doc.chapters.length) continue;
      final chapter = doc.chapters[entry.chapter];
      if (chapter.blocks.isEmpty) continue;
      var localBlk = resolveTocBlockIndex(chapter, entry.anchor);
      var pulled = 0;
      while (localBlk > 0 &&
          pulled < 2 &&
          chapter.blocks[localBlk - 1].type == EpubBlockType.heading) {
        localBlk--;
        pulled++;
      }
      final globalBlk =
          (chapterStarts[entry.chapter] + localBlk).clamp(0, total - 1);
      rawBounds.add(globalBlk);
    }

    List<int> sortedBounds;
    if (rawBounds.length >= 2) {
      sortedBounds = rawBounds.toList()..sort();
      if (sortedBounds.first > 0) {
        sortedBounds.insert(0, 0);
      }
    } else {
      final physical = <int>{};
      for (var ch = 0; ch < doc.chapters.length; ch++) {
        final s = chapterStarts[ch];
        if (s >= 0 && s < total) physical.add(s);
      }
      sortedBounds = physical.toList()..sort();
      if (sortedBounds.isEmpty) sortedBounds = <int>[0];
    }

    return ScrollProgressIndex._(
      totalBlocks: total,
      boundaries: sortedBounds,
      blockWeights: weights,
      prefixWeights: prefix,
    );
  }

  /// 返回全局块 [globalIndex] 所在逻辑章节范围 `[start, end)`（全局块索引，不含 end）。
  ({int start, int end}) logicalSpanForBlock(int globalIndex) {
    if (totalBlocks <= 0) return (start: 0, end: 0);
    final idx = globalIndex.clamp(0, totalBlocks - 1);
    var lo = 0;
    var hi = boundaries.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (boundaries[mid] <= idx) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    final start = boundaries[lo];
    final end = lo + 1 < boundaries.length ? boundaries[lo + 1] : totalBlocks;
    return (start: start, end: end);
  }

  ({double chapterRemainPct, double totalPct}) compute(
    Iterable<ScrollVisibleItem> visibleItems,
  ) {
    if (totalBlocks <= 0) {
      return (chapterRemainPct: 0.0, totalPct: 0.0);
    }
    ScrollVisibleItem? topItem;
    ScrollVisibleItem? endChapterItem;
    ScrollVisibleItem? endBookItem;
    final itemsList = <ScrollVisibleItem>[];
    for (final item in visibleItems) {
      if (item.index < 0 || item.index >= totalBlocks) continue;
      itemsList.add(item);
      if (item.trailingEdge > 0) {
        if (topItem == null || item.index < topItem.index) {
          topItem = item;
        }
      }
      if (item.index == totalBlocks - 1) {
        endBookItem = item;
      }
    }
    if (topItem == null) {
      return (chapterRemainPct: 100.0, totalPct: 0.0);
    }

    final span = logicalSpanForBlock(topItem.index);
    final chapterEndIdx = (span.end - 1).clamp(0, totalBlocks - 1);
    for (final item in itemsList) {
      if (item.index == chapterEndIdx) {
        endChapterItem = item;
        break;
      }
    }

    final itemHeight = topItem.trailingEdge - topItem.leadingEdge;
    final passedFraction = itemHeight > 0.0001
        ? (-topItem.leadingEdge / itemHeight).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final readWeight = prefixWeights[topItem.index] +
        blockWeights[topItem.index] * passedFraction;

    final double chapterRemainPct;
    if (endChapterItem != null && endChapterItem.trailingEdge <= 1.005) {
      chapterRemainPct = 0.0;
    } else {
      final chTotal =
          (prefixWeights[span.end] - prefixWeights[span.start]).clamp(1.0, 1e18);
      final chRemain = (prefixWeights[span.end] - readWeight).clamp(0.0, chTotal);
      chapterRemainPct = (chRemain / chTotal * 100.0).clamp(0.0, 100.0);
    }

    final double totalPct;
    if (endBookItem != null && endBookItem.trailingEdge <= 1.005) {
      totalPct = 100.0;
    } else {
      final bookTotal = prefixWeights[totalBlocks].clamp(1.0, 1e18);
      totalPct = (readWeight / bookTotal * 100.0).clamp(0.0, 100.0);
    }

    return (chapterRemainPct: chapterRemainPct, totalPct: totalPct);
  }
}

String _normalizeHeadingMatch(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();

/// 收集由目录项直接指向的短标题段落全局索引（如《Thunder》中以 `<p><b>Prologue</b></p>` 表示的章标题）。
Set<int> collectTocHeadingGlobalBlocks(
  EpubDocument doc,
  List<int> chapterStarts,
) {
  final result = <int>{};
  final total = chapterStarts.isEmpty ? 0 : chapterStarts.last;
  if (doc.chapters.isEmpty || total <= 0) return result;

  ({int ch, int blk})? resolveGlobal(int g) {
    if (g < 0 || g >= total) return null;
    for (var ch = 0; ch < doc.chapters.length; ch++) {
      final start = chapterStarts[ch];
      final end = chapterStarts[ch + 1];
      if (g >= start && g < end) {
        return (ch: ch, blk: g - start);
      }
    }
    return null;
  }

  for (final entry in doc.toc) {
    if (entry.chapter < 0 || entry.chapter >= doc.chapters.length) continue;
    final chapter = doc.chapters[entry.chapter];
    if (chapter.blocks.isEmpty) continue;
    final localBlk = resolveTocBlockIndex(chapter, entry.anchor);
    var candidateGlobal = chapterStarts[entry.chapter] + localBlk;
    var skippedImages = 0;
    while (candidateGlobal < total && skippedImages < 4) {
      final loc = resolveGlobal(candidateGlobal);
      if (loc == null) break;
      if (doc.chapters[loc.ch].blocks[loc.blk].type != EpubBlockType.image) {
        break;
      }
      candidateGlobal++;
      skippedImages++;
    }
    final loc = resolveGlobal(candidateGlobal);
    if (loc == null) continue;

    final block = doc.chapters[loc.ch].blocks[loc.blk];
    if (block.type == EpubBlockType.heading) {
      result.add(candidateGlobal);
      continue;
    }
    if (block.type != EpubBlockType.paragraph) continue;
    final trimmed = block.text.trim();
    if (trimmed.isEmpty || trimmed.length > 120) continue;
    final normBlock = _normalizeHeadingMatch(trimmed);
    final normEntry = _normalizeHeadingMatch(entry.title);
    final matchesTitle = normEntry.isNotEmpty &&
        (normBlock == normEntry ||
            normBlock.startsWith(normEntry) ||
            normEntry.startsWith(normBlock));
    if (loc.ch != entry.chapter) {
      if (matchesTitle) {
        result.add(candidateGlobal);
      }
      continue;
    }
    final looksLikeMultiSentenceProse =
        RegExp(r'[.!?][”"\x27)]?\s+[A-Z“"]').hasMatch(trimmed);
    final looksLikeSentenceEnd = RegExp(r'[.!?][”"\x27)]?$').hasMatch(trimmed);
    final nonEmptyRuns = <EpubInline>[
      for (final run in block.inlines)
        if (run.text.trim().isNotEmpty) run,
    ];
    final looksLikeHeadingStyle = block.centered ||
        (nonEmptyRuns.isNotEmpty && nonEmptyRuns.every((r) => r.bold));
    if (matchesTitle ||
        (skippedImages == 0 &&
            trimmed.length <= 60 &&
            looksLikeHeadingStyle &&
            !looksLikeMultiSentenceProse &&
            !looksLikeSentenceEnd)) {
      result.add(candidateGlobal);
    }
  }
  return result;
}

/// 将由 TOC 明确指向的逻辑章标题段落统一提升为 [EpubBlockType.heading]，
/// 保证全书标题在样式、间距、居中与缩进上与原生标题分段完全一致。
List<EpubChapter> promoteTocHeadingBlocks(EpubDocument doc) {
  if (doc.chapters.isEmpty || doc.toc.isEmpty) return doc.chapters;
  final starts = <int>[0];
  var acc = 0;
  for (final chapter in doc.chapters) {
    acc += chapter.blocks.length;
    starts.add(acc);
  }
  final headingGlobals = collectTocHeadingGlobalBlocks(doc, starts);
  if (headingGlobals.isEmpty) return doc.chapters;

  List<EpubChapter>? updated;
  for (var chIdx = 0; chIdx < doc.chapters.length; chIdx++) {
    final chapter = doc.chapters[chIdx];
    final chStart = starts[chIdx];
    final chEnd = starts[chIdx + 1];
    List<EpubBlock>? nextBlocks;
    for (var blkIdx = 0; blkIdx < chapter.blocks.length; blkIdx++) {
      final globalIdx = chStart + blkIdx;
      if (globalIdx >= chEnd || !headingGlobals.contains(globalIdx)) continue;
      final block = chapter.blocks[blkIdx];
      if (block.type != EpubBlockType.paragraph) continue;
      nextBlocks ??= List<EpubBlock>.of(chapter.blocks);
      nextBlocks[blkIdx] = EpubBlock(
        type: EpubBlockType.heading,
        text: block.text,
        inlines: block.inlines,
        level: 2,
        anchor: block.anchor,
        anchors: block.anchors,
        image: block.image,
        imageHref: block.imageHref,
        imageWidth: block.imageWidth,
        imageHeight: block.imageHeight,
        centered: block.centered,
        align: block.align,
        indentEm: block.indentEm,
        hasExplicitIndent: block.hasExplicitIndent,
        marginTopEm: block.marginTopEm,
        fontScale: block.fontScale,
        cells: block.cells,
        lineHeight: block.lineHeight,
        fontFamily: block.fontFamily,
        colorValue: block.colorValue,
      );
    }
    if (nextBlocks != null) {
      updated ??= List<EpubChapter>.of(doc.chapters);
      updated[chIdx] = EpubChapter(
        index: chapter.index,
        href: chapter.href,
        title: chapter.title,
        blocks: List<EpubBlock>.unmodifiable(nextBlocks),
      );
    }
  }
  return updated == null ? doc.chapters : List<EpubChapter>.unmodifiable(updated);
}
