import 'epub_document.dart';
import 'toc_helper.dart';

/// 编辑器章节视图在一个底层 EPUB 文件章节内的连续块区间 `[startBlock, endBlock)`。
class EditorChapterSegment {
  const EditorChapterSegment({
    required this.physicalChapter,
    required this.startBlock,
    required this.endBlock,
  });

  final int physicalChapter;
  final int startBlock;
  final int endBlock;

  int get length => endBlock - startBlock;
}

/// 段落编辑器中的单个章节切片（与阅读器目录/章节进度同源，对单文件合章书按目录拆章展示）。
class EditorChapterSlice {
  const EditorChapterSlice({
    required this.index,
    required this.title,
    required this.segments,
  });

  final int index;
  final String title;
  final List<EditorChapterSegment> segments;

  int get blockCount => segments.fold<int>(0, (sum, seg) => sum + seg.length);

  ({int physicalChapter, int blockIndex})? resolveLocalIndex(int localIndex) {
    if (localIndex < 0) return null;
    var cursor = localIndex;
    for (final seg in segments) {
      if (cursor < seg.length) {
        return (
          physicalChapter: seg.physicalChapter,
          blockIndex: seg.startBlock + cursor,
        );
      }
      cursor -= seg.length;
    }
    return null;
  }

  bool containsPosition(int physicalChapter, int blockIndex) {
    for (final seg in segments) {
      if (seg.physicalChapter == physicalChapter &&
          blockIndex >= seg.startBlock &&
          blockIndex < seg.endBlock) {
        return true;
      }
    }
    return false;
  }

  int? localIndexOf(int physicalChapter, int blockIndex) {
    var offset = 0;
    for (final seg in segments) {
      if (seg.physicalChapter == physicalChapter &&
          blockIndex >= seg.startBlock &&
          blockIndex < seg.endBlock) {
        return offset + (blockIndex - seg.startBlock);
      }
      offset += seg.length;
    }
    return null;
  }
}

/// 根据 [doc] 的目录节点与物理章节结构构建编辑器章节切片列表。
///
/// 当一本书把多个章节放在同一个 XHTML 文件中（如有 >= 2 个不重合目录入口）时，
/// 按目录起始块切分为独立章节；否则退回到每个非空文件章一段。
List<EditorChapterSlice> buildEditorChapterSlices(EpubDocument doc) {
  if (doc.chapters.isEmpty) return const <EditorChapterSlice>[];

  final starts = <int>[0];
  var total = 0;
  for (final ch in doc.chapters) {
    total += ch.blocks.length;
    starts.add(total);
  }
  if (total == 0) {
    final firstTitle = doc.chapters.first.title.trim();
    return <EditorChapterSlice>[
      EditorChapterSlice(
        index: 0,
        title: firstTitle.isEmpty ? '第 1 章' : firstTitle,
        segments: const <EditorChapterSegment>[],
      ),
    ];
  }

  final tocTitles = <int, String>{};
  for (final entry in doc.toc) {
    if (entry.chapter < 0 || entry.chapter >= doc.chapters.length) continue;
    final chapter = doc.chapters[entry.chapter];
    if (chapter.blocks.isEmpty) continue;
    final localBlk = resolveTocBlockIndex(chapter, entry.anchor);
    final globalBlk =
        (starts[entry.chapter] + localBlk).clamp(0, total - 1);
    final candidateTitle = entry.title.trim().isNotEmpty
        ? entry.title.trim()
        : chapter.title.trim();
    final existing = tocTitles[globalBlk];
    if (existing == null || existing.isEmpty) {
      tocTitles[globalBlk] = candidateTitle;
    }
  }

  late final List<int> sortedBounds;
  late final Map<int, String> boundTitles;

  if (tocTitles.length >= 2) {
    sortedBounds = tocTitles.keys.toList()..sort();
    boundTitles = Map<int, String>.of(tocTitles);
    if (sortedBounds.first > 0) {
      sortedBounds.insert(0, 0);
      final firstTitle = doc.chapters.first.title.trim();
      boundTitles[0] = firstTitle.isEmpty ? '前言' : firstTitle;
    }
  } else {
    sortedBounds = <int>[];
    boundTitles = <int, String>{};
    for (var ch = 0; ch < doc.chapters.length; ch++) {
      if (doc.chapters[ch].blocks.isEmpty) continue;
      final start = starts[ch];
      if (!boundTitles.containsKey(start)) {
        sortedBounds.add(start);
        final rawTitle = doc.chapters[ch].title.trim();
        boundTitles[start] =
            rawTitle.isEmpty ? '第 ${sortedBounds.length} 章' : rawTitle;
      }
    }
  }

  final slices = <EditorChapterSlice>[];
  for (var i = 0; i < sortedBounds.length; i++) {
    final gStart = sortedBounds[i];
    final gEnd = i + 1 < sortedBounds.length ? sortedBounds[i + 1] : total;
    if (gEnd <= gStart) continue;

    final segments = <EditorChapterSegment>[];
    for (var ch = 0; ch < doc.chapters.length; ch++) {
      final chStart = starts[ch];
      final chEnd = starts[ch + 1];
      if (chEnd <= gStart) continue;
      if (chStart >= gEnd) break;
      final segStart = (gStart - chStart).clamp(0, doc.chapters[ch].blocks.length);
      final segEnd = (gEnd - chStart).clamp(0, doc.chapters[ch].blocks.length);
      if (segEnd > segStart) {
        segments.add(
          EditorChapterSegment(
            physicalChapter: ch,
            startBlock: segStart,
            endBlock: segEnd,
          ),
        );
      }
    }
    if (segments.isEmpty) continue;
    final title = (boundTitles[gStart] ?? '').trim();
    slices.add(
      EditorChapterSlice(
        index: slices.length,
        title: title.isEmpty ? '第 ${slices.length + 1} 章' : title,
        segments: List<EditorChapterSegment>.unmodifiable(segments),
      ),
    );
  }
  return List<EditorChapterSlice>.unmodifiable(slices);
}

int findEditorSliceIndex(
  List<EditorChapterSlice> slices,
  int physicalChapter,
  int blockIndex,
) {
  for (var i = 0; i < slices.length; i++) {
    if (slices[i].containsPosition(physicalChapter, blockIndex)) {
      return i;
    }
  }
  for (var i = 0; i < slices.length; i++) {
    for (final seg in slices[i].segments) {
      if (seg.physicalChapter >= physicalChapter) {
        return i;
      }
    }
  }
  return 0;
}

int localIndexInSlice(
  EditorChapterSlice slice,
  int physicalChapter,
  int blockIndex,
) {
  return slice.localIndexOf(physicalChapter, blockIndex) ?? 0;
}
