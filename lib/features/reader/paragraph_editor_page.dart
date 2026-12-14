import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../core/widgets/app_toast.dart';
import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_edit_overlay_store.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/epub_patch_exporter.dart';
import '../../domain/reader/book_edit_overlay.dart';
import '../../domain/reader/editor_chapters.dart';
import '../../domain/reader/epub_document.dart';
import '../../domain/reader/paragraph_repair.dart';
import '../../domain/reader/toc_helper.dart';

enum ParagraphEditActionKind {
  savedOverlay,
  overwrittenBook,
  restoredOriginal,
}

class ParagraphEditOutcome {
  const ParagraphEditOutcome._({
    required this.kind,
    this.overlay,
  });

  factory ParagraphEditOutcome.savedOverlay(BookEditOverlay overlay) =>
      ParagraphEditOutcome._(
        kind: ParagraphEditActionKind.savedOverlay,
        overlay: overlay,
      );

  factory ParagraphEditOutcome.overwrittenBook() =>
      const ParagraphEditOutcome._(
        kind: ParagraphEditActionKind.overwrittenBook,
      );

  factory ParagraphEditOutcome.restoredOriginal() =>
      const ParagraphEditOutcome._(
        kind: ParagraphEditActionKind.restoredOriginal,
      );

  final ParagraphEditActionKind kind;
  final BookEditOverlay? overlay;
}

class ParagraphEditorPage extends StatefulWidget {
  const ParagraphEditorPage({
    super.key,
    required this.book,
    required this.rawDoc,
    required this.workingDoc,
    required this.initialChapterIndex,
    required this.initialBlockIndex,
    required this.hasExistingOverlay,
    required this.bookRepository,
    required this.overlayStore,
  });

  final ShelfBook book;
  final EpubDocument rawDoc;
  final EpubDocument workingDoc;
  final int initialChapterIndex;
  final int initialBlockIndex;
  final bool hasExistingOverlay;
  final BookRepository bookRepository;
  final BookEditOverlayStore overlayStore;

  @override
  State<ParagraphEditorPage> createState() => _ParagraphEditorPageState();
}

class _ParagraphEditorPageState extends State<ParagraphEditorPage> {
  static const int _maxHistory = 50;

  late List<List<EpubBlock>> _chapters;
  late final List<EditorChapterSlice> _rawSlices;
  late List<EditorChapterSlice> _slices;
  late final int _initialSliceIndex;
  late int _currentSliceIndex;
  int? _selectedLocalBlock;
  bool _dirty = false;
  bool _busy = false;
  final List<
      ({List<List<EpubBlock>> chapters, int sliceIndex, int? selected})>
      _undoStack = [];
  final List<
      ({List<List<EpubBlock>> chapters, int sliceIndex, int? selected})>
      _redoStack = [];
  final ItemScrollController _scrollController = ItemScrollController();

  @override
  void initState() {
    super.initState();
    _chapters = [
      for (final ch in widget.workingDoc.chapters)
        List<EpubBlock>.of(ch.blocks),
    ];
    _rawSlices = buildEditorChapterSlices(widget.rawDoc);
    _slices = buildEditorChapterSlices(_buildWorkingDoc());
    _initialSliceIndex = _slices.isEmpty
        ? 0
        : findEditorSliceIndex(
            _slices,
            widget.initialChapterIndex,
            widget.initialBlockIndex,
          );
    _currentSliceIndex = _initialSliceIndex;
    if (_slices.isNotEmpty) {
      final slice = _currentSlice;
      final initLocal = localIndexInSlice(
        slice,
        widget.initialChapterIndex,
        widget.initialBlockIndex,
      );
      final entries = _currentEntries;
      if (initLocal >= 0 && initLocal < entries.length) {
        _selectedLocalBlock =
            entries[initLocal].block.type == EpubBlockType.paragraph
                ? initLocal
                : null;
      }
    }
  }

  EpubDocument _buildWorkingDoc() {
    return EpubDocument(
      title: widget.workingDoc.title,
      author: widget.workingDoc.author,
      chapters: [
        for (var i = 0; i < _chapters.length; i++)
          EpubChapter(
            index: i,
            href: widget.workingDoc.chapters[i].href,
            title: widget.workingDoc.chapters[i].title,
            blocks: _chapters[i],
          ),
      ],
      toc: widget.workingDoc.toc,
      aliases: widget.workingDoc.aliases,
    );
  }

  void _rebuildSlices() {
    _slices = buildEditorChapterSlices(_buildWorkingDoc());
    if (_slices.isEmpty) {
      _currentSliceIndex = 0;
    } else {
      _currentSliceIndex = _currentSliceIndex.clamp(0, _slices.length - 1);
    }
  }

  EditorChapterSlice get _currentSlice => _slices[_currentSliceIndex];

  List<({int physicalChapter, int blockIndex, EpubBlock block})>
      get _currentEntries {
    if (_slices.isEmpty) return const [];
    final out = <({int physicalChapter, int blockIndex, EpubBlock block})>[];
    for (final seg in _currentSlice.segments) {
      final blocks = _chapters[seg.physicalChapter];
      final end = seg.endBlock.clamp(0, blocks.length);
      for (var i = seg.startBlock; i < end; i++) {
        out.add((physicalChapter: seg.physicalChapter, blockIndex: i, block: blocks[i]));
      }
    }
    return out;
  }

  List<EpubBlock> _sliceBlocks(
    EditorChapterSlice slice,
    List<List<EpubBlock>> chapters,
  ) {
    final out = <EpubBlock>[];
    for (final seg in slice.segments) {
      if (seg.physicalChapter < 0 || seg.physicalChapter >= chapters.length) {
        continue;
      }
      final chBlocks = chapters[seg.physicalChapter];
      final end = seg.endBlock.clamp(0, chBlocks.length);
      if (seg.startBlock < end) {
        out.addAll(chBlocks.sublist(seg.startBlock, end));
      }
    }
    return out;
  }

  bool _isSliceModified(int sliceIdx) {
    if (sliceIdx < 0 || sliceIdx >= _slices.length) return false;
    if (_slices.length != _rawSlices.length) {
      final slice = _slices[sliceIdx];
      final modifiedPhysical = _computeModifiedChapters();
      return slice.segments.any(
        (seg) => modifiedPhysical.containsKey(seg.physicalChapter),
      );
    }
    final curBlocks = _sliceBlocks(_slices[sliceIdx], _chapters);
    final rawBlocks = _sliceBlocks(
      _rawSlices[sliceIdx],
      [for (final ch in widget.rawDoc.chapters) ch.blocks],
    );
    return !_blocksEqual(curBlocks, rawBlocks);
  }

  List<List<EpubBlock>> _snapshotChapters() => [
        for (final list in _chapters) List<EpubBlock>.of(list),
      ];

  void _pushUndo() {
    _undoStack.add((
      chapters: _snapshotChapters(),
      sliceIndex: _currentSliceIndex,
      selected: _selectedLocalBlock,
    ));
    if (_undoStack.length > _maxHistory) {
      _undoStack.removeAt(0);
    }
    _redoStack.clear();
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    _redoStack.add((
      chapters: _snapshotChapters(),
      sliceIndex: _currentSliceIndex,
      selected: _selectedLocalBlock,
    ));
    final prev = _undoStack.removeLast();
    setState(() {
      _chapters = prev.chapters;
      _currentSliceIndex = prev.sliceIndex;
      _rebuildSlices();
      _selectedLocalBlock = prev.selected;
      _dirty = _computeModifiedChapters().isNotEmpty;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    _undoStack.add((
      chapters: _snapshotChapters(),
      sliceIndex: _currentSliceIndex,
      selected: _selectedLocalBlock,
    ));
    final next = _redoStack.removeLast();
    setState(() {
      _chapters = next.chapters;
      _currentSliceIndex = next.sliceIndex;
      _rebuildSlices();
      _selectedLocalBlock = next.selected;
      _dirty = _computeModifiedChapters().isNotEmpty;
    });
  }

  bool _blocksEqual(List<EpubBlock> a, List<EpubBlock> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].type != b[i].type ||
          a[i].text != b[i].text ||
          a[i].anchor != b[i].anchor ||
          a[i].anchors.length != b[i].anchors.length ||
          a[i].inlines.length != b[i].inlines.length) {
        return false;
      }
      for (var k = 0; k < a[i].inlines.length; k++) {
        final ia = a[i].inlines[k];
        final ib = b[i].inlines[k];
        if (ia.text != ib.text ||
            ia.bold != ib.bold ||
            ia.italic != ib.italic ||
            ia.underline != ib.underline ||
            ia.href != ib.href) {
          return false;
        }
      }
    }
    return true;
  }

  Map<int, List<EpubBlock>> _computeModifiedChapters() {
    final out = <int, List<EpubBlock>>{};
    for (var i = 0;
        i < _chapters.length && i < widget.rawDoc.chapters.length;
        i++) {
      if (!_blocksEqual(_chapters[i], widget.rawDoc.chapters[i].blocks)) {
        out[i] = List<EpubBlock>.unmodifiable(_chapters[i]);
      }
    }
    return out;
  }

  int get _changedChapterCount {
    if (_slices.length == _rawSlices.length && _slices.isNotEmpty) {
      var count = 0;
      for (var i = 0; i < _slices.length; i++) {
        if (_isSliceModified(i)) count++;
      }
      return count;
    }
    return _computeModifiedChapters().length;
  }

  void _mergeUp(int localIndex) {
    final entries = _currentEntries;
    if (localIndex <= 0 || localIndex >= entries.length) return;
    final prev = entries[localIndex - 1];
    final cur = entries[localIndex];
    if (prev.physicalChapter != cur.physicalChapter ||
        prev.blockIndex + 1 != cur.blockIndex ||
        prev.block.type != EpubBlockType.paragraph ||
        cur.block.type != EpubBlockType.paragraph) {
      return;
    }
    _pushUndo();
    final updated = List<EpubBlock>.of(_chapters[cur.physicalChapter]);
    updated[prev.blockIndex] = mergeTwoParagraphBlocks(
      updated[prev.blockIndex],
      updated[cur.blockIndex],
    );
    updated.removeAt(cur.blockIndex);
    setState(() {
      _chapters[cur.physicalChapter] = updated;
      _rebuildSlices();
      _selectedLocalBlock = localIndex - 1;
      _dirty = _computeModifiedChapters().isNotEmpty;
    });
  }

  void _mergeDown(int localIndex) {
    final entries = _currentEntries;
    if (localIndex < 0 || localIndex + 1 >= entries.length) return;
    final cur = entries[localIndex];
    final next = entries[localIndex + 1];
    if (cur.physicalChapter != next.physicalChapter ||
        cur.blockIndex + 1 != next.blockIndex ||
        cur.block.type != EpubBlockType.paragraph ||
        next.block.type != EpubBlockType.paragraph) {
      return;
    }
    _pushUndo();
    final updated = List<EpubBlock>.of(_chapters[cur.physicalChapter]);
    updated[cur.blockIndex] = mergeTwoParagraphBlocks(
      updated[cur.blockIndex],
      updated[next.blockIndex],
    );
    updated.removeAt(next.blockIndex);
    setState(() {
      _chapters[cur.physicalChapter] = updated;
      _rebuildSlices();
      _selectedLocalBlock = localIndex;
      _dirty = _computeModifiedChapters().isNotEmpty;
    });
  }

  void _applySplit(int localIndex, int splitOffset) {
    final entries = _currentEntries;
    if (localIndex < 0 || localIndex >= entries.length) return;
    final cur = entries[localIndex];
    final split = splitParagraphBlock(cur.block, splitOffset);
    if (split.first.text.isEmpty || split.second.text.isEmpty) return;
    _pushUndo();
    final updated = List<EpubBlock>.of(_chapters[cur.physicalChapter]);
    updated[cur.blockIndex] = split.first;
    updated.insert(cur.blockIndex + 1, split.second);
    setState(() {
      _chapters[cur.physicalChapter] = updated;
      _rebuildSlices();
      _selectedLocalBlock = localIndex;
      _dirty = _computeModifiedChapters().isNotEmpty;
    });
  }

  Future<void> _showSplitSheet(int localIndex) async {
    final entries = _currentEntries;
    if (localIndex < 0 || localIndex >= entries.length) return;
    final block = entries[localIndex].block;
    final recommended = findRecommendedSplitOffsets(block.text);
    final controller = TextEditingController(text: block.text);
    controller.selection = TextSelection.collapsed(
      offset: recommended.isNotEmpty
          ? recommended.first
          : (block.text.length ~/ 2),
    );
    try {
      final offset = await showModalBottomSheet<int>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) {
          final theme = Theme.of(sheetContext);
          return StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              final cursor = controller.selection.baseOffset
                  .clamp(1, (block.text.length - 1).clamp(1, 1 << 20));
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  20,
                  4,
                  20,
                  MediaQuery.viewInsetsOf(sheetContext).bottom + 20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '拆分段落',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (recommended.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        '推荐句子断点（点击即拆分）',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 160),
                        child: SingleChildScrollView(
                          child: Column(
                            children: [
                              for (final pos in recommended)
                                Card(
                                  margin: const EdgeInsets.only(bottom: 6),
                                  child: ListTile(
                                    dense: true,
                                    title: Text(
                                      '…${block.text.substring((pos - 28).clamp(0, pos), pos)}  |  ${block.text.substring(pos, (pos + 28).clamp(pos, block.text.length))}…',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: const Icon(
                                      Icons.call_split,
                                      size: 18,
                                    ),
                                    onTap: () => Navigator.of(sheetContext).pop(pos),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Text(
                      '手动点选光标位置（当前第 $cursor 字）',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: controller,
                      readOnly: true,
                      showCursor: true,
                      maxLines: 4,
                      minLines: 2,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      onTap: () {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (sheetContext.mounted) {
                            setSheetState(() {});
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: block.text.length > 1
                          ? () => Navigator.of(sheetContext).pop(
                                controller.selection.baseOffset.clamp(
                                  1,
                                  block.text.length - 1,
                                ),
                              )
                          : null,
                      icon: const Icon(Icons.call_split),
                      label: const Text('按当前光标位置拆分'),
                    ),
                  ],
                ),
              );
            },
          );
        },
      );
      if (!mounted || offset == null) return;
      _applySplit(localIndex, offset);
    } finally {
      controller.dispose();
    }
  }

  Future<void> _showEditDialog(int localIndex) async {
    final entries = _currentEntries;
    if (localIndex < 0 || localIndex >= entries.length) return;
    final cur = entries[localIndex];
    final block = cur.block;
    final controller = TextEditingController(text: block.text);
    try {
      final result = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('编辑段落文本'),
          content: TextField(
            controller: controller,
            maxLines: 8,
            minLines: 3,
            autofocus: true,
            decoration: const InputDecoration(border: OutlineInputBorder()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text),
              child: const Text('确定'),
            ),
          ],
        ),
      );
      if (!mounted || result == null) return;
      final trimmed = result.trim();
      if (trimmed.isEmpty || trimmed == block.text) return;
      _pushUndo();
      final updated = List<EpubBlock>.of(_chapters[cur.physicalChapter]);
      updated[cur.blockIndex] = editParagraphBlockText(block, trimmed);
      setState(() {
        _chapters[cur.physicalChapter] = updated;
        _rebuildSlices();
        _selectedLocalBlock = localIndex;
        _dirty = _computeModifiedChapters().isNotEmpty;
      });
    } finally {
      controller.dispose();
    }
  }

  Future<void> _runAutoRepair() async {
    final scope = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('智能修复断段'),
        content: const Text('仅自动合并句中非终结断行与未闭合引号续接，避开居中、场景空行与目录锚点。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('chapter'),
            child: const Text('仅修复当前章'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('book'),
            child: const Text('修复全书'),
          ),
        ],
      ),
    );
    if (!mounted || scope == null) return;

    if (scope == 'chapter') {
      if (_slices.isEmpty) return;
      final workingDoc = _buildWorkingDoc();
      final protectedByChapter = <int, Set<int>>{};
      for (final entry in workingDoc.toc) {
        if (entry.chapter < 0 || entry.chapter >= workingDoc.chapters.length) {
          continue;
        }
        final localIdx = resolveTocBlockIndex(
          workingDoc.chapters[entry.chapter],
          entry.anchor,
        );
        (protectedByChapter[entry.chapter] ??= <int>{}).add(localIdx);
      }

      var mergedTotal = 0;
      final updatedByPhysical = <int, List<EpubBlock>>{};
      // Process segments in reverse block order per physical chapter so splices don't shift earlier offsets.
      final segmentsDesc = List<EditorChapterSegment>.of(_currentSlice.segments)
        ..sort((a, b) => b.startBlock.compareTo(a.startBlock));
      for (final seg in segmentsDesc) {
        final full =
            updatedByPhysical[seg.physicalChapter] ??
            List<EpubBlock>.of(_chapters[seg.physicalChapter]);
        final end = seg.endBlock.clamp(0, full.length);
        if (seg.startBlock >= end) continue;
        final sub = full.sublist(seg.startBlock, end);
        final baseline = EpubParagraphRepairPass.baselineMarginForBlocks(
          _chapters[seg.physicalChapter],
        );
        final rawProtected = protectedByChapter[seg.physicalChapter] ?? const <int>{};
        final segProtected = <int>{
          for (final p in rawProtected)
            if (p >= seg.startBlock && p < end) p - seg.startBlock,
        };
        final res = EpubParagraphRepairPass.repairChapterBlocks(
          sub,
          protectedLocalBlocks: segProtected,
          baselineMarginEm: baseline,
        );
        if (res.mergedCount > 0) {
          mergedTotal += res.mergedCount;
          full.replaceRange(seg.startBlock, end, res.blocks);
          updatedByPhysical[seg.physicalChapter] = full;
        }
      }
      if (mergedTotal == 0) {
        showAppToast(context, '当前章未检测到明显断段');
        return;
      }
      _pushUndo();
      setState(() {
        for (final entry in updatedByPhysical.entries) {
          _chapters[entry.key] = entry.value;
        }
        _rebuildSlices();
        _selectedLocalBlock = null;
        _dirty = _computeModifiedChapters().isNotEmpty;
      });
      showAppToast(context, '当前章已合并 $mergedTotal 处断段');
      return;
    }

    final res = EpubParagraphRepairPass.repairDocument(_buildWorkingDoc());
    if (res.mergedCount == 0) {
      showAppToast(context, '全书未检测到明显断段');
      return;
    }
    _pushUndo();
    setState(() {
      _chapters = [for (final ch in res.chapters) List<EpubBlock>.of(ch.blocks)];
      _rebuildSlices();
      _selectedLocalBlock = null;
      _dirty = _computeModifiedChapters().isNotEmpty;
    });
    showAppToast(context, '全书已合并 ${res.mergedCount} 处断段');
  }

  Future<Uint8List> _buildPatchedEpubBytes(
    Map<int, List<EpubBlock>> modified,
  ) async {
    final originalBytes = await File(widget.book.filePath).readAsBytes();
    final rawDoc = widget.rawDoc;
    return Isolate.run(
      () => EpubPatchExporter.patchEpubBytes(
        originalEpubBytes: originalBytes,
        originalDoc: rawDoc,
        modifiedChapters: modified,
      ),
    );
  }

  Future<void> _showSaveExportSheet() async {
    final modified = _computeModifiedChapters();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '保存或导出修改',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  modified.isEmpty
                      ? '当前与原书一致'
                      : '已修改 $_changedChapterCount 个章节',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.layers_outlined),
                  title: const Text('仅保存书内修订（推荐）'),
                  subtitle: const Text('不改动 EPUB 原文件，可随时一键恢复原书'),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    if (modified.isEmpty) {
                      await widget.overlayStore.delete(widget.book.id);
                      if (mounted) {
                        Navigator.of(context).pop(
                          ParagraphEditOutcome.restoredOriginal(),
                        );
                      }
                      return;
                    }
                    final overlay = BookEditOverlay(
                      bookId: widget.book.id,
                      updatedAt: DateTime.now().toUtc(),
                      chapterBlocks: modified,
                    );
                    setState(() => _busy = true);
                    await widget.overlayStore.save(overlay);
                    if (!mounted) return;
                    Navigator.of(context).pop(
                      ParagraphEditOutcome.savedOverlay(overlay),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.save_as_outlined),
                  title: const Text('应用并覆盖书架副本'),
                  subtitle: const Text('重写已改章节 XHTML 到应用内 EPUB，其他章节原样保留'),
                  enabled: modified.isNotEmpty,
                  onTap: modified.isEmpty
                      ? null
                      : () async {
                          Navigator.of(sheetContext).pop();
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (dCtx) => AlertDialog(
                              title: const Text('覆盖应用内 EPUB 副本'),
                              content: Text(
                                '将重写 $_changedChapterCount 个章节对应的 EPUB 副本并更新校验值。\n'
                                '未修改章节、样式与图片保持不变；已修改章节内书签/高亮建议重新核对位置。确认继续？',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.of(dCtx).pop(false),
                                  child: const Text('取消'),
                                ),
                                FilledButton(
                                  onPressed: () =>
                                      Navigator.of(dCtx).pop(true),
                                  child: const Text('确认覆盖'),
                                ),
                              ],
                            ),
                          );
                          if (!mounted || confirmed != true) return;
                          setState(() => _busy = true);
                          try {
                            final bytes = await _buildPatchedEpubBytes(modified);
                            await widget.bookRepository.overwriteBookFile(
                              widget.book.id,
                              bytes,
                            );
                            await widget.overlayStore.delete(widget.book.id);
                            if (!mounted) return;
                            Navigator.of(context).pop(
                              ParagraphEditOutcome.overwrittenBook(),
                            );
                          } catch (error) {
                            if (!mounted) return;
                            setState(() => _busy = false);
                            showAppToast(context, '覆盖失败：$error');
                          }
                        },
                ),
                ListTile(
                  leading: const Icon(Icons.file_upload_outlined),
                  title: const Text('导出为新 EPUB 文件'),
                  subtitle: const Text('生成合规 EPUB 另存到外部目录'),
                  enabled: modified.isNotEmpty,
                  onTap: modified.isEmpty
                      ? null
                      : () async {
                          Navigator.of(sheetContext).pop();
                          setState(() => _busy = true);
                          try {
                            final bytes = await _buildPatchedEpubBytes(modified);
                            final safeTitle = widget.book.title
                                .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
                                .trim();
                            final uri = await FilePicker.saveFile(
                              dialogTitle: '导出修改后的 EPUB',
                              fileName:
                                  '${safeTitle.isEmpty ? 'book' : safeTitle}_edited.epub',
                              bytes: bytes,
                              mimeType: 'application/epub+zip',
                            );
                            if (!mounted) return;
                            setState(() => _busy = false);
                            if (uri != null) {
                              showAppToast(context, '已导出新 EPUB 文件');
                            }
                          } catch (error) {
                            if (!mounted) return;
                            setState(() => _busy = false);
                            showAppToast(context, '导出失败：$error');
                          }
                        },
                ),
                if (widget.hasExistingOverlay || _dirty)
                  ListTile(
                    leading: Icon(
                      Icons.restore,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      '恢复原书排版',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                    subtitle: const Text('清除书内修订并还原未修改的原书段落'),
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (dCtx) => AlertDialog(
                          title: const Text('恢复原书排版'),
                          content: const Text('确认清除本书的段落修订并恢复原始排版吗？'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(dCtx).pop(false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.of(dCtx).pop(true),
                              child: const Text('恢复'),
                            ),
                          ],
                        ),
                      );
                      if (!mounted || confirmed != true) return;
                      await widget.overlayStore.delete(widget.book.id);
                      if (!mounted) return;
                      Navigator.of(context).pop(
                        ParagraphEditOutcome.restoredOriginal(),
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<bool> _confirmDiscardIfNeeded() async {
    if (!_dirty) return true;
    final discard = await showDialog<bool>(
      context: context,
      builder: (dCtx) => AlertDialog(
        title: const Text('放弃未保存的修改？'),
        content: const Text('当前还有未保存的段落编辑，确定直接退出吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dCtx).pop(false),
            child: const Text('继续编辑'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dCtx).pop(true),
            child: const Text('放弃退出'),
          ),
        ],
      ),
    );
    return discard == true;
  }

  String _blockTypeLabel(EpubBlockType type) => switch (type) {
        EpubBlockType.heading => '标题',
        EpubBlockType.image => '图片',
        EpubBlockType.quote => '引用',
        EpubBlockType.listItem => '列表',
        EpubBlockType.pre => '代码',
        EpubBlockType.tableRow => '表格',
        EpubBlockType.paragraph => '正文',
      };

  Future<void> _showChapterPicker() async {
    if (_slices.length <= 1) return;
    final picked = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.65;
        return SafeArea(
          child: SizedBox(
            height: maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Text(
                    '选择章节（共 ${_slices.length} 章）',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: _slices.length,
                    itemBuilder: (context, idx) {
                      final slice = _slices[idx];
                      final isCurrent = idx == _currentSliceIndex;
                      final isModified = _isSliceModified(idx);
                      return ListTile(
                        dense: true,
                        selected: isCurrent,
                        leading: Text(
                          '${idx + 1}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: isCurrent
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                            fontWeight: isCurrent ? FontWeight.w700 : null,
                          ),
                        ),
                        title: Text(
                          slice.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: isCurrent ? FontWeight.w600 : null,
                          ),
                        ),
                        trailing: isModified
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '已改',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color:
                                        theme.colorScheme.onPrimaryContainer,
                                  ),
                                ),
                              )
                            : null,
                        onTap: () => Navigator.of(sheetContext).pop(idx),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || picked == null || picked == _currentSliceIndex) return;
    setState(() {
      _currentSliceIndex = picked;
      _selectedLocalBlock = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chapterTitle = _slices.isEmpty ? '章节' : _currentSlice.title;
    final entries = _currentEntries;
    final initialScrollIdx = _initialSliceIndex == _currentSliceIndex &&
            _slices.isNotEmpty
        ? localIndexInSlice(
            _currentSlice,
            widget.initialChapterIndex,
            widget.initialBlockIndex,
          ).clamp(0, (entries.length - 1).clamp(0, 1 << 20))
        : 0;

    return PopScope(
      canPop: !_dirty && !_busy,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _busy) return;
        if (await _confirmDiscardIfNeeded() && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('段落编辑'),
              Text(
                '$chapterTitle · 已改 $_changedChapterCount 章',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: '撤销',
              onPressed: _undoStack.isEmpty || _busy ? null : _undo,
              icon: const Icon(Icons.undo),
            ),
            IconButton(
              tooltip: '重做',
              onPressed: _redoStack.isEmpty || _busy ? null : _redo,
              icon: const Icon(Icons.redo),
            ),
            IconButton(
              tooltip: '智能修复断段',
              onPressed: _busy ? null : () => unawaited(_runAutoRepair()),
              icon: const Icon(Icons.auto_fix_high_outlined),
            ),
            IconButton(
              tooltip: '保存 / 导出',
              onPressed: _busy ? null : () => unawaited(_showSaveExportSheet()),
              icon: const Icon(Icons.save_outlined),
            ),
          ],
        ),
        body: Stack(
          children: [
            Column(
              children: [
                if (_slices.length > 1)
                  Material(
                    color: theme.colorScheme.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          TextButton.icon(
                            onPressed: _currentSliceIndex > 0 && !_busy
                                ? () => setState(() {
                                      _currentSliceIndex--;
                                      _selectedLocalBlock = null;
                                    })
                                : null,
                            icon: const Icon(Icons.chevron_left, size: 18),
                            label: const Text('上一章'),
                          ),
                          Expanded(
                            child: Center(
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap:
                                    _busy ? null : () => unawaited(_showChapterPicker()),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '第 ${_currentSliceIndex + 1} / ${_slices.length} 章',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                      const SizedBox(width: 2),
                                      const Icon(
                                        Icons.arrow_drop_down,
                                        size: 18,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed:
                                _currentSliceIndex + 1 < _slices.length && !_busy
                                    ? () => setState(() {
                                          _currentSliceIndex++;
                                          _selectedLocalBlock = null;
                                        })
                                    : null,
                            icon: const Icon(Icons.chevron_right, size: 18),
                            label: const Text('下一章'),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: ScrollablePositionedList.builder(
                    key: ValueKey(_currentSliceIndex),
                    itemScrollController: _scrollController,
                    initialScrollIndex: initialScrollIdx,
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 28),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final block = entry.block;
                      final isPara = block.type == EpubBlockType.paragraph;
                      final selected = _selectedLocalBlock == index;
                      if (!isPara) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.secondaryContainer,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  _blockTypeLabel(block.type),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color:
                                        theme.colorScheme.onSecondaryContainer,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  block.type == EpubBlockType.image
                                      ? (block.imageHref ?? '[图片]')
                                      : block.text,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                              ),
                            ],
                          ),
                        );
                      }

                      final canMergeUp = index > 0 &&
                          entries[index - 1].physicalChapter ==
                              entry.physicalChapter &&
                          entries[index - 1].blockIndex + 1 ==
                              entry.blockIndex &&
                          entries[index - 1].block.type ==
                              EpubBlockType.paragraph;
                      final canMergeDown = index + 1 < entries.length &&
                          entries[index + 1].physicalChapter ==
                              entry.physicalChapter &&
                          entry.blockIndex + 1 ==
                              entries[index + 1].blockIndex &&
                          entries[index + 1].block.type ==
                              EpubBlockType.paragraph;
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(
                            color: selected
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.4),
                            width: selected ? 1.8 : 1.0,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => setState(() {
                            _selectedLocalBlock = selected ? null : index;
                          }),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '#${index + 1}',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                        color: theme
                                            .colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        block.text,
                                        style: theme.textTheme.bodyMedium,
                                      ),
                                    ),
                                  ],
                                ),
                                if (selected) ...[
                                  const Divider(height: 16),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: canMergeUp
                                            ? () => _mergeUp(index)
                                            : null,
                                        icon: const Icon(
                                          Icons.vertical_align_top,
                                          size: 16,
                                        ),
                                        label: const Text('与上段合并'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: canMergeDown
                                            ? () => _mergeDown(index)
                                            : null,
                                        icon: const Icon(
                                          Icons.vertical_align_bottom,
                                          size: 16,
                                        ),
                                        label: const Text('与下段合并'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: block.text.length > 1
                                            ? () => unawaited(
                                                  _showSplitSheet(index),
                                                )
                                            : null,
                                        icon: const Icon(
                                          Icons.call_split,
                                          size: 16,
                                        ),
                                        label: const Text('拆分'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () =>
                                            unawaited(_showEditDialog(index)),
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 16,
                                        ),
                                        label: const Text('编辑'),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
            if (_busy)
              Container(
                color: Colors.black26,
                child: const Center(child: CircularProgressIndicator()),
              ),
          ],
        ),
      ),
    );
  }
}
