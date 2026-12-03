import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/epub_parser_service.dart';
import '../../data/services/translation_service.dart';
import '../../domain/reader/epub_document.dart';
import 'chapter_paginator.dart';

/// Self-rendered reader: chapters are parsed once into paragraphs and drawn by
/// Flutter. Supports continuous scrolling and measured paging.
class CanvasReaderPage extends StatefulWidget {
  const CanvasReaderPage({
    super.key,
    required this.book,
    required this.repository,
    required this.translationService,
    required this.initialFontSize,
    required this.initialVerticalScroll,
  });

  final ShelfBook book;
  final BookRepository repository;
  final TranslationService translationService;
  final double initialFontSize;
  final bool initialVerticalScroll;

  @override
  State<CanvasReaderPage> createState() => _CanvasReaderPageState();
}

class _CanvasReaderPageState extends State<CanvasReaderPage> {
  final _parser = const EpubParserService();
  final _paginator = const ChapterPaginator();
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};
  final _translations = <String, String>{};
  final _busy = <String>{};

  EpubDocument? _doc;
  String? _error;
  late double _fontSize;
  late bool _verticalScroll;
  String _chapterTitle = '';
  int _lastSaveMs = 0;

  int _chapterIndex = 0;
  int _pageIndex = 0;
  PageController? _pageController;
  int _controllerChapter = -1;
  List<ChapterPage> _pages = const [];
  double _pageAreaWidth = 0;
  double _pageAreaHeight = 0;
  int _pagesRevision = -1;
  bool _pagesScheduled = false;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.initialFontSize;
    _verticalScroll = widget.initialVerticalScroll;
    _scroll.addListener(_onScroll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _pageController?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await _parser.parseFile(File(widget.book.filePath));
      if (!mounted) return;
      setState(() => _doc = doc);
      final progress = await widget.repository.getProgressCfi(widget.book.id);
      final locator = EpubLocator.parse(progress);
      if (locator != null) {
        _chapterIndex = locator.chapter.clamp(0, doc.chapters.length - 1);
        _pageIndex = 0;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_verticalScroll) {
          _jumpTo(locator ?? const EpubLocator(chapter: 0, paragraph: 0));
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _jumpTo(EpubLocator locator) {
    _chapterIndex = locator.chapter.clamp(
      0,
      (_doc?.chapters.length ?? 1) - 1,
    );
    final key = _keys[locator.encode()];
    final context = key?.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 1),
      alignment: 0.02,
    );
  }

  void _onScroll() {
    if (!_verticalScroll) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastSaveMs < 1200) return;
    _lastSaveMs = now;
    unawaited(_savePosition());
  }

  Future<void> _savePosition() async {
    final locator = _topLocator();
    if (locator == null) return;
    await widget.repository.saveProgress(
      bookId: widget.book.id,
      cfi: locator.encode(),
      progress: _progress(locator),
      chapterTitle: _chapterTitle,
    );
  }

  EpubLocator? _topLocator() {
    for (final entry in _keys.entries) {
      final context = entry.value.currentContext;
      if (context == null) continue;
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top >= 60) return EpubLocator.parse(entry.key);
    }
    return null;
  }

  double _progress(EpubLocator locator) {
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return 0;
    final done = doc.chapters
        .take(locator.chapter)
        .fold<int>(0, (sum, chapter) => sum + chapter.paragraphs.length);
    final total = doc.chapters.fold<int>(
      0,
      (sum, chapter) => sum + chapter.paragraphs.length,
    );
    return total == 0 ? 0 : (done + locator.paragraph) / total;
  }

  Future<void> _toggleTranslation(EpubLocator locator, String text) async {
    final key = locator.encode();
    if (_translations.containsKey(key) || _busy.contains(key)) return;
    setState(() => _busy.add(key));
    try {
      final results = await widget.translationService.translateBlocks(
        bookId: widget.book.id,
        blocks: [text],
        cfiStart: key,
      );
      final result = results.isEmpty ? null : results.first;
      if (!mounted) return;
      setState(() {
        _busy.remove(key);
        if (result != null && result.targetText.isNotEmpty) {
          _translations[key] = result.targetText;
          _pagesRevision = -1;
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy.remove(key));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('翻译失败：${error.toString()}')),
      );
    }
  }

  Future<void> _showFontDialog() async {
    var value = _fontSize;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('字号'),
        content: StatefulBuilder(
          builder: (context, setDialogState) => Slider(
            value: value,
            min: 14,
            max: 26,
            divisions: 12,
            label: value.toStringAsFixed(0),
            onChanged: (next) => setDialogState(() => value = next),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    setState(() {
      _fontSize = value;
      _pagesRevision = -1;
    });
    await widget.repository.setFontSize(value);
  }

  Future<void> _toggleFlow() async {
    final locator = _verticalScroll
        ? _topLocator()
        : _currentPagedLocator();
    setState(() {
      _verticalScroll = !_verticalScroll;
      _pagesRevision = -1;
      if (!_verticalScroll && locator != null) {
        _chapterIndex = locator.chapter;
        _pageIndex = 0;
      }
    });
    await widget.repository.setVerticalScroll(_verticalScroll);
    if (_verticalScroll && locator != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _jumpTo(locator);
      });
    }
  }

  EpubLocator? _currentPagedLocator() {
    if (_pages.isEmpty) return null;
    final index = _pageIndex.clamp(0, _pages.length - 1);
    return EpubLocator(
      chapter: _chapterIndex,
      paragraph: _pages[index].firstParagraph,
    );
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _chapterTitle.isEmpty ? widget.book.title : _chapterTitle,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _verticalScroll ? '左右翻页' : '上下滚动',
            onPressed: _toggleFlow,
            icon: Icon(
              _verticalScroll ? Icons.menu_book : Icons.swap_vert,
            ),
          ),
          IconButton(
            tooltip: '字号',
            onPressed: _showFontDialog,
            icon: const Icon(Icons.format_size),
          ),
        ],
      ),
      body: _error != null
          ? Center(child: Text('解析失败：${_error ?? ''}'))
          : doc == null
              ? const Center(child: CircularProgressIndicator())
              : _verticalScroll
                  ? _buildScroll(doc, theme)
                  : _buildPaged(doc, theme),
      bottomNavigationBar: _verticalScroll ? null : _buildPageBar(theme),
    );
  }

  Widget _buildPageBar(ThemeData theme) {
    return SafeArea(
      top: false,
      child: Row(
        children: [
          IconButton(
            onPressed: () => _turnPage(-1),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Text(
              '第 ${_pageIndex + 1} / ${_pages.length} 页',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ),
          IconButton(
            onPressed: () => _turnPage(1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }

  void _turnPage(int delta) {
    final doc = _doc;
    if (doc == null || _pages.isEmpty) return;
    final next = _pageIndex + delta;
    if (next >= 0 && next < _pages.length) {
      _pageController?.animateToPage(
        next,
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
      return;
    }
    final chapter = _chapterIndex + delta;
    if (chapter < 0 || chapter >= doc.chapters.length) return;
    setState(() {
      _chapterIndex = chapter;
      _pageIndex = delta > 0 ? 0 : 99999;
      _pagesRevision = -1;
      _controllerChapter = -1;
    });
  }

  Widget _buildScroll(EpubDocument doc, ThemeData theme) {
    final items = <_Item>[];
    for (final chapter in doc.chapters) {
      items.add(_Item.header(chapter));
      for (var i = 0; i < chapter.paragraphs.length; i++) {
        items.add(_Item.paragraph(chapter, i));
      }
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 80),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final chapter = item.chapter;
        if (chapter == null) return const SizedBox.shrink();
        if (item.header) {
          _chapterTitle = chapter.title;
          return _chapterHeader(chapter, theme);
        }
        return _paragraph(
          chapter,
          item.paragraph,
          theme,
          key: true,
          margin: 7,
        );
      },
    );
  }

  Widget _chapterHeader(EpubChapter chapter, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 12),
      child: Text(
        chapter.title,
        style: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _paragraph(
    EpubChapter chapter,
    int index,
    ThemeData theme, {
    bool key = false,
    double margin = 7,
    String? overrideText,
  }) {
    final locator = EpubLocator(chapter: chapter.index, paragraph: index);
    final text = overrideText ?? chapter.paragraphs[index];
    final translation = _translations[locator.encode()];
    final busy = _busy.contains(locator.encode());
    final child = Padding(
      padding: EdgeInsets.symmetric(vertical: margin),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _toggleTranslation(locator, text),
            child: Text(
              text,
              style: theme.textTheme.bodyLarge?.copyWith(
                fontSize: _fontSize,
                height: 1.7,
              ),
            ),
          ),
          if (translation != null) _translationBox(translation, theme),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
    if (!key) return child;
    final globalKey = _keys.putIfAbsent(locator.encode(), GlobalKey.new);
    return KeyedSubtree(key: globalKey, child: child);
  }

  Widget _translationBox(String translation, ThemeData theme) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        border: Border(
          left: BorderSide(width: 3, color: theme.colorScheme.primary),
        ),
      ),
      child: Text(
        translation,
        style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
      ),
    );
  }

  Widget _buildPaged(EpubDocument doc, ThemeData theme) {
    final chapter = doc.chapters[_chapterIndex.clamp(0, doc.chapters.length - 1)];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - 40;
        final height = constraints.maxHeight - 16;
        _ensurePages(chapter, theme, width, height);
        if (_pages.isEmpty) return const SizedBox.shrink();
        _pageIndex = _pageIndex.clamp(0, _pages.length - 1);
        if (_pageController == null || _controllerChapter != _chapterIndex) {
          final controller = PageController(initialPage: _pageIndex);
          final old = _pageController;
          _pageController = controller;
          _controllerChapter = _chapterIndex;
          if (old != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
          }
        }
        _chapterTitle = chapter.title;
        return PageView.builder(
          controller: _pageController,
          itemCount: _pages.length,
          onPageChanged: (index) {
            setState(() => _pageIndex = index);
            final locator = EpubLocator(
              chapter: _chapterIndex,
              paragraph: _pages[index].firstParagraph,
            );
            unawaited(
              widget.repository.saveProgress(
                bookId: widget.book.id,
                cfi: locator.encode(),
                progress: _progress(locator),
                chapterTitle: chapter.title,
              ),
            );
          },
          itemBuilder: (context, index) {
            final page = _pages[index];
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final block in page.blocks)
                    if (block.translation)
                      Padding(
                        padding: const EdgeInsets.only(top: 4, bottom: 10),
                        child: _translationBox(block.text, theme),
                      )
                    else
                      _paragraph(
                        chapter,
                        block.paragraph,
                        theme,
                        margin: 6,
                        overrideText: block.text,
                      ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _ensurePages(
    EpubChapter chapter,
    ThemeData theme,
    double width,
    double height,
  ) {
    final revision = Object.hash(
      _chapterIndex,
      _fontSize,
      width.round(),
      height.round(),
      _translations.length,
    );
    if (revision == _pagesRevision &&
        width == _pageAreaWidth &&
        height == _pageAreaHeight) {
      return;
    }
    _pagesRevision = revision;
    _pageAreaWidth = width;
    _pageAreaHeight = height;
    final textStyle = theme.textTheme.bodyLarge!.copyWith(
      fontSize: _fontSize,
      height: 1.7,
    );
    final translationStyle = theme.textTheme.bodyMedium!.copyWith(height: 1.6);
    final translations = <int, String>{};
    for (final entry in _translations.entries) {
      final locator = EpubLocator.parse(entry.key);
      if (locator != null && locator.chapter == chapter.index) {
        translations[locator.paragraph] = entry.value;
      }
    }
    final previousCount = _pages.length;
    _pages = _paginator.paginate(
      paragraphs: chapter.paragraphs,
      translations: translations,
      textStyle: textStyle,
      translationStyle: translationStyle,
      width: width,
      height: height,
      paragraphGap: 12,
      translationGap: 10,
    );
    if (_pages.length != previousCount && !_pagesScheduled) {
      _pagesScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pagesScheduled = false;
        if (mounted) setState(() {});
      });
    }
  }
}

class _Item {
  const _Item._({this.chapter, this.paragraph = 0, this.header = false});

  factory _Item.header(EpubChapter chapter) =>
      _Item._(chapter: chapter, header: true);
  factory _Item.paragraph(EpubChapter chapter, int index) =>
      _Item._(chapter: chapter, paragraph: index);

  final EpubChapter? chapter;
  final int paragraph;
  final bool header;
}
