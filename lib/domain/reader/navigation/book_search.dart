import 'dart:math' as math;

import 'book_quick_jump.dart';
import '../epub/epub_document.dart';
import 'scroll_chapter_progress.dart';

class BookSearchMatch {
  const BookSearchMatch({
    required this.chapter,
    required this.block,
    required this.cellIndex,
    required this.start,
    required this.end,
    required this.chapterTitle,
    required this.snippet,
    required this.snippetMatchStart,
    required this.snippetMatchEnd,
  });

  final int chapter;
  final int block;
  final int cellIndex;
  final int start;
  final int end;
  final String chapterTitle;
  final String snippet;
  final int snippetMatchStart;
  final int snippetMatchEnd;
}

class BookSearchChapterGroup {
  const BookSearchChapterGroup({
    required this.chapterTitle,
    required this.matches,
  });

  final String chapterTitle;
  final List<BookSearchMatch> matches;
}

({
  List<BookSearchMatch> matches,
  List<BookSearchChapterGroup> groups,
  bool truncated,
}) searchEpubDocument({
  required EpubDocument doc,
  required String query,
  List<int>? chapterStarts,
  ScrollProgressIndex? progressIndex,
  int maxResults = 500,
}) {
  final needle = query.trim();
  if (needle.isEmpty || doc.chapters.isEmpty) {
    return (
      matches: const <BookSearchMatch>[],
      groups: const <BookSearchChapterGroup>[],
      truncated: false,
    );
  }

  final effectiveStarts = chapterStarts ?? _computeChapterStarts(doc);
  final effectiveProgress =
      progressIndex ?? ScrollProgressIndex.fromDocument(doc, effectiveStarts);
  final anchors = buildLogicalChapterAnchors(
    doc,
    effectiveProgress,
    effectiveStarts,
  );

  final lowerNeedle = needle.toLowerCase();
  final needleLen = needle.length;
  final matches = <BookSearchMatch>[];
  var truncated = false;

  void scanText({
    required int chapter,
    required int block,
    required int cellIndex,
    required String rawText,
    required String chapterTitle,
  }) {
    if (rawText.isEmpty || truncated) return;
    final lowerText = rawText.toLowerCase();
    var cursor = 0;
    while (cursor <= lowerText.length - needleLen) {
      final hit = lowerText.indexOf(lowerNeedle, cursor);
      if (hit < 0) break;
      final hitEnd = hit + needleLen;
      final excerpt = _buildSnippet(rawText, hit, hitEnd);
      matches.add(
        BookSearchMatch(
          chapter: chapter,
          block: block,
          cellIndex: cellIndex,
          start: hit,
          end: hitEnd,
          chapterTitle: chapterTitle,
          snippet: excerpt.snippet,
          snippetMatchStart: excerpt.matchStart,
          snippetMatchEnd: excerpt.matchEnd,
        ),
      );
      if (matches.length >= maxResults) {
        truncated = true;
        return;
      }
      cursor = hitEnd;
    }
  }

  for (var chIdx = 0; chIdx < doc.chapters.length && !truncated; chIdx++) {
    final chapter = doc.chapters[chIdx];
    final chStart = chIdx < effectiveStarts.length ? effectiveStarts[chIdx] : 0;
    for (var blkIdx = 0; blkIdx < chapter.blocks.length && !truncated; blkIdx++) {
      final block = chapter.blocks[blkIdx];
      if (block.type == EpubBlockType.image) continue;

      final anchorIdx = findAnchorIndexForGlobalBlock(anchors, chStart + blkIdx);
      final title = anchorIdx >= 0
          ? anchors[anchorIdx].title
          : (chapter.title.trim().isNotEmpty
              ? chapter.title.trim()
              : '第 ${chIdx + 1} 章');

      if (block.type == EpubBlockType.tableRow && block.cells.isNotEmpty) {
        for (var cellIdx = 0;
            cellIdx < block.cells.length && !truncated;
            cellIdx++) {
          final cellText = block.cells[cellIdx].map((r) => r.text).join();
          scanText(
            chapter: chIdx,
            block: blkIdx,
            cellIndex: cellIdx,
            rawText: cellText,
            chapterTitle: title,
          );
        }
      } else {
        scanText(
          chapter: chIdx,
          block: blkIdx,
          cellIndex: 0,
          rawText: block.text,
          chapterTitle: title,
        );
      }
    }
  }

  final groups = <BookSearchChapterGroup>[];
  for (final match in matches) {
    if (groups.isEmpty || groups.last.chapterTitle != match.chapterTitle) {
      groups.add(
        BookSearchChapterGroup(
          chapterTitle: match.chapterTitle,
          matches: <BookSearchMatch>[match],
        ),
      );
    } else {
      groups.last.matches.add(match);
    }
  }

  return (matches: matches, groups: groups, truncated: truncated);
}

List<int> _computeChapterStarts(EpubDocument doc) {
  final starts = <int>[0];
  var acc = 0;
  for (final chapter in doc.chapters) {
    acc += chapter.blocks.length;
    starts.add(acc);
  }
  return starts;
}

({String snippet, int matchStart, int matchEnd}) _buildSnippet(
  String text,
  int start,
  int end,
) {
  const leadWindow = 28;
  const tailWindow = 52;
  final rawBegin = math.max(0, start - leadWindow);
  final rawEnd = math.min(text.length, end + tailWindow);
  final prefixEllipsis = rawBegin > 0 ? '…' : '';
  final suffixEllipsis = rawEnd < text.length ? '…' : '';

  final before = _normalizeSnippetSegment(text.substring(rawBegin, start));
  final target = _normalizeSnippetSegment(text.substring(start, end));
  final after = _normalizeSnippetSegment(text.substring(end, rawEnd));

  final snippet = '$prefixEllipsis$before$target$after$suffixEllipsis';
  final matchStart = prefixEllipsis.length + before.length;
  final matchEnd = matchStart + target.length;
  return (snippet: snippet, matchStart: matchStart, matchEnd: matchEnd);
}

String _normalizeSnippetSegment(String raw) =>
    raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ');

/// Finds the match in [matches] closest to `(currentChapter, currentBlock,
/// currentOffset)` using bidirectional `(globalBlock, charOffset)` distance.
///
/// Ties are broken in favor of matches at or after the current position.
int findNearestSearchMatchIndex({
  required List<BookSearchMatch> matches,
  required List<int> chapterStarts,
  required int currentChapter,
  required int currentBlock,
  int currentOffset = 0,
}) {
  if (matches.isEmpty) return -1;
  int globalOf(int ch, int blk) {
    if (chapterStarts.length >= 2) {
      final c = ch.clamp(0, chapterStarts.length - 2);
      return chapterStarts[c] + blk;
    }
    return ch * 100000 + blk;
  }

  final currentGlobal = globalOf(currentChapter, currentBlock);
  var bestIndex = 0;
  var bestBlockDist = 1 << 30;
  var bestOffsetDist = 1 << 30;
  var bestIsForwardOrAt = false;

  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final mGlobal = globalOf(m.chapter, m.block);
    final blockDiff = mGlobal - currentGlobal;
    final blockDist = blockDiff.abs();
    final offsetDiff = blockDiff == 0 ? (m.start - currentOffset) : 0;
    final offsetDist = blockDiff == 0 ? offsetDiff.abs() : 0;
    final isForwardOrAt = blockDiff > 0 || (blockDiff == 0 && offsetDiff >= 0);

    var better = false;
    if (blockDist < bestBlockDist) {
      better = true;
    } else if (blockDist == bestBlockDist) {
      if (offsetDist < bestOffsetDist) {
        better = true;
      } else if (offsetDist == bestOffsetDist &&
          isForwardOrAt &&
          !bestIsForwardOrAt) {
        better = true;
      }
    }

    if (better) {
      bestIndex = i;
      bestBlockDist = blockDist;
      bestOffsetDist = offsetDist;
      bestIsForwardOrAt = isForwardOrAt;
    }
  }
  return bestIndex;
}
