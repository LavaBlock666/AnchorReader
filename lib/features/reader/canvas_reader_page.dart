import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/epub_parser_service.dart';
import '../../data/services/translation_service.dart';
import '../../domain/reader/epub_document.dart';

/// Custom, Flutter-rendered reader.
///
/// Chapters are parsed once into paragraphs and drawn by Flutter, so scrolling
/// and pagination are fully under our control. Position is stored as
/// canvas:chapter:paragraph.
class CanvasReaderPage extends StatefulWidget {
  const CanvasReaderPage({
    super.key,
    required this.book,
    required this.repository,
    required this.translationService,
    required this.initialFontSize,
  });

  final ShelfBook book;
  final BookRepository repository;
  final TranslationService translationService;
  final double initialFontSize;

  @override
  State<CanvasReaderPage> createState() => _CanvasReaderPageState();
}

class _CanvasReaderPageState extends State<CanvasReaderPage> {
  final _parser = const EpubParserService();
  final _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};
  final _translations = <String, String>{};
  final _busy = <String>{};

  EpubDocument? _doc;
  String? _error;
  late double _fontSize;
  String _chapterTitle = '';
  int _lastSaveMs = 0;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.initialFontSize;
    _scroll.addListener(_onScroll);
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await _parser.parseFile(File(widget.book.filePath));
      if (!mounted) return;
      setState(() => _doc = doc);
      final progress = await widget.repository.getProgressCfi(widget.book.id);
      final locator = EpubLocator.parse(progress);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _jumpTo(locator ?? const EpubLocator(chapter: 0, paragraph: 0));
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  void _jumpTo(EpubLocator locator) {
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
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy.remove(key));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('翻译失败：$error')),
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
    setState(() => _fontSize = value);
    await widget.repository.setFontSize(value);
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
              : _buildContent(doc, theme),
    );
  }

  Widget _buildContent(EpubDocument doc, ThemeData theme) {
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
        final locator = EpubLocator(
          chapter: chapter.index,
          paragraph: item.paragraph,
        );
        final key = _keys.putIfAbsent(locator.encode(), GlobalKey.new);
        final text = chapter.paragraphs[item.paragraph];
        final translation = _translations[locator.encode()];
        final busy = _busy.contains(locator.encode());
        return Padding(
          key: key,
          padding: const EdgeInsets.symmetric(vertical: 7),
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
              if (translation != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    border: Border(
                      left: BorderSide(
                        width: 3,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  child: Text(
                    translation,
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
                  ),
                ),
              if (busy)
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
            ],
          ),
        );
      },
    );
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
