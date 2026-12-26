import 'dart:math' as math;

import '../epub/epub_document.dart';
import 'book_search.dart';
import 'reader_annotations.dart';
import 'reading_notes_codec.dart';
import 'scroll_chapter_progress.dart';
import '../epub/toc_helper.dart';
import '../translation/translation_remap.dart';

/// Resolved location of a highlight inside the active [EpubDocument].
class ResolvedHighlightRange {
  const ResolvedHighlightRange({
    required this.chapter,
    required this.startBlock,
    required this.startOffset,
    required this.endBlock,
    required this.endOffset,
    this.relocated = false,
  });

  final int chapter;
  final int startBlock;
  final int startOffset;
  final int endBlock;
  final int endOffset;
  final bool relocated;
}

/// Resolved location of a bookmark inside the active [EpubDocument].
class ResolvedBookmarkLocation {
  const ResolvedBookmarkLocation({
    required this.chapter,
    required this.block,
    required this.offset,
    this.relocated = false,
  });

  final int chapter;
  final int block;
  final int offset;
  final bool relocated;
}

/// Pending DB update for a remapped highlight.
class HighlightAnchorUpdate {
  const HighlightAnchorUpdate({
    required this.id,
    required this.chapter,
    required this.startBlock,
    required this.startOffset,
    required this.endBlock,
    required this.endOffset,
    required this.chapterTitle,
  });

  final String id;
  final int chapter;
  final int startBlock;
  final int startOffset;
  final int endBlock;
  final int endOffset;
  final String chapterTitle;
}

/// Pending DB update for a remapped bookmark.
class BookmarkAnchorUpdate {
  const BookmarkAnchorUpdate({
    required this.id,
    required this.chapter,
    required this.block,
    required this.offset,
    required this.chapterTitle,
  });

  final String id;
  final int chapter;
  final int block;
  final int offset;
  final String chapterTitle;
}

/// Resolves the logical chapter title from [doc.toc] for `(chapter, block)`.
///
/// Unlike physical XHTML titles, this follows the active TOC entry even when
/// a logical chapter spans multiple XHTML files. Falls back to the physical
/// chapter title, [fallbackTitle], or `第 N 章` only when no preceding TOC
/// entry matches the location.
String resolveLogicalChapterTitleForLocation(
  EpubDocument doc,
  int chapter,
  int block, {
  String fallbackTitle = '',
}) {
  if (doc.chapters.isEmpty) {
    final fb = fallbackTitle.trim();
    return fb.isNotEmpty ? fb : '第 ${chapter + 1} 章';
  }
  final ch = chapter.clamp(0, doc.chapters.length - 1);
  final maxBlk = (doc.chapters[ch].blocks.length - 1).clamp(0, 1 << 30);
  final blk = block.clamp(0, maxBlk);
  final idx = activeTocIndex(
    doc: doc,
    currentChapter: ch,
    currentBlock: blk,
  );
  if (idx >= 0 && idx < doc.toc.length) {
    final entry = doc.toc[idx];
    if (entry.chapter <= ch) {
      final tocTitle = entry.title.trim();
      if (tocTitle.isNotEmpty) return tocTitle;
    }
  }
  final rawChTitle = doc.chapters[ch].title.trim();
  if (rawChTitle.isNotEmpty) return rawChTitle;
  final fb = fallbackTitle.trim();
  if (fb.isNotEmpty) return fb;
  return '第 ${ch + 1} 章';
}

/// Returns the monotonic logical TOC index for sorting highlights/bookmarks.
int logicalTocSortKey(EpubDocument doc, int chapter, int block) {
  if (doc.chapters.isEmpty || doc.toc.isEmpty) return chapter;
  final ch = chapter.clamp(0, doc.chapters.length - 1);
  final maxBlk = (doc.chapters[ch].blocks.length - 1).clamp(0, 1 << 30);
  final blk = block.clamp(0, maxBlk);
  final idx = activeTocIndex(
    doc: doc,
    currentChapter: ch,
    currentBlock: blk,
  );
  if (idx >= 0 && idx < doc.toc.length && doc.toc[idx].chapter <= ch) {
    return idx;
  }
  return -1;
}

bool _isWsChar(int code) =>
    code == 0x20 ||
    code == 0x09 ||
    code == 0x0A ||
    code == 0x0D ||
    code == 0xA0 ||
    code == 0x200B;

String _normalizeWs(String input) {
  final out = StringBuffer();
  var inWs = false;
  for (var i = 0; i < input.length; i++) {
    final code = input.codeUnitAt(i);
    if (_isWsChar(code)) {
      if (out.isNotEmpty && !inWs) {
        inWs = true;
      }
    } else {
      if (inWs) {
        out.writeCharCode(0x20);
        inWs = false;
      }
      out.writeCharCode(code);
    }
  }
  return out.toString();
}

String _extractChapterText(
  List<EpubBlock> blocks,
  int startBlock,
  int startOffset,
  int endBlock,
  int endOffset,
) {
  if (blocks.isEmpty ||
      startBlock < 0 ||
      endBlock < startBlock ||
      endBlock >= blocks.length) {
    return '';
  }
  if (startBlock == endBlock) {
    final text = blocks[startBlock].text;
    if (startOffset < 0 || endOffset > text.length || startOffset >= endOffset) {
      return '';
    }
    return text.substring(startOffset, endOffset);
  }
  final buf = StringBuffer();
  for (var bi = startBlock; bi <= endBlock; bi++) {
    final block = blocks[bi];
    if (block.type == EpubBlockType.image) continue;
    final text = block.text;
    if (bi == startBlock) {
      final s = startOffset.clamp(0, text.length);
      buf.write(text.substring(s));
    } else if (bi == endBlock) {
      if (buf.isNotEmpty) buf.write(' ');
      final e = endOffset.clamp(0, text.length);
      buf.write(text.substring(0, e));
    } else {
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(text);
    }
  }
  return buf.toString();
}

class _NormalizedChapterStream {
  _NormalizedChapterStream(this.text, this.blockIndices, this.charOffsets);

  final String text;
  final List<int> blockIndices;
  final List<int> charOffsets;
}

_NormalizedChapterStream _buildNormalizedChapterStream(List<EpubBlock> blocks) {
  final buf = StringBuffer();
  final blockIndices = <int>[];
  final charOffsets = <int>[];
  var pendingSpaceBlock = -1;
  var pendingSpaceOffset = 0;

  void appendSpace(int blockIdx, int offset) {
    if (buf.isEmpty || pendingSpaceBlock >= 0) return;
    pendingSpaceBlock = blockIdx;
    pendingSpaceOffset = offset;
  }

  for (var bi = 0; bi < blocks.length; bi++) {
    final block = blocks[bi];
    if (block.type == EpubBlockType.image) continue;
    final raw = block.text;
    if (raw.isEmpty) continue;
    if (buf.isNotEmpty) {
      appendSpace(bi, 0);
    }
    for (var ci = 0; ci < raw.length; ci++) {
      final code = raw.codeUnitAt(ci);
      if (_isWsChar(code)) {
        appendSpace(bi, ci);
        continue;
      }
      if (pendingSpaceBlock >= 0) {
        buf.writeCharCode(0x20);
        blockIndices.add(pendingSpaceBlock);
        charOffsets.add(pendingSpaceOffset);
        pendingSpaceBlock = -1;
      }
      buf.writeCharCode(code);
      blockIndices.add(bi);
      charOffsets.add(ci);
    }
  }
  return _NormalizedChapterStream(buf.toString(), blockIndices, charOffsets);
}

/// Locates [query] inside [blocks] (supporting exact single-block matches,
/// whitespace-normalized matches across merged paragraphs, and spans across
/// split paragraphs). When multiple matches exist, chooses the one closest to
/// `(preferredBlock, preferredOffset)`.
ResolvedHighlightRange? locateTextAnchorInChapter(
  List<EpubBlock> blocks, {
  required int chapter,
  required String query,
  required int preferredBlock,
  int preferredOffset = 0,
}) {
  final trimmed = query.trim();
  if (trimmed.isEmpty || blocks.isEmpty) return null;

  int distanceScore(int blk, int off) {
    return (blk - preferredBlock).abs() * 100000 +
        (blk == preferredBlock ? (off - preferredOffset).abs() : 0);
  }

  // Fast path: exact match inside a single block.
  ResolvedHighlightRange? bestExact;
  var bestExactScore = 1 << 30;
  for (var bi = 0; bi < blocks.length; bi++) {
    final block = blocks[bi];
    if (block.type == EpubBlockType.image) continue;
    final text = block.text;
    if (text.length < trimmed.length) continue;
    // Skip blocks too far away if we already found a match in the same block.
    if (bestExact != null && (bi - preferredBlock).abs() * 100000 > bestExactScore) {
      continue;
    }
    var cursor = 0;
    while (cursor <= text.length - trimmed.length) {
      final hit = text.indexOf(trimmed, cursor);
      if (hit < 0) break;
      final score = distanceScore(bi, hit);
      if (score < bestExactScore) {
        bestExactScore = score;
        bestExact = ResolvedHighlightRange(
          chapter: chapter,
          startBlock: bi,
          startOffset: hit,
          endBlock: bi,
          endOffset: hit + trimmed.length,
          relocated: true,
        );
      }
      cursor = hit + 1;
    }
  }
  if (bestExact != null) return bestExact;

  // Fallback: whitespace-normalized search across the chapter stream (handles
  // merged/split paragraphs and collapsed spaces/newlines).
  final needle = _normalizeWs(trimmed);
  if (needle.isEmpty) return null;
  final stream = _buildNormalizedChapterStream(blocks);
  if (stream.text.length < needle.length) return null;

  ResolvedHighlightRange? bestNorm;
  var bestNormScore = 1 << 30;
  var cursor = 0;
  while (cursor <= stream.text.length - needle.length) {
    final hit = stream.text.indexOf(needle, cursor);
    if (hit < 0) break;
    final lastIdx = hit + needle.length - 1;
    final sBlk = stream.blockIndices[hit];
    final sOff = stream.charOffsets[hit];
    final eBlk = stream.blockIndices[lastIdx];
    final eOff = (stream.charOffsets[lastIdx] + 1)
        .clamp(0, blocks[eBlk].text.length);
    final score = distanceScore(sBlk, sOff);
    if (score < bestNormScore) {
      bestNormScore = score;
      bestNorm = ResolvedHighlightRange(
        chapter: chapter,
        startBlock: sBlk,
        startOffset: sOff,
        endBlock: eBlk,
        endOffset: eOff,
        relocated: true,
      );
    }
    cursor = hit + 1;
  }
  return bestNorm;
}

/// Resolves the live range for a [highlight] inside [doc], keeping its stored
/// offsets when the text still matches and falling back to anchor search when
/// paragraphs were shifted or merged/split previously.
ResolvedHighlightRange? resolveHighlightRange(
  EpubDocument doc,
  TextHighlight highlight,
) {
  if (highlight.isUnlocated || doc.chapters.isEmpty) return null;
  final normalizedNeedle = _normalizeWs(highlight.selectedText.trim());
  if (highlight.chapter >= 0 && highlight.chapter < doc.chapters.length) {
    final blocks = doc.chapters[highlight.chapter].blocks;
    final currentText = _extractChapterText(
      blocks,
      highlight.startBlock,
      highlight.startOffset,
      highlight.endBlock,
      highlight.endOffset,
    );
    if (normalizedNeedle.isEmpty ||
        _normalizeWs(currentText.trim()) == normalizedNeedle) {
      if (highlight.startBlock >= 0 &&
          highlight.endBlock >= highlight.startBlock &&
          highlight.endBlock < blocks.length) {
        final maxStart = blocks[highlight.startBlock].text.length;
        final maxEnd = blocks[highlight.endBlock].text.length;
        return ResolvedHighlightRange(
          chapter: highlight.chapter,
          startBlock: highlight.startBlock,
          startOffset: highlight.startOffset.clamp(0, maxStart),
          endBlock: highlight.endBlock,
          endOffset: highlight.endOffset.clamp(0, maxEnd),
        );
      }
    }

    final inChapter = locateTextAnchorInChapter(
      blocks,
      chapter: highlight.chapter,
      query: highlight.selectedText,
      preferredBlock: highlight.startBlock.clamp(
        0,
        math.max(0, blocks.length - 1),
      ),
      preferredOffset: highlight.startOffset,
    );
    if (inChapter != null) return inChapter;
  }

  // Cross-chapter fallback only for sufficiently long quotes to avoid false hits.
  if (normalizedNeedle.length >= 16) {
    final chOrder = <int>[
      if (highlight.chapter - 1 >= 0) highlight.chapter - 1,
      if (highlight.chapter + 1 < doc.chapters.length) highlight.chapter + 1,
      for (var c = 0; c < doc.chapters.length; c++)
        if ((c - highlight.chapter).abs() > 1) c,
    ];
    for (final ch in chOrder) {
      final hit = locateTextAnchorInChapter(
        doc.chapters[ch].blocks,
        chapter: ch,
        query: highlight.selectedText,
        preferredBlock: 0,
      );
      if (hit != null) return hit;
    }
  }
  return null;
}

/// Resolves the live location for a [bookmark] inside [doc], falling back to
/// excerpt matching when paragraphs shifted.
ResolvedBookmarkLocation resolveBookmarkLocation(
  EpubDocument doc,
  ReaderBookmark bookmark,
) {
  if (doc.chapters.isEmpty) {
    return ResolvedBookmarkLocation(
      chapter: bookmark.chapter,
      block: bookmark.block,
      offset: bookmark.offset,
    );
  }
  final ch = bookmark.chapter.clamp(0, doc.chapters.length - 1);
  final blocks = doc.chapters[ch].blocks;
  if (blocks.isEmpty) {
    return ResolvedBookmarkLocation(chapter: ch, block: 0, offset: 0);
  }
  final clampedBlk = bookmark.block.clamp(0, blocks.length - 1);
  final clampedOff = bookmark.offset.clamp(0, blocks[clampedBlk].text.length);
  final excerpt = bookmark.excerpt.trim();
  if (excerpt.isEmpty) {
    return ResolvedBookmarkLocation(
      chapter: ch,
      block: clampedBlk,
      offset: clampedOff,
    );
  }
  final normExcerpt = _normalizeWs(excerpt);
  final normBlock = _normalizeWs(blocks[clampedBlk].text);
  if (normExcerpt.isNotEmpty && normBlock.contains(normExcerpt)) {
    return ResolvedBookmarkLocation(
      chapter: ch,
      block: clampedBlk,
      offset: clampedOff,
    );
  }
  final probe = normExcerpt.length > 80
      ? normExcerpt.substring(0, 80).trim()
      : normExcerpt;
  final inChapter = locateTextAnchorInChapter(
    blocks,
    chapter: ch,
    query: probe,
    preferredBlock: clampedBlk,
    preferredOffset: clampedOff,
  );
  if (inChapter != null) {
    return ResolvedBookmarkLocation(
      chapter: ch,
      block: inChapter.startBlock,
      offset: inChapter.startOffset,
      relocated: true,
    );
  }
  return ResolvedBookmarkLocation(
    chapter: ch,
    block: clampedBlk,
    offset: clampedOff,
  );
}

int _estimateMappedBlock(
  Map<int, int> blockMap,
  int oldBlock,
  int oldLen,
  int newLen,
) {
  final exact = blockMap[oldBlock];
  if (exact != null) return exact;
  if (newLen <= 0) return 0;
  var bestBeforeOld = -1;
  var bestBeforeNew = -1;
  for (final entry in blockMap.entries) {
    if (entry.key < oldBlock && entry.key > bestBeforeOld) {
      bestBeforeOld = entry.key;
      bestBeforeNew = entry.value;
    }
  }
  if (bestBeforeNew >= 0) {
    return (bestBeforeNew + 1).clamp(0, newLen - 1);
  }
  if (oldLen <= 1) return 0;
  return ((oldBlock * (newLen - 1)) / (oldLen - 1)).round().clamp(0, newLen - 1);
}

/// Computes DB anchor updates for [highlights] and [bookmarks] when chapters
/// change from [oldDoc] to [newDoc] (manual merge/split/edit or repair toggle).
({
  List<HighlightAnchorUpdate> highlightUpdates,
  List<BookmarkAnchorUpdate> bookmarkUpdates,
}) computeAnnotationRemapUpdates({
  required EpubDocument oldDoc,
  required EpubDocument newDoc,
  required List<TextHighlight> highlights,
  required List<ReaderBookmark> bookmarks,
}) {
  if (highlights.isEmpty && bookmarks.isEmpty) {
    return (
      highlightUpdates: const <HighlightAnchorUpdate>[],
      bookmarkUpdates: const <BookmarkAnchorUpdate>[],
    );
  }

  final blockMapsByChapter = <int, Map<int, int>>{};
  final commonChapters = math.min(oldDoc.chapters.length, newDoc.chapters.length);
  for (var ch = 0; ch < commonChapters; ch++) {
    final oldBlocks = oldDoc.chapters[ch].blocks;
    final newBlocks = newDoc.chapters[ch].blocks;
    var equal = oldBlocks.length == newBlocks.length;
    if (equal) {
      for (var i = 0; i < oldBlocks.length; i++) {
        if (oldBlocks[i].type != newBlocks[i].type ||
            oldBlocks[i].text != newBlocks[i].text) {
          equal = false;
          break;
        }
      }
    }
    if (!equal) {
      blockMapsByChapter[ch] = remapChapterBlockIndices(oldBlocks, newBlocks);
    }
  }
  if (blockMapsByChapter.isEmpty) {
    return (
      highlightUpdates: const <HighlightAnchorUpdate>[],
      bookmarkUpdates: const <BookmarkAnchorUpdate>[],
    );
  }

  final highlightUpdates = <HighlightAnchorUpdate>[];
  for (final h in highlights) {
    final blockMap = blockMapsByChapter[h.chapter];
    if (blockMap == null) continue;
    final oldBlocks = oldDoc.chapters[h.chapter].blocks;
    final newBlocks = newDoc.chapters[h.chapter].blocks;
    if (newBlocks.isEmpty) continue;

    final mappedStart = blockMap[h.startBlock];
    final mappedEnd = blockMap[h.endBlock];
    final sameSpan = mappedStart != null &&
        mappedEnd != null &&
        mappedEnd >= mappedStart &&
        (mappedEnd - mappedStart == h.endBlock - h.startBlock);

    int nextStartBlock;
    int nextStartOffset;
    int nextEndBlock;
    int nextEndOffset;
    if (sameSpan) {
      nextStartBlock = mappedStart;
      nextEndBlock = mappedEnd;
      nextStartOffset = h.startOffset.clamp(0, newBlocks[nextStartBlock].text.length);
      nextEndOffset = h.endOffset.clamp(0, newBlocks[nextEndBlock].text.length);
    } else {
      final preferred = _estimateMappedBlock(
        blockMap,
        h.startBlock,
        oldBlocks.length,
        newBlocks.length,
      );
      final hit = locateTextAnchorInChapter(
        newBlocks,
        chapter: h.chapter,
        query: h.selectedText,
        preferredBlock: preferred,
        preferredOffset: h.startOffset,
      );
      if (hit == null) continue;
      nextStartBlock = hit.startBlock;
      nextStartOffset = hit.startOffset;
      nextEndBlock = hit.endBlock;
      nextEndOffset = hit.endOffset;
    }

    final nextTitle = resolveLogicalChapterTitleForLocation(
      newDoc,
      h.chapter,
      nextStartBlock,
      fallbackTitle: h.chapterTitle,
    );
    if (nextStartBlock != h.startBlock ||
        nextStartOffset != h.startOffset ||
        nextEndBlock != h.endBlock ||
        nextEndOffset != h.endOffset ||
        nextTitle != h.chapterTitle) {
      highlightUpdates.add(
        HighlightAnchorUpdate(
          id: h.id,
          chapter: h.chapter,
          startBlock: nextStartBlock,
          startOffset: nextStartOffset,
          endBlock: nextEndBlock,
          endOffset: nextEndOffset,
          chapterTitle: nextTitle,
        ),
      );
    }
  }

  final bookmarkUpdates = <BookmarkAnchorUpdate>[];
  for (final b in bookmarks) {
    final blockMap = blockMapsByChapter[b.chapter];
    if (blockMap == null) continue;
    final oldBlocks = oldDoc.chapters[b.chapter].blocks;
    final newBlocks = newDoc.chapters[b.chapter].blocks;
    if (newBlocks.isEmpty) continue;

    final mapped = blockMap[b.block];
    int nextBlock;
    int nextOffset;
    if (mapped != null) {
      nextBlock = mapped;
      nextOffset = b.offset.clamp(0, newBlocks[nextBlock].text.length);
    } else {
      final preferred = _estimateMappedBlock(
        blockMap,
        b.block,
        oldBlocks.length,
        newBlocks.length,
      );
      final excerpt = _normalizeWs(b.excerpt.trim());
      final probe =
          excerpt.length > 80 ? excerpt.substring(0, 80).trim() : excerpt;
      final hit = probe.isNotEmpty
          ? locateTextAnchorInChapter(
              newBlocks,
              chapter: b.chapter,
              query: probe,
              preferredBlock: preferred,
              preferredOffset: b.offset,
            )
          : null;
      if (hit != null) {
        nextBlock = hit.startBlock;
        nextOffset = hit.startOffset;
      } else {
        nextBlock = preferred;
        nextOffset = 0;
      }
    }

    final nextTitle = resolveLogicalChapterTitleForLocation(
      newDoc,
      b.chapter,
      nextBlock,
      fallbackTitle: b.chapterTitle,
    );
    if (nextBlock != b.block ||
        nextOffset != b.offset ||
        nextTitle != b.chapterTitle) {
      bookmarkUpdates.add(
        BookmarkAnchorUpdate(
          id: b.id,
          chapter: b.chapter,
          block: nextBlock,
          offset: nextOffset,
          chapterTitle: nextTitle,
        ),
      );
    }
  }

  return (
    highlightUpdates: highlightUpdates,
    bookmarkUpdates: bookmarkUpdates,
  );
}

/// Convenience helper returning `chapterTitle` resolved via [ScrollProgressIndex]
/// when callers already have it. Unused parameters are retained for readability.
String? resolveOptionalChapterHint(
  EpubDocument doc,
  ScrollProgressIndex? index,
  int chapter,
  int block,
) {
  if (doc.chapters.isEmpty) return null;
  return resolveLogicalChapterTitleForLocation(doc, chapter, block);
}

({String normalized, List<int> rawStarts, List<int> rawEnds})
    _normalizeWithIndexMap(String raw) {
  final buf = StringBuffer();
  final rawStarts = <int>[];
  final rawEnds = <int>[];
  var prevWs = true;
  var i = 0;
  while (i < raw.length) {
    final code = raw.codeUnitAt(i);
    final isWs = code == 0x20 ||
        code == 0x09 ||
        code == 0x0A ||
        code == 0x0D ||
        code == 0xA0;
    if (isWs) {
      if (!prevWs) {
        buf.writeCharCode(0x20);
        rawStarts.add(i);
        rawEnds.add(i + 1);
        prevWs = true;
      } else if (rawEnds.isNotEmpty) {
        rawEnds[rawEnds.length - 1] = i + 1;
      }
      i++;
      continue;
    }
    final mapped = switch (code) {
      0x2018 || 0x2019 => 0x27,
      0x201C || 0x201D => 0x22,
      0x2013 || 0x2014 => 0x2D,
      _ => code,
    };
    final lower = String.fromCharCode(mapped).toLowerCase();
    for (var j = 0; j < lower.length; j++) {
      buf.writeCharCode(lower.codeUnitAt(j));
      rawStarts.add(i);
      rawEnds.add(i + 1);
    }
    prevWs = false;
    i++;
  }
  var norm = buf.toString();
  if (norm.endsWith(' ') && rawStarts.isNotEmpty) {
    norm = norm.substring(0, norm.length - 1);
    rawStarts.removeLast();
    rawEnds.removeLast();
  }
  return (normalized: norm, rawStarts: rawStarts, rawEnds: rawEnds);
}

/// Maximum candidate count presented in the interactive note-import picker.
/// More matches than this are automatically saved as unlocated.
const int importedNotePickerMaxCandidates = 5;

class ImportedHighlightMatch {
  const ImportedHighlightMatch({
    required this.chapter,
    required this.startBlock,
    required this.startOffset,
    required this.endBlock,
    required this.endOffset,
    required this.chapterTitle,
    required this.snippet,
    required this.snippetMatchStart,
    required this.snippetMatchEnd,
  });

  final int chapter;
  final int startBlock;
  final int startOffset;
  final int endBlock;
  final int endOffset;
  final String chapterTitle;
  final String snippet;
  final int snippetMatchStart;
  final int snippetMatchEnd;
}

({String snippet, int matchStart, int matchEnd}) _buildImportedMatchSnippet(
  String text,
  int start,
  int end,
) {
  const radius = 24;
  final s = start.clamp(0, text.length);
  final e = end.clamp(s, text.length);
  final left = (s - radius).clamp(0, text.length);
  final right = (e + radius).clamp(0, text.length);
  final hasLeftEllipsis = left > 0;
  final hasRightEllipsis = right < text.length;
  final body = text.substring(left, right);
  final prefix = hasLeftEllipsis ? '…' : '';
  final suffix = hasRightEllipsis ? '…' : '';
  final snippet = '$prefix$body$suffix';
  final matchStart = prefix.length + (s - left);
  final matchEnd = matchStart + (e - s);
  return (snippet: snippet, matchStart: matchStart, matchEnd: matchEnd);
}

/// Finds up to [maxResults] candidate highlight locations in [doc] for
/// [selectedText], using exact match -> normalized single-block fallback ->
/// normalized same-chapter multi-block fallback.
({List<ImportedHighlightMatch> matches, bool truncated})
    findImportedHighlightCandidates(
  EpubDocument doc,
  String selectedText, {
  int maxResults = 10,
}) {
  final needle = selectedText.trim();
  if (needle.isEmpty || doc.chapters.isEmpty || maxResults <= 0) {
    return (matches: const <ImportedHighlightMatch>[], truncated: false);
  }

  final exact = searchEpubDocument(
    doc: doc,
    query: needle,
    maxResults: maxResults,
  );
  if (exact.matches.isNotEmpty) {
    final matches = <ImportedHighlightMatch>[
      for (final m in exact.matches)
        ImportedHighlightMatch(
          chapter: m.chapter,
          startBlock: m.block,
          startOffset: m.start,
          endBlock: m.block,
          endOffset: m.end,
          chapterTitle: m.chapterTitle.trim().isNotEmpty
              ? m.chapterTitle.trim()
              : resolveLogicalChapterTitleForLocation(doc, m.chapter, m.block),
          snippet: m.snippet,
          snippetMatchStart: m.snippetMatchStart,
          snippetMatchEnd: m.snippetMatchEnd,
        ),
    ];
    return (matches: matches, truncated: exact.truncated);
  }

  final normNeedle = normalizeNoteMatchText(needle);
  if (normNeedle.isEmpty) {
    return (matches: const <ImportedHighlightMatch>[], truncated: false);
  }

  final matches = <ImportedHighlightMatch>[];
  var truncated = false;

  for (var chIdx = 0; chIdx < doc.chapters.length && !truncated; chIdx++) {
    final chapter = doc.chapters[chIdx];
    for (var blkIdx = 0;
        blkIdx < chapter.blocks.length && !truncated;
        blkIdx++) {
      final block = chapter.blocks[blkIdx];
      if (block.type == EpubBlockType.image || block.text.isEmpty) continue;
      final indexed = _normalizeWithIndexMap(block.text);
      if (indexed.normalized.length < normNeedle.length) continue;
      var cursor = 0;
      while (cursor <= indexed.normalized.length - normNeedle.length) {
        final hit = indexed.normalized.indexOf(normNeedle, cursor);
        if (hit < 0) break;
        if (matches.length >= maxResults) {
          truncated = true;
          break;
        }
        final hitEndIdx = hit + normNeedle.length - 1;
        final startOff = indexed.rawStarts[hit];
        final endOff = indexed.rawEnds[hitEndIdx];
        final title = resolveLogicalChapterTitleForLocation(doc, chIdx, blkIdx);
        final excerpt = _buildImportedMatchSnippet(
          block.text,
          startOff,
          endOff,
        );
        matches.add(
          ImportedHighlightMatch(
            chapter: chIdx,
            startBlock: blkIdx,
            startOffset: startOff,
            endBlock: blkIdx,
            endOffset: endOff,
            chapterTitle: title,
            snippet: excerpt.snippet,
            snippetMatchStart: excerpt.matchStart,
            snippetMatchEnd: excerpt.matchEnd,
          ),
        );
        cursor = hit + normNeedle.length;
      }
    }
  }

  if (matches.isNotEmpty) {
    return (matches: matches, truncated: truncated);
  }

  // Multi-line / cross-paragraph fallback (segments joined by `\n`).
  if (needle.contains('\n')) {
    final segments = needle
        .split('\n')
        .map(normalizeNoteMatchText)
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (segments.length >= 2) {
      for (var chIdx = 0; chIdx < doc.chapters.length && !truncated; chIdx++) {
        final chapter = doc.chapters[chIdx];
        final nonEmpty = <({
          int blockIdx,
          String rawText,
          ({String normalized, List<int> rawStarts, List<int> rawEnds}) indexed,
        })>[];
        for (var blkIdx = 0; blkIdx < chapter.blocks.length; blkIdx++) {
          final block = chapter.blocks[blkIdx];
          if (block.type == EpubBlockType.image) continue;
          final indexed = _normalizeWithIndexMap(block.text);
          if (indexed.normalized.isEmpty) continue;
          nonEmpty.add((
            blockIdx: blkIdx,
            rawText: block.text,
            indexed: indexed,
          ));
        }

        for (var i = 0; i + segments.length <= nonEmpty.length; i++) {
          final firstBlk = nonEmpty[i];
          if (!firstBlk.indexed.normalized.endsWith(segments.first)) continue;
          var middleOk = true;
          for (var k = 1; k < segments.length - 1; k++) {
            if (nonEmpty[i + k].indexed.normalized != segments[k]) {
              middleOk = false;
              break;
            }
          }
          if (!middleOk) continue;
          final lastBlk = nonEmpty[i + segments.length - 1];
          if (!lastBlk.indexed.normalized.startsWith(segments.last)) continue;

          if (matches.length >= maxResults) {
            truncated = true;
            break;
          }

          final startNormIdx =
              firstBlk.indexed.normalized.length - segments.first.length;
          final startOff = firstBlk.indexed.rawStarts[startNormIdx];
          final endOff = lastBlk.indexed.rawEnds[segments.last.length - 1];
          final title = resolveLogicalChapterTitleForLocation(
            doc,
            chIdx,
            firstBlk.blockIdx,
          );
          final joinedParts = <String>[
            firstBlk.rawText.substring(startOff),
            for (var k = 1; k < segments.length - 1; k++) nonEmpty[i + k].rawText,
            lastBlk.rawText.substring(0, endOff),
          ];
          final joined = joinedParts.join(' / ');
          final snippet = joined.length <= 96
              ? joined
              : '${joined.substring(0, 96)}…';
          matches.add(
            ImportedHighlightMatch(
              chapter: chIdx,
              startBlock: firstBlk.blockIdx,
              startOffset: startOff,
              endBlock: lastBlk.blockIdx,
              endOffset: endOff,
              chapterTitle: title,
              snippet: snippet,
              snippetMatchStart: 0,
              snippetMatchEnd: snippet.length,
            ),
          );
        }
      }
    }
  }

  return (matches: matches, truncated: truncated);
}

({
  int chapter,
  int startBlock,
  int startOffset,
  int endBlock,
  int endOffset,
  String chapterTitle,
  int matchCount,
})? locateImportedHighlightInDocument(EpubDocument doc, String selectedText) {
  final found = findImportedHighlightCandidates(doc, selectedText);
  if (found.matches.isEmpty) return null;
  final first = found.matches.first;
  return (
    chapter: first.chapter,
    startBlock: first.startBlock,
    startOffset: first.startOffset,
    endBlock: first.endBlock,
    endOffset: first.endOffset,
    chapterTitle: first.chapterTitle,
    matchCount: found.matches.length,
  );
}
