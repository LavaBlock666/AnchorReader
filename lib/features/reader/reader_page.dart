import 'dart:async';

import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/translation_service.dart';
import '../../domain/translation/page_text_splitter.dart';
import '../glossary/glossary_page.dart';
import '../translation/translation_sheet.dart';

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.book,
    required this.repository,
    required this.translationService,
  });

  final ShelfBook book;
  final BookRepository repository;
  final TranslationService translationService;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final EpubController _controller = EpubController();

  String? _currentCfi;
  String? _currentChapterTitle;
  double _progress = 0;
  double _fontSize = BookRepository.defaultFontSize;
  bool _loaded = false;
  bool _showControls = true;
  String _title = '';
  String _author = '';
  Timer? _saveTimer;

  @override
  void initState() {
    super.initState();
    _currentCfi = widget.book.cfi;
    _currentChapterTitle = widget.book.chapterTitle;
    _progress = widget.book.progress;
    _title = widget.book.title;
    _author = widget.book.author;
    unawaited(_loadFontSize());
  }

  Future<void> _loadFontSize() async {
    try {
      final size = await widget.repository.getFontSize();
      if (!mounted) return;
      setState(() => _fontSize = size);
      if (_loaded) {
        await _controller.setFontSize(fontSize: size);
      }
    } catch (_) {
      // Keep the default font size if the setting cannot be read.
    }
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    unawaited(_saveProgress());
    super.dispose();
  }

  void _queueSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 350), () {
      unawaited(_saveProgress());
    });
  }

  Future<void> _saveProgress() async {
    final cfi = _currentCfi;
    if (cfi == null || cfi.isEmpty) return;
    try {
      await widget.repository.saveProgress(
        bookId: widget.book.id,
        cfi: cfi,
        cfiEnd: null,
        progress: _progress,
        chapterTitle: _currentChapterTitle,
      );
    } catch (_) {
      // Reading must not be interrupted by a transient persistence failure.
    }
  }

  Future<void> _applyFontSize(double value) async {
    final next = value.clamp(
      BookRepository.minFontSize,
      BookRepository.maxFontSize,
    ).toDouble();
    if (next == _fontSize) return;

    // Capture before reflow: setFontSize can emit a relocated event with the
    // reflowed page start, which would move the anchor backwards.
    final anchorCfi = _currentCfi;
    setState(() => _fontSize = next);
    await _controller.setFontSize(fontSize: next);
    if (anchorCfi != null && anchorCfi.isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (mounted) _controller.display(cfi: anchorCfi);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      _currentCfi = anchorCfi;
      await widget.repository.saveProgress(
        bookId: widget.book.id,
        cfi: anchorCfi,
        progress: _progress,
      );
    }
    await widget.repository.setFontSize(next);
  }

  void _showFontDialog() {
    var temp = _fontSize;
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('阅读字号'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${temp.round()} pt'),
              Slider(
                value: temp,
                min: BookRepository.minFontSize,
                max: BookRepository.maxFontSize,
                divisions: 16,
                label: '${temp.round()}',
                onChanged: (value) => setDialogState(() => temp = value),
                onChangeEnd: (value) => unawaited(_applyFontSize(value)),
              ),
              const Text('字号变化后会用当前 CFI 重新定位。'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openTranslation() async {
    if (!_loaded) return;
    try {
      final page = await _controller.extractCurrentPageText();
      final raw = page.text?.trim() ?? '';
      final blocks = const PageTextSplitter().split(raw);
      if (blocks.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前页没有可翻译的正文块。')),
        );
        return;
      }
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => TranslationSheet(
          book: widget.book,
          service: widget.translationService,
          blocks: blocks,
          cfiStart: page.cfiRange,
          cfiEnd: null,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('提取当前页失败：$error')),
      );
    }
  }

  void _openGlossary() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GlossaryPage(
          bookId: widget.book.id,
          bookTitle: widget.book.title,
          collectionId: widget.book.collectionId,
          collectionName: widget.book.collectionName,
        ),
      ),
    );
  }

  void _showCfiDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('CFI'),
        content: SelectableText(
          _currentCfi ?? widget.book.cfi ?? '尚未获得 CFI',
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis),
            if (_author.trim().isNotEmpty)
              Text(
                _author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '翻译当前页',
            onPressed: _loaded ? _openTranslation : null,
            icon: const Icon(Icons.translate_rounded),
          ),
          IconButton(
            tooltip: '术语库',
            onPressed: _openGlossary,
            icon: const Icon(Icons.account_tree_rounded),
          ),
          IconButton(
            tooltip: '字号',
            onPressed: _loaded ? _showFontDialog : null,
            icon: const Icon(Icons.format_size_rounded),
          ),
          IconButton(
            tooltip: 'CFI 调试信息',
            onPressed: _showCfiDialog,
            icon: const Icon(Icons.link_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                EpubViewer(
                  epubController: _controller,
                  epubSource: widget.book.source,
                  initialCfi: widget.book.cfi,
                  useLocalServer: false,
                  displaySettings: EpubDisplaySettings(
                    fontSize: _fontSize.round(),
                    flow: EpubFlow.paginated,
                    snap: true,
                    allowScriptedContent: false,
                    theme: EpubTheme.light(),
                  ),
                  onEpubLoaded: () {
                    if (!mounted) return;
                    setState(() => _loaded = true);
                  },
                  onRelocated: (location) {
                    _currentCfi = location.startCfi;
                    _currentChapterTitle = location.printedPage;
                    _progress = location.progress;
                    _queueSave();
                    if (!mounted) return;
                    setState(() {});
                  },
                  onLoadError: (error) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('打开失败：${error.message}')),
                    );
                  },
                ),
                if (!_loaded)
                  const ColoredBox(
                    color: Color(0xFFF6F0E4),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            child: _showControls
                ? _ReaderControls(
                    progress: _progress,
                    onPrev: _controller.prev,
                    onNext: _controller.next,
                    onToggle: () => setState(() => _showControls = false),
                  )
                : Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 16, bottom: 8),
                      child: IconButton.filledTonal(
                        tooltip: '显示控制栏',
                        onPressed: () => setState(() => _showControls = true),
                        icon: const Icon(Icons.keyboard_arrow_up_rounded),
                      ),
                    ),
                  ),
          ),
        ],
      ),
      backgroundColor: theme.scaffoldBackgroundColor,
    );
  }
}

class _ReaderControls extends StatelessWidget {
  const _ReaderControls({
    required this.progress,
    required this.onPrev,
    required this.onNext,
    required this.onToggle,
  });

  final double progress;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: progress.clamp(0, 1),
              minHeight: 2,
              backgroundColor:
                  Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  onPressed: onPrev,
                  tooltip: '上一页',
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        '阅读进度 ${(progress * 100).toStringAsFixed(1)}%',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        '位置已保存为 CFI',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: onNext,
                  tooltip: '下一页',
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
                IconButton(
                  onPressed: onToggle,
                  tooltip: '隐藏控制栏',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
