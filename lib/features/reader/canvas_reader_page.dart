import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/epub_parser_service.dart';
import '../../data/services/translation_service.dart';
import '../../domain/reader/epub_document.dart';
import '../../domain/reader/reader_interaction.dart';
import '../glossary/glossary_page.dart';
import 'chapter_paginator.dart';

/// Self-rendered reader. Chapters are parsed once into rich blocks (text,
/// headings, quotes, lists, images) and drawn by Flutter.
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

class _CanvasReaderPageState extends State<CanvasReaderPage>
    with WidgetsBindingObserver {
  final _parser = const EpubParserService();
  final _paginator = const ChapterPaginator();
  ScrollController _scroll = ScrollController();
  final _keys = <String, GlobalKey>{};
  final _translations = <String, String>{};
  final _busy = <String>{};
  final _pending = <String>{};
  final _recognizers = <TapGestureRecognizer>[];
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  EpubDocument? _doc;
  String? _error;
  late double _fontSize;
  late bool _verticalScroll;
  String _chapterTitle = '';
  Timer? _scrollSaveTimer;
  Timer? _saveThrottle;
  Timer? _toolbarTimer;
  ReaderGestures _gestures = ReaderGestures.defaults();
  double _toolbarHideSeconds = 3;
  double _tapZonePercent = 15;
  bool _volumePaging = true;
  bool _edgePaging = true;
  bool _edgeLeftNext = false;
  bool _crossChapterScroll = false;
  bool _chapterAdvancing = false;
  List<_ScrollSegment> _segments = <_ScrollSegment>[];
  int _restoreBlock = 0;
  bool _readyToSave = false;
  bool _interactionLoaded = false;
  bool _entryPrependDone = false;
  bool _allowEntryPrepend = true;
  final GlobalKey _listViewKey = GlobalKey();
  final Map<String, double> _chapterHeightCache = <String, double>{};
  final Map<String, double> _measuredHeights = <String, double>{};
  String _themeId = 'paper';
  String _doubleTapAction = 'translate';
  bool _showTopInfo = true;
  bool _showBottomInfo = true;
  bool _hideTranslations = false;
  bool _translationMode = false;
  bool _autoScheduled = false;
  final Set<String> _autoInFlight = <String>{};
  final Set<String> _retranslateBusy = <String>{};
  Timer? _autoRepaginateTimer;
  bool _autoRecheck = false;
  double _brightness = -1;
  bool _toolbarVisible = true;
  bool _modalOpen = false;
  Timer? _tapTimer;
  int _lastParagraphTapMs = 0;
  String? _lastParagraphKey;
  static const _brightnessChannel = MethodChannel('anchorreader/brightness');
  static const double _bottomBarHeight = 48;
  // Reserved knobs for the upcoming layout settings (margins/indents).
  // ignore: prefer_final_fields
  double _extraTopPadding = 0;
  // ignore: prefer_final_fields
  double _extraBottomPadding = 0;
  // ignore: prefer_final_fields
  double _horizontalPadding = 20;
  static const _keysChannel = MethodChannel('anchorreader/keys');
  bool _gestureActive = false;
  bool _showEntryOverlay = true;
  bool _entryFinished = false;
  bool _overlayRemoved = false;
  final DateTime _entryStartedAt = DateTime.now();
  final Set<int> _deferredPrefetch = {};
  double? _pendingScrollStart;

  int _chapterIndex = 0;
  int _pageIndex = 0;
  PageController? _pageController;
  bool _tocOpen = false;
  Map<int, List<ChapterPage>> _pageCache = {};
  Map<int, int> _chapterChars = {};
  List<int> _chapterOffsets = const [0];
  double _charsPerPage = 1200;
  double _lastScrollWidth = 320;
  final Set<int> _prefetching = {};
  int _pagingRevision = -1;
  int _totalPages = 0;
  int _currentChapterCount = 0;
  double _lastPagingWidth = 0;
  double _lastPagingHeight = 0;
  int _bookIndex = 0;
  _ReadingLocator? _pendingLocator;
  bool _keepTogether = true;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.initialFontSize;
    _verticalScroll = widget.initialVerticalScroll;
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_load());
    });
    unawaited(_loadInteraction());
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    _keysChannel.setMethodCallHandler((call) async {
      if (call.method == 'volume' && mounted && _effectiveVolumePaging) {
        final direction = call.arguments?.toString();
        _performAction(
          _gestures.actionFor(direction == 'up' ? 'volumeUp' : 'volumeDown'),
        );
      }
      return null;
    });
    _resetToolbarTimer();
    unawaited(_loadKeepTogether());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_savePosition());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    _toolbarTimer?.cancel();
    _tapTimer?.cancel();
    _autoRepaginateTimer?.cancel();
    unawaited(_restoreBrightness());
    _scrollSaveTimer?.cancel();
    _saveThrottle?.cancel();
    unawaited(_savePosition());
    _scroll.dispose();
    _pageController?.dispose();
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final doc = await _parser.parseFile(File(widget.book.filePath));
      if (!mounted) return;
      setState(() => _doc = doc);
      final progress = await widget.repository.getProgressCfi(widget.book.id);
      final locator = _ReadingLocator.parse(progress);
      if (locator != null) {
        _pendingLocator = locator;
        _restoreBlock = locator.block;
        _allowEntryPrepend = false;
        _chapterIndex = locator.chapter.clamp(0, doc.chapters.length - 1);
      } else {
        // Legacy epubcfi/canvas data: start from the first page.
        _pendingLocator = const _ReadingLocator(
          chapter: 0,
          block: 0,
          offset: 0,
        );
        _chapterIndex = 0;
      }
      _pageIndex = 0;
      if (mounted) {
        setState(() {
          _pagingRevision = -1;
          _pageController?.dispose();
          _pageController = null;
        });
      }
      if (_translationMode) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _translationMode) unawaited(_autoTranslateAhead());
        });
      }
      if (mounted && _verticalScroll && _pendingLocator != null) {
        _lastScrollWidth = MediaQuery.sizeOf(context).width - 40;
        _pendingScrollStart = _restoreScrollOffset(
          _pendingLocator!.chapter,
          _pendingLocator!.block,
          _pendingLocator!.offset,
          _pendingLocator!.pixel,
        );
        _pendingLocator = null;
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = error.toString());
        _finishEntry();
      }
    }
  }

  String _blockKey(int chapter, int index) => 'b:$chapter:$index';

  void _jumpToBlock(int chapter, int index) {
    final target = chapter.clamp(0, (_doc?.chapters.length ?? 1) - 1);
    final doc = _doc;
    if (doc != null && target < doc.chapters.length) {
      _chapterTitle = doc.chapters[target].title;
    }
    setState(() {
      _chapterIndex = target;
      _pageIndex = 0;
    });
    if (!_verticalScroll) {
      final doc = _doc;
      if (doc != null) _ensureChapter(doc, Theme.of(context), target);
      final page = _pageForBlock(target, index);
      setState(() {
        _bookIndex = page;
        _pageIndex = page - _globalIndex(target, 0);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final controller = _pageController;
        if (controller != null && controller.hasClients) {
          controller.jumpToPage(page.clamp(0, _totalPages - 1));
        }
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _settleScroll(_scrollOffsetFor(target, index));
    });
  }

  Future<void> _openHref(String href) async {
    final doc = _doc;
    if (doc == null) return;
    final chapter = doc.chapters[_chapterIndex];
    final parts = href.split('#');
    final anchor = parts.length > 1 ? parts[1] : null;
    var targetChapter = _chapterIndex;
    if (parts.first.isNotEmpty) {
      final decoded = Uri.decodeFull(parts.first.split('?').first);
      final path = _resolve(_dirName(chapter.href), decoded);
      var index = doc.chapters.indexWhere((c) => c.href == path);
      if (index < 0) {
        final name = decoded.split('/').last;
        index = doc.chapters.indexWhere(
          (c) => c.href.split('/').last == name,
        );
      }
      if (index < 0) {
        final alias = doc.aliases[path] ??
            doc.aliases[decoded] ??
            doc.aliases.entries
                .where((e) => e.key.split('/').last == decoded.split('/').last)
                .map((e) => e.value)
                .firstOrNull;
        if (alias == null) return;
        index = alias;
      }
      targetChapter = index;
    }
    var blockIndex = 0;
    if (anchor != null) {
      final blocks = doc.chapters[targetChapter].blocks;
      final found = blocks.indexWhere((b) => b.anchor == anchor);
      if (found >= 0) blockIndex = found;
    }
    _jumpToBlock(targetChapter, blockIndex);
  }

  String _dirName(String path) {
    final i = path.lastIndexOf('/');
    return i <= 0 ? '' : path.substring(0, i);
  }

  String _resolve(String base, String href) {
    final parts = <String>[
      if (base.isNotEmpty) ...base.split('/'),
    ];
    for (final part in href.split('/')) {
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (part != '.' && part.isNotEmpty) {
        parts.add(part);
      }
    }
    return parts.join('/');
  }

  void _onScroll() {
    _resetToolbarTimer();
    if (!_verticalScroll) return;
    _readyToSave = true;
    if (_crossChapterScroll && _scroll.hasClients) {
      final pos = _scroll.position;
      final doc = _doc;
      if (doc != null) {
        _ensureScrollSegments(doc);
        final nearBottom =
            pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 700;
        final nearTop = pos.pixels <= 1000;
        if (nearBottom) {
          final before = _segments.length;
          _appendSegment(doc);
          if (_segments.length != before) setState(() {});
        } else if (nearTop) {
          final previous = pos.pixels;
          if (_prependSegment(doc)) {
            final added = _segmentHeight(doc, _segments.first);
            setState(() {});
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _scroll.hasClients) {
                _scroll.jumpTo(previous + added);
              }
            });
          }
        }
      }
    }
    if (_saveThrottle != null) return;
    _saveThrottle = Timer(const Duration(milliseconds: 250), () {
      _saveThrottle = null;
      if (!mounted) return;
      if (_crossChapterScroll) {
        final locator = _captureLocator();
        if (locator.chapter != _chapterIndex) {
          setState(() => _chapterIndex = locator.chapter);
          final doc = _doc;
          if (doc != null) _trimSegments(doc);
        }
      }
      if (_translationMode) unawaited(_autoTranslateAhead());
    });
  }

  int _charOffsetForFraction(EpubBlock block, double fraction) {
    final length = block.text.length;
    if (length == 0) return 0;
    return (length * fraction.clamp(0.0, 1.0)).round().clamp(0, length);
  }

  ({int chapter, int block, int pixel, double height, double top})?
  _visibleBlockFromKeys() {
    final listBox = _listViewKey.currentContext?.findRenderObject();
    if (listBox is! RenderBox || !listBox.hasSize) return null;
    final viewportTop = listBox.localToGlobal(Offset.zero).dy;
    ({int chapter, int block, int pixel, double height, double top})? best;
    var bestTop = double.infinity;
    for (final entry in _keys.entries) {
      final parts = entry.key.split(':');
      if (parts.length != 3 || parts[0] != 'b') continue;
      final chapter = int.tryParse(parts[1]);
      final block = int.tryParse(parts[2]);
      if (chapter == null || block == null) continue;
      final box = entry.value.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      if (top <= viewportTop + 1 && bottom > viewportTop + 1) {
        final pixel = (viewportTop - top).clamp(0.0, box.size.height);
        return (
          chapter: chapter,
          block: block,
          pixel: pixel.round(),
          height: box.size.height,
          top: top,
        );
      }
      if (top > viewportTop && top < bestTop) {
        bestTop = top;
        best = (
          chapter: chapter,
          block: block,
          pixel: 0,
          height: box.size.height,
          top: top,
        );
      }
    }
    return best;
  }

  void _preserveAnchorAfterChange(
    ({int chapter, int block, int pixel, double height, double top})? anchor,
  ) {
    if (anchor == null || !_verticalScroll) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final box = _keys['b:${anchor.chapter}:${anchor.block}']
          ?.currentContext
          ?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final newTop = box.localToGlobal(Offset.zero).dy;
      final delta = newTop - anchor.top;
      if (delta.abs() < 1) return;
      final target = (_scroll.offset + delta).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  _ReadingLocator _captureLocator() {
    final doc = _doc;
    if (doc == null) {
      return const _ReadingLocator(chapter: 0, block: 0, offset: 0);
    }
    if (_verticalScroll) {
      final visible = _visibleBlockFromKeys();
      if (visible != null) {
        final chapter = doc.chapters[visible.chapter];
        if (visible.block >= 0 && visible.block < chapter.blocks.length) {
          final fraction = visible.height <= 0
              ? 0.0
              : (visible.pixel / visible.height).clamp(0.0, 1.0);
          return _ReadingLocator(
            chapter: visible.chapter,
            block: visible.block,
            offset: _charOffsetForFraction(
              chapter.blocks[visible.block],
              fraction,
            ),
            pixel: visible.pixel,
          );
        }
      }
      final current = _scroll.hasClients ? _scroll.offset : 0.0;
      var accumulated = 0.0;
      if (_crossChapterScroll) {
        _ensureScrollSegments(doc);
        for (final segment in _segments) {
          final chapter = doc.chapters[segment.chapter];
          for (var i = segment.start; i < segment.end; i++) {
            final cacheKey =
                '${segment.chapter}:$i:${_fontSize.toStringAsFixed(1)}:${_lastScrollWidth.round()}';
            final height = _chapterHeightCache.putIfAbsent(
              cacheKey,
              () => _blockHeight(
                chapter.blocks[i],
                _lastScrollWidth,
                chapter: segment.chapter,
                index: i,
              ),
            );
            if (current < accumulated + height) {
              final fraction =
                  height <= 0 ? 0.0 : (current - accumulated) / height;
              return _ReadingLocator(
                chapter: segment.chapter,
                block: i,
                offset: _charOffsetForFraction(chapter.blocks[i], fraction),
                pixel: (height * fraction).round(),
              );
            }
            accumulated += height;
          }
        }
        final last = _segments.last;
        return _ReadingLocator(
          chapter: last.chapter,
          block: last.end > last.start ? last.end - 1 : last.start,
          offset: 0,
        );
      }
      final chapter = doc.chapters[_chapterIndex.clamp(0, doc.chapters.length - 1)];
      for (var i = 0; i < chapter.blocks.length; i++) {
        final height = _blockHeight(
          chapter.blocks[i],
          _lastScrollWidth,
          chapter: chapter.index,
          index: i,
        );
        if (current < accumulated + height) {
          final fraction = height <= 0 ? 0.0 : (current - accumulated) / height;
          return _ReadingLocator(
            chapter: chapter.index,
            block: i,
            offset: _charOffsetForFraction(chapter.blocks[i], fraction),
            pixel: (height * fraction).round(),
          );
        }
        accumulated += height;
      }
      return _ReadingLocator(
        chapter: chapter.index,
        block: chapter.blocks.isEmpty ? 0 : chapter.blocks.length - 1,
        offset: 0,
      );
    }
    final pages = _pageCache[_chapterIndex] ?? const <ChapterPage>[];
    if (pages.isEmpty) {
      return _ReadingLocator(chapter: _chapterIndex, block: 0, offset: 0);
    }
    final page = pages[_pageIndex.clamp(0, pages.length - 1)];
    if (page.entries.isEmpty) {
      return _ReadingLocator(
        chapter: _chapterIndex,
        block: page.firstBlock,
        offset: 0,
      );
    }
    final entry = page.entries.first;
    return _ReadingLocator(
      chapter: _chapterIndex,
      block: entry.index,
      offset: entry.translation ? 0 : entry.startOffset,
      translation: entry.translation,
    );
  }

  double _restoreScrollOffset(
    int chapter,
    int block,
    int charOffset,
    int pixel,
  ) {
    if (pixel > 0) return pixel.toDouble();
    return _withinBlockOffsetPx(chapter, block, charOffset);
  }

  double _withinBlockOffsetPx(int chapter, int block, int charOffset) {
    final doc = _doc;
    if (doc == null || chapter < 0 || chapter >= doc.chapters.length) return 0;
    final blocks = doc.chapters[chapter].blocks;
    if (block < 0 || block >= blocks.length) return 0;
    final text = blocks[block].text;
    if (text.isEmpty || charOffset <= 0) return 0;
    final height = _blockHeight(
      blocks[block],
      _lastScrollWidth.clamp(120, 2000).toDouble(),
      chapter: chapter,
      index: block,
    );
    final fraction = (charOffset / text.length).clamp(0.0, 1.0);
    return height * fraction;
  }

  Future<void> _savePosition() async {
    if (!_readyToSave) return;
    if (_verticalScroll && !_scroll.hasClients) return;
    final locator = _captureLocator();
    await widget.repository.saveProgress(
      bookId: widget.book.id,
      cfi: locator.encode(),
      progress: _progress(
        EpubLocator(chapter: locator.chapter, paragraph: locator.block),
      ),
      chapterTitle: _chapterTitle,
    );
  }




  int _pageForOffset(int chapter, int block, int offset) {
    final pages = _pageCache[chapter] ?? const <ChapterPage>[];
    for (var i = 0; i < pages.length; i++) {
      for (final entry in pages[i].entries) {
        if (entry.translation) continue;
        if (entry.index != block) continue;
        if (offset >= entry.startOffset &&
            offset < entry.startOffset + entry.text.length) {
          return i;
        }
      }
    }
    return _localPageForBlock(chapter, block);
  }

  int _localPageForBlock(int chapter, int block) {
    final pages = _pageCache[chapter] ?? const <ChapterPage>[];
    for (var i = 0; i < pages.length; i++) {
      if (pages[i].entries.any((e) => !e.translation && e.index == block)) {
        return i;
      }
      if (pages[i].firstBlock > block) return i;
    }
    return 0;
  }



  double _progress(EpubLocator locator) {
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return 0;
    final done = doc.chapters
        .take(locator.chapter)
        .fold<int>(0, (sum, c) => sum + c.blocks.length);
    final total = doc.chapters.fold<int>(0, (sum, c) => sum + c.blocks.length);
    return total == 0 ? 0 : (done + locator.paragraph) / total;
  }



  void _scheduleParagraphTap(EpubLocator locator, String text) {
    _resetToolbarTimer();
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = locator.encode();
    if (_lastParagraphKey == key && now - _lastParagraphTapMs < 350) {
      _tapTimer?.cancel();
      _tapTimer = null;
      _lastParagraphKey = null;
      _lastParagraphTapMs = 0;
      if (_doubleTapAction == 'translate') {
        unawaited(_toggleTranslation(locator, text));
      } else {
        _performAction(ReaderAction.lookup);
      }
      return;
    }
    _lastParagraphKey = key;
    _lastParagraphTapMs = now;
    _tapTimer?.cancel();
    _tapTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      if (_doubleTapAction == 'translate') {
        _performAction(ReaderAction.lookup);
      } else {
        unawaited(_toggleTranslation(locator, text));
      }
    });
  }

  bool _isTranslatableParagraph(EpubBlock block) =>
      block.type == EpubBlockType.paragraph && !block.centered;

  void _toggleTranslationMode() {
    _resetToolbarTimer();
    final next = !_translationMode;
    setState(() => _translationMode = next);
    unawaited(widget.repository.setTranslationMode(widget.book.id, next));
    if (next) {
      unawaited(_autoTranslateAhead());
    }
  }

  int _visibleParagraphBlock() {
    final doc = _doc;
    if (doc == null) return 0;
    final chapter = doc.chapters[_chapterIndex.clamp(0, doc.chapters.length - 1)];
    final blocks = chapter.blocks;
    if (_verticalScroll) {
      return _captureLocator().block.clamp(0, blocks.length - 1);
    }
    final pages = _pageCache[_chapterIndex] ?? const <ChapterPage>[];
    if (pages.isEmpty) return 0;
    final page = pages[_pageIndex.clamp(0, pages.length - 1)];
    for (final entry in page.entries) {
      if (entry.translation) continue;
      if (_isTranslatableParagraph(entry.block)) return entry.index;
    }
    return page.firstBlock.clamp(0, blocks.length - 1);
  }

  void _scheduleAutoRepaginate() {
    if (_verticalScroll) return;
    _autoRepaginateTimer?.cancel();
    _autoRepaginateTimer = Timer(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      final current = _doc;
      if (current != null) {
        unawaited(_repaginateCurrentChapter(current, Theme.of(context)));
      }
    });
  }

  Future<void> _autoTranslateAhead() async {
    if (!_translationMode) return;
    if (_autoScheduled) {
      _autoRecheck = true;
      return;
    }
    final doc = _doc;
    if (doc == null) return;
    _autoScheduled = true;
    try {
      final chapter =
          doc.chapters[_chapterIndex.clamp(0, doc.chapters.length - 1)];
      final blocks = chapter.blocks;

      Future<void> translateOne(int index) async {
        if (!_translationMode) return;
        final key = 'canvas:${chapter.index}:$index';
        if (_translations.containsKey(key) ||
            _busy.contains(key) ||
            _retranslateBusy.contains(key) ||
            _autoInFlight.contains(key)) {
          return;
        }
        final text = blocks[index].text.trim();
        if (text.isEmpty) return;
        _autoInFlight.add(key);
        if (mounted) setState(() => _busy.add(key));
        try {
          final results = await widget.translationService.translateBlocks(
            bookId: widget.book.id,
            blocks: [text],
            cfiStart: key,
          );
          final result = results.isEmpty ? null : results.first;
          if (result != null && result.targetText.isNotEmpty && mounted) {
            final anchor = _verticalScroll ? _visibleBlockFromKeys() : null;
            setState(() => _translations[key] = result.targetText);
            _preserveAnchorAfterChange(anchor);
            _scheduleAutoRepaginate();
          }
        } catch (_) {} finally {
          _autoInFlight.remove(key);
          if (mounted) setState(() => _busy.remove(key));
        }
      }

      final start = _visibleParagraphBlock();
      final targets = <int>[];
      for (var i = start; i < blocks.length && targets.length < 12; i++) {
        if (!_isTranslatableParagraph(blocks[i])) continue;
        targets.add(i);
      }

      const concurrency = 3;
      for (var i = 0; i < targets.length; i += concurrency) {
        if (!_translationMode) break;
        final anchor = _visibleParagraphBlock();
        final chunk = targets
            .skip(i)
            .take(concurrency)
            .where((index) => (index - anchor).abs() <= 40)
            .toList();
        if (chunk.isEmpty) continue;
        await Future.wait(chunk.map(translateOne));
      }
    } finally {
      _autoScheduled = false;
      if (_autoRecheck && _translationMode) {
        _autoRecheck = false;
        unawaited(_autoTranslateAhead());
      }
    }
  }

  Future<void> _retranslate(EpubLocator locator, String text) async {
    final key = locator.encode();
    if (text.trim().isEmpty) return;
    setState(() => _retranslateBusy.add(key));
    try {
      final results = await widget.translationService.translateBlocks(
        bookId: widget.book.id,
        blocks: [text],
        cfiStart: key,
        force: true,
      );
      final result = results.isEmpty ? null : results.first;
      if (!mounted || result == null) return;
      final anchor = _verticalScroll ? _visibleBlockFromKeys() : null;
      setState(() {
        if (result.targetText.isNotEmpty) _translations[key] = result.targetText;
      });
      _preserveAnchorAfterChange(anchor);
      if (!_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          await _repaginateCurrentChapter(doc, Theme.of(context));
        }
      }
    } catch (_) {} finally {
      if (mounted) setState(() => _retranslateBusy.remove(key));
    }
  }

  Future<void> _toggleTranslation(EpubLocator locator, String text) async {
    final key = locator.encode();
    _resetToolbarTimer();
    if (_translations.containsKey(key) || _busy.contains(key)) return;
    _pending.add(key);
    Timer(const Duration(milliseconds: 220), () {
      if (mounted && _pending.contains(key)) {
        setState(() => _busy.add(key));
      }
    });
    try {
      final results = await widget.translationService.translateBlocks(
        bookId: widget.book.id,
        blocks: [text],
        cfiStart: key,
      );
      final result = results.isEmpty ? null : results.first;
      _pending.remove(key);
      if (!mounted) return;
      final anchor = _verticalScroll ? _visibleBlockFromKeys() : null;
      setState(() {
        _busy.remove(key);
        if (result != null && result.targetText.isNotEmpty) {
          _translations[key] = result.targetText;
        }
      });
      _preserveAnchorAfterChange(anchor);
      if (mounted && !_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          unawaited(_repaginateCurrentChapter(doc, Theme.of(context)));
        }
      }
    } catch (error) {
      _pending.remove(key);
      if (!mounted) return;
      setState(() => _busy.remove(key));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('翻译失败：${error.toString()}')),
      );
    }
  }



  Future<void> _toggleFlow() async {
    final locator = _captureLocator();
    _pendingLocator = locator;
    _restoreBlock = locator.block;
    _chapterIndex = locator.chapter;
    _segments = <_ScrollSegment>[];
    _entryPrependDone = false;
    _allowEntryPrepend = false;
    setState(() {
      _verticalScroll = !_verticalScroll;
      _pageIndex = 0;
      _pagingRevision = -1;
    });
    await widget.repository.setVerticalScroll(_verticalScroll);
    await widget.repository.saveProgress(
      bookId: widget.book.id,
      cfi: locator.encode(),
      progress: _progress(
        EpubLocator(chapter: locator.chapter, paragraph: locator.block),
      ),
      chapterTitle: _chapterTitle,
    );
    _syncVolumeKeys();
    if (_verticalScroll && mounted) {
      _lastScrollWidth = MediaQuery.sizeOf(context).width - 40;
      _pendingScrollStart = _restoreScrollOffset(
        locator.chapter,
        locator.block,
        locator.offset,
        locator.pixel,
      );
      setState(() {});
    }
  }



  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (!_toolbarVisible) {
          _showToolbar();
          return;
        }
        await _exitReader();
      },
      child: Stack(
        children: [
          Scaffold(
      key: _scaffoldKey,
      extendBodyBehindAppBar: true,
      extendBody: true,
      backgroundColor: _themeBackground,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: IgnorePointer(
          ignoring: !_toolbarVisible,
          child: AnimatedOpacity(
            opacity: _toolbarVisible ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: Listener(
              onPointerDown: (_) => _resetToolbarTimer(),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {},
                child: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 40,
        leading: IconButton(
          tooltip: '返回书架',
          onPressed: () => unawaited(_exitReader()),
          icon: const Icon(Icons.arrow_back),
        ),
        actions: [
          IconButton(
            tooltip: '术语库',
            onPressed: _openGlossary,
            icon: const Icon(Icons.account_tree_rounded),
          ),
          IconButton(
            tooltip: _translationMode ? '关闭翻译模式' : '翻译模式',
            onPressed: _toggleTranslationMode,
            icon: Icon(
              Icons.translate,
              color: _translationMode
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
          ),
          IconButton(
            tooltip: '阅读设置',
            onPressed: () => unawaited(_showReaderSettings()),
            icon: const Icon(Icons.tune),
          ),
        ],
            ),
              ),
            ),
          ),
        ),
      ),
      drawer: doc == null ? null : _buildToc(doc, theme),
      onDrawerChanged: (open) {
        if (!open) {
          _modalOpen = false;
          _resetToolbarTimer();
        }
        if (!open && _tocOpen) setState(() => _tocOpen = false);
      },
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: (details) {
          final dy = details.globalPosition.dy;
          final topLimit =
              MediaQuery.paddingOf(context).top + kToolbarHeight;
          final bottomLimit = MediaQuery.sizeOf(context).height -
              (_bottomBarHeight + MediaQuery.paddingOf(context).bottom);
          if (dy <= topLimit || dy >= bottomLimit) {
            _resetToolbarTimer();
            if (!_toolbarVisible) _showToolbar();
            return;
          }
          if (_toolbarVisible) {
            setState(() => _toolbarVisible = false);
            return;
          }
          _showToolbar();
        },
        child: Stack(
          children: [
            Positioned.fill(
              child: _error != null
                  ? Center(child: Text('解析失败：${_error ?? ''}'))
                  : doc == null || !_interactionLoaded
                      ? const _LoadingIndicator()
                      : _verticalScroll
                          ? _buildScroll(doc, theme)
                          : _buildPaged(doc, theme),
            ),
            if (_showTopInfo && !_verticalScroll)
              Positioned(
                top: MediaQuery.paddingOf(context).top + 12,
                left: 32,
                right: 32,
                child: IgnorePointer(
                  child: Text(
                    '${widget.book.title} · $_chapterTitle',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 13,
                      color: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ),
            if (_showBottomInfo && !_verticalScroll)
              Positioned(
                bottom: MediaQuery.paddingOf(context).bottom + 8,
                left: 32,
                right: 32,
                child: IgnorePointer(
                  child: Text(
                    _backgroundProgress(),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 13,
                      color: theme.colorScheme.onSurfaceVariant
                          .withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: IgnorePointer(
        ignoring: !_toolbarVisible,
        child: AnimatedOpacity(
          opacity: _toolbarVisible ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: Listener(
            onPointerDown: (_) => _resetToolbarTimer(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: Material(
                color: theme.appBarTheme.backgroundColor ??
                    theme.colorScheme.surface,
                child: SizedBox(
                  height: _bottomBarHeight +
                      MediaQuery.paddingOf(context).bottom,
                  child: _buildBottomBar(theme, doc),
                ),
              ),
            ),
          ),
        ),
      ),
          ),
          if (!_toolbarVisible && !_showEntryOverlay)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: MediaQuery.paddingOf(context).top + kToolbarHeight,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _showToolbar,
              ),
            ),
          if (!_showEntryOverlay && _effectiveEdgePaging) ...[
            Positioned(
              left: 0,
              top: MediaQuery.paddingOf(context).top + kToolbarHeight,
              bottom: _bottomBarHeight + MediaQuery.paddingOf(context).bottom,
              width: MediaQuery.sizeOf(context).width * _tapZonePercent / 100,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => _performAction(
                  _edgeLeftNext
                      ? ReaderAction.nextPage
                      : ReaderAction.prevPage,
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: MediaQuery.paddingOf(context).top + kToolbarHeight,
              bottom: _bottomBarHeight + MediaQuery.paddingOf(context).bottom,
              width: MediaQuery.sizeOf(context).width * _tapZonePercent / 100,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => _performAction(ReaderAction.nextPage),
              ),
            ),
          ],
          if (!_overlayRemoved)
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: _showEntryOverlay ? 1 : 0,
              duration: const Duration(milliseconds: 260),
              child: IgnorePointer(
                ignoring: !_showEntryOverlay,
                child: _EntryOverlay(title: widget.book.title),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadKeepTogether() async {
    try {
      final value = await widget.repository.getKeepTranslationTogether();
      if (mounted && value != _keepTogether) {
        setState(() {
          _keepTogether = value;
        });
      }
    } catch (_) {}
  }



  bool get _effectiveVolumePaging => !_verticalScroll && _volumePaging;

  bool get _effectiveEdgePaging => !_verticalScroll && _edgePaging;

  void _syncVolumeKeys() {
    unawaited(
      _keysChannel.invokeMethod('setVolumeEnabled', _effectiveVolumePaging),
    );
  }

  Future<void> _loadInteraction() async {
    try {
      final values = await Future.wait<Object?>([
        widget.repository.getToolbarHideSeconds(),
        widget.repository.getTapZonePercent(),
        widget.repository.getVolumePaging(),
        widget.repository.getGesturesRaw(),
        widget.repository.getThemeId(),
        widget.repository.getBrightness(),
        widget.repository.getDoubleTapAction(),
        widget.repository.getShowTopInfo(),
        widget.repository.getShowBottomInfo(),
        widget.repository.getEdgePaging(),
        widget.repository.getEdgeLeftNext(),
        widget.repository.getTranslationMode(widget.book.id),
        widget.repository.getCrossChapterScroll(),
      ]);
      if (!mounted) return;
      setState(() {
        _toolbarHideSeconds = values[0] as double;
        _tapZonePercent = values[1] as double;
        _volumePaging = values[2] as bool;
        _gestures = ReaderGestures.parse(values[3] as String?);
        _themeId = values[4] as String;
        _brightness = values[5] as double;
        _doubleTapAction = values[6] as String;
        _showTopInfo = values[7] as bool;
        _showBottomInfo = values[8] as bool;
        _edgePaging = values[9] as bool;
        _edgeLeftNext = values[10] as bool;
        _translationMode = values[11] as bool;
        _crossChapterScroll = values[12] as bool;
        _interactionLoaded = true;
      });
      if (_brightness >= 0) {
        unawaited(_setBrightness(_brightness));
      }
      _syncVolumeKeys();
      _resetToolbarTimer();
      if (_verticalScroll && _doc != null && _pendingLocator != null) {
        final locator = _pendingLocator!;
        _restoreBlock = locator.block;
        _segments = <_ScrollSegment>[];
        _pendingScrollStart =
            _scrollOffsetFor(locator.chapter, locator.block) +
            _withinBlockOffsetPx(locator.chapter, locator.block, locator.offset);
        _pendingLocator = null;
      }
      if (_translationMode) {
        unawaited(() async {
          for (var i = 0; i < 50; i++) {
            if (!mounted || !_translationMode) return;
            if (_doc != null) {
              await _autoTranslateAhead();
              return;
            }
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
        }());
      }
    } catch (_) {}
  }

  void _resetToolbarTimer() {
    _toolbarTimer?.cancel();
    if (_modalOpen) return;
    if (_toolbarHideSeconds <= 0) return;
    _toolbarTimer = Timer(
      Duration(milliseconds: (_toolbarHideSeconds * 1000).round()),
      () {
        if (mounted && _toolbarVisible) {
          setState(() => _toolbarVisible = false);
        }
      },
    );
  }

  void _showToolbar() {
    if (!_toolbarVisible) setState(() => _toolbarVisible = true);
    _resetToolbarTimer();
  }

  Future<T?> _withToolbarPinned<T>(Future<T?> Function() action) async {
    _modalOpen = true;
    _toolbarTimer?.cancel();
    if (!_toolbarVisible && mounted) setState(() => _toolbarVisible = true);
    try {
      return await action();
    } finally {
      _modalOpen = false;
      if (mounted) _resetToolbarTimer();
    }
  }

  Future<void> _exitReader() async {
    final navigator = Navigator.of(context);
    await _savePosition();
    if (mounted) navigator.pop();
  }

  Future<void> _setBrightness(double value) async {
    try {
      await _brightnessChannel.invokeMethod('set', value);
    } catch (_) {}
  }

  Future<void> _restoreBrightness() async {
    try {
      await _brightnessChannel.invokeMethod('restore');
    } catch (_) {}
  }

  bool _onKeyEvent(KeyEvent event) {
    if (!_effectiveVolumePaging || event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.audioVolumeUp) {
      _performAction(_gestures.actionFor('volumeUp'));
      return true;
    }
    if (key == LogicalKeyboardKey.audioVolumeDown) {
      _performAction(_gestures.actionFor('volumeDown'));
      return true;
    }
    return false;
  }

  void _performAction(ReaderAction action) {
    _resetToolbarTimer();
    switch (action) {
      case ReaderAction.none:
        return;
      case ReaderAction.toggleToolbar:
        if (_toolbarVisible) {
          setState(() => _toolbarVisible = false);
        } else {
          setState(() => _toolbarVisible = true);
          _resetToolbarTimer();
        }
      case ReaderAction.prevPage:
        if (_verticalScroll) return;
        if (_verticalScroll) {
          if (_scroll.hasClients) {
            _scroll.animateTo(
              (_scroll.offset - MediaQuery.sizeOf(context).height * 0.85)
                  .clamp(0.0, _scroll.position.maxScrollExtent),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            );
          }
        } else {
          _turnPage(-1);
        }
      case ReaderAction.nextPage:
        if (_verticalScroll) return;
        if (_verticalScroll) {
          if (_scroll.hasClients) {
            _scroll.animateTo(
              (_scroll.offset + MediaQuery.sizeOf(context).height * 0.85)
                  .clamp(0.0, _scroll.position.maxScrollExtent),
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
            );
          }
        } else {
          _turnPage(1);
        }
      case ReaderAction.lookup:
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('取词功能将在 P0.7 提供')),
        );
      case ReaderAction.continuousTranslate:
      case ReaderAction.translateParagraph:
        _showToolbar();
    }
  }

  Color get _themeBackground {
    final preset = readerThemePresets.firstWhere(
      (item) => item.id == _themeId,
      orElse: () => readerThemePresets.first,
    );
    return Color(preset.background);
  }

  Color get _originalColor {
    final preset = readerThemePresets.firstWhere(
      (item) => item.id == _themeId,
      orElse: () => readerThemePresets.first,
    );
    return Color(preset.original);
  }

  Color get _translationColor {
    final preset = readerThemePresets.firstWhere(
      (item) => item.id == _themeId,
      orElse: () => readerThemePresets.first,
    );
    return Color(preset.translation);
  }

  Future<void> _showReaderSettings() async {
    var toolbarSeconds = _toolbarHideSeconds;
    var zonePercent = _tapZonePercent;
    var volumePaging = _volumePaging;
    var themeId = _themeId;
    var brightness = _brightness;
    var keepTogether = _keepTogether;
    var doubleTapAction = _doubleTapAction;
    var hideTranslations = _hideTranslations;
    var showTopInfo = _showTopInfo;
    var showBottomInfo = _showBottomInfo;
    var edgePaging = _edgePaging;
    var leftNext = _edgeLeftNext;
    var crossChapter = _crossChapterScroll;
    var fontSize = _fontSize;
    await _withToolbarPinned(() => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '阅读设置',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: '返回',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
            children: [
              const SizedBox(height: 4),
              Text('主题'),
              Wrap(
                spacing: 8,
                children: [
                  for (final preset in readerThemePresets)
                    ChoiceChip(
                      label: Text(preset.name),
                      selected: themeId == preset.id,
                      onSelected: (_) async {
                        setSheetState(() => themeId = preset.id);
                        setState(() => _themeId = preset.id);
                        await widget.repository.setThemeId(preset.id);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                toolbarSeconds <= 0
                    ? '工具栏自动隐藏：禁用'
                    : '工具栏自动隐藏：${toolbarSeconds.toStringAsFixed(1)} 秒',
              ),
              Slider(
                value: toolbarSeconds,
                min: 0,
                max: 10,
                divisions: 20,
                onChanged: (value) async {
                  setSheetState(() => toolbarSeconds = value);
                  setState(() => _toolbarHideSeconds = value);
                  _resetToolbarTimer();
                  await widget.repository.setToolbarHideSeconds(value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('上下滚动'),
                value: _verticalScroll,
                onChanged: (value) async {
                  await _toggleFlow();
                  setSheetState(() {});
                },
              ),
              if (_verticalScroll)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('跨章节上下滚动'),
                  value: crossChapter,
                  onChanged: (value) async {
                    final locator = _captureLocator();
                    setSheetState(() => crossChapter = value);
                    setState(() {
                      _crossChapterScroll = value;
                      _chapterIndex = locator.chapter;
                      _segments = <_ScrollSegment>[];
                      _chapterHeightCache.clear();
                      _entryPrependDone = false;
                    });
                    await widget.repository.setCrossChapterScroll(value);
                    final target = _scrollOffsetFor(
                          locator.chapter,
                          locator.block,
                        ) +
                        _withinBlockOffsetPx(locator.chapter, locator.block, locator.offset);
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _scroll.hasClients) {
                        _scroll.jumpTo(
                          target.clamp(
                            0.0,
                            _scroll.position.maxScrollExtent,
                          ),
                        );
                      }
                    });
                  },
                ),
              if (!_verticalScroll)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('音量键翻页'),
                  value: volumePaging,
                  onChanged: (value) async {
                    setSheetState(() => volumePaging = value);
                    setState(() => _volumePaging = value);
                    await widget.repository.setVolumePaging(value);
                    _syncVolumeKeys();
                  },
                ),
              if (!_verticalScroll)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('点击边缘翻页'),
                  value: edgePaging,
                  onChanged: (value) async {
                    setSheetState(() => edgePaging = value);
                    setState(() => _edgePaging = value);
                    await widget.repository.setEdgePaging(value);
                  },
                ),
              if (!_verticalScroll && edgePaging)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('点击屏幕左侧进入下一页'),
                  value: leftNext,
                  onChanged: (value) async {
                    setSheetState(() => leftNext = value);
                    setState(() => _edgeLeftNext = value);
                    await widget.repository.setEdgeLeftNext(value);
                  },
                ),
              if (!_verticalScroll && edgePaging) ...[
                Text('左右点击区宽度：${zonePercent.round()}%'),
                Slider(
                  value: zonePercent,
                  min: 5,
                  max: 40,
                  divisions: 35,
                  onChanged: (value) async {
                    setSheetState(() => zonePercent = value);
                    setState(() => _tapZonePercent = value);
                    await widget.repository.setTapZonePercent(value);
                  },
                ),
              ],
              Text('亮度：${brightness < 0 ? '跟随系统' : (brightness * 100).round().toString()}'),
              Slider(
                value: brightness < 0 ? 0 : brightness,
                min: 0,
                max: 1,
                divisions: 20,
                onChanged: (value) async {
                  setSheetState(() => brightness = value);
                  setState(() => _brightness = value);
                  await _setBrightness(value);
                  await widget.repository.setBrightness(value);
                },
              ),
              TextButton(
                onPressed: () async {
                  setSheetState(() => brightness = -1);
                  setState(() => _brightness = -1);
                  await _restoreBrightness();
                  await widget.repository.setBrightness(-1);
                },
                child: const Text('亮度跟随系统'),
              ),
              const Divider(),
              Text('字号：${fontSize.toStringAsFixed(0)}'),
              Slider(
                value: fontSize,
                min: 14,
                max: 26,
                divisions: 12,
                onChanged: (value) {
                  setSheetState(() => fontSize = value);
                  setState(() {
                    _fontSize = value;
                    _pagingRevision = -1;
                  });
                },
                onChangeEnd: (value) async {
                  unawaited(_savePosition());
                  await widget.repository.setFontSize(value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('显示顶部信息（书名·章节）'),
                value: showTopInfo,
                onChanged: (value) async {
                  setSheetState(() => showTopInfo = value);
                  setState(() => _showTopInfo = value);
                  await widget.repository.setShowTopInfo(value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('显示底部信息（进度）'),
                value: showBottomInfo,
                onChanged: (value) async {
                  setSheetState(() => showBottomInfo = value);
                  setState(() => _showBottomInfo = value);
                  await widget.repository.setShowBottomInfo(value);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('隐藏译文'),
                value: hideTranslations,
                onChanged: (value) async {
                  setSheetState(() => hideTranslations = value);
                  setState(() {
                    _hideTranslations = value;
                  });
                  if (!_verticalScroll) {
                    final doc = _doc;
                    if (doc != null) {
                      await _repaginateCurrentChapter(doc, Theme.of(context));
                    }
                  }
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('双击翻译段落'),
                value: doubleTapAction == 'translate',
                onChanged: (value) async {
                  final action = value ? 'translate' : 'lookup';
                  setSheetState(() => doubleTapAction = action);
                  setState(() => _doubleTapAction = action);
                  await widget.repository.setDoubleTapAction(action);
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('译文与段落同页'),
                value: keepTogether,
                onChanged: (value) async {
                  setSheetState(() => keepTogether = value);
                  setState(() => _keepTogether = value);
                  await widget.repository.setKeepTranslationTogether(value);
                },
              ),
            ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    ));
  }

  Future<void> _openGlossary() async {
    await _withToolbarPinned(() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GlossaryPage(
          bookId: widget.book.id,
          bookTitle: widget.book.title,
          collectionId: widget.book.collectionId,
          collectionName: widget.book.collectionName,
        ),
      ),
    ));
  }

  Widget _buildToc(EpubDocument doc, ThemeData theme) {
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('目录', style: theme.textTheme.titleLarge),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: doc.toc.length,
                itemBuilder: (context, index) {
                  final entry = doc.toc[index];
                  return ListTile(
                    dense: true,
                    title: Text(
                      entry.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () {
                      Navigator.of(context).maybePop();
                      setState(() => _tocOpen = false);
                      var block = 0;
                      if (entry.anchor != null) {
                        final found = doc.chapters[entry.chapter].blocks
                            .indexWhere((b) => b.anchor == entry.anchor);
                        if (found >= 0) block = found;
                      }
                      _jumpToBlock(entry.chapter, block);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }



  Widget _buildBottomBar(ThemeData theme, EpubDocument? doc) {
    void placeholder(String name) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$name 将在后续版本提供')),
      );
    }

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          IconButton(
            tooltip: '目录',
            onPressed: doc == null
                ? null
                : () {
                    _modalOpen = true;
                    _toolbarTimer?.cancel();
                    _scaffoldKey.currentState?.openDrawer();
                  },
            icon: const Icon(Icons.list),
          ),
          IconButton(
            tooltip: '书签/笔记',
            onPressed: () => placeholder('书签/笔记'),
            icon: const Icon(Icons.bookmark_border),
          ),
          IconButton(
            tooltip: '快速翻页',
            onPressed: () => placeholder('快速翻页'),
            icon: const Icon(Icons.swap_vert),
          ),
          IconButton(
            tooltip: '搜索',
            onPressed: () => placeholder('搜索'),
            icon: const Icon(Icons.search),
          ),
        ],
      ),
    );
  }

  String _backgroundProgress() {
    final total = _totalPages <= 0 ? 1 : _totalPages;
    final percent = (_bookIndex + 1) / total * 100;
    final chapterPages = _currentChapterCount;
    final remaining = chapterPages == 0
        ? 0
        : (chapterPages - _pageIndex - 1).clamp(0, chapterPages);
    return '${percent.toStringAsFixed(1)}% · 本章剩余 $remaining 页';
  }






  void _turnPage(int delta) {
    _resetToolbarTimer();
    _readyToSave = true;
    final controller = _pageController;
    if (controller == null || !controller.hasClients) return;
    if (delta > 0) {
      controller.nextPage(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    } else {
      controller.previousPage(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }


  void _finishEntry() {
    if (_entryFinished) return;
    _entryFinished = true;
    final elapsed = DateTime.now().difference(_entryStartedAt).inMilliseconds;
    final wait = elapsed < 700 ? 700 - elapsed : 0;
    Future<void>.delayed(Duration(milliseconds: wait), () {
      if (!mounted) return;
      setState(() => _showEntryOverlay = false);
      Future<void>.delayed(const Duration(milliseconds: 320), () {
        if (mounted) setState(() => _overlayRemoved = true);
      });
    });
  }

  void _advanceChapter() {
    if (_chapterAdvancing) return;
    final doc = _doc;
    if (doc == null) return;
    if (_chapterIndex + 1 >= doc.chapters.length) return;
    _chapterAdvancing = true;
    setState(() {
      _chapterIndex++;
      _pageIndex = 0;
      _pagingRevision = -1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scroll.hasClients) _scroll.jumpTo(0);
      unawaited(_savePosition());
      Timer(const Duration(milliseconds: 500), () {
        _chapterAdvancing = false;
      });
    });
  }

  static const int _scrollChunk = 80;

  void _initScrollSegments(EpubDocument doc, {int? block}) {
    final anchor = _chapterIndex.clamp(0, doc.chapters.length - 1);
    final chapter = doc.chapters[anchor];
    final startBlockValue = block ?? _restoreBlock;
    final startBlock = startBlockValue.clamp(0, chapter.blocks.length);
    final endBlock =
        (startBlock + _scrollChunk).clamp(0, chapter.blocks.length);
    _segments = [_ScrollSegment(anchor, startBlock, endBlock)];
    _appendSegment(doc);
    _appendSegment(doc);
  }

  void _ensureScrollSegments(EpubDocument doc) {
    if (_segments.isEmpty) {
      _initScrollSegments(doc);
      return;
    }
    final anchor = _chapterIndex;
    final inside = _segments.any(
      (s) =>
          s.chapter == anchor &&
          s.end > (_pendingLocator?.block ?? 0),
    );
    if (!inside) _initScrollSegments(doc);
  }

  void _appendSegment(EpubDocument doc) {
    if (_segments.isEmpty) return;
    final last = _segments.last;
    final chapter = doc.chapters[last.chapter];
    if (last.end < chapter.blocks.length) {
      _segments.add(
        _ScrollSegment(
          last.chapter,
          last.end,
          (last.end + _scrollChunk).clamp(0, chapter.blocks.length),
        ),
      );
      return;
    }
    if (last.chapter + 1 >= doc.chapters.length) return;
    final next = doc.chapters[last.chapter + 1];
    _segments.add(
      _ScrollSegment(
        last.chapter + 1,
        0,
        _scrollChunk.clamp(0, next.blocks.length),
      ),
    );
  }

  bool _prependSegment(EpubDocument doc) {
    if (_segments.isEmpty) return false;
    final first = _segments.first;
    if (first.start > 0) {
      _segments.insert(
        0,
        _ScrollSegment(
          first.chapter,
          (first.start - _scrollChunk).clamp(0, first.start),
          first.start,
        ),
      );
      return true;
    }
    if (first.chapter == 0) return false;
    final prev = doc.chapters[first.chapter - 1];
    _segments.insert(
      0,
      _ScrollSegment(
        first.chapter - 1,
        (prev.blocks.length - _scrollChunk).clamp(0, prev.blocks.length),
        prev.blocks.length,
      ),
    );
    return true;
  }

  double _segmentHeight(EpubDocument doc, _ScrollSegment segment) {
    final chapter = doc.chapters[segment.chapter];
    final width = _lastScrollWidth.clamp(120, 2000).toDouble();
    var height = 0.0;
    for (var i = segment.start; i < segment.end; i++) {
      final cacheKey =
          '${segment.chapter}:$i:${_fontSize.toStringAsFixed(1)}:${width.round()}';
      final cached = _chapterHeightCache[cacheKey];
      if (cached != null) {
        height += cached;
      } else {
        final value =
            _blockHeight(chapter.blocks[i], width, chapter: segment.chapter, index: i);
        _chapterHeightCache[cacheKey] = value;
        height += value;
      }
    }
    return height;
  }

  void _trimSegments(EpubDocument doc) {
    if (_segments.isEmpty) return;
    var changed = false;
    while (_segments.length > 2 &&
        _segments.last.chapter > _chapterIndex + 3) {
      _segments.removeLast();
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  void _prependForUpwardScroll() {
    if (!_crossChapterScroll) return;
    final doc = _doc;
    if (doc == null) return;
    final previous = _scroll.hasClients ? _scroll.offset : 0.0;
    if (!_prependSegment(doc)) return;
    final added = _segmentHeight(doc, _segments.first);
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(previous + added);
      }
    });
  }

  Widget _buildFlatScroll(EpubDocument doc, ThemeData theme) {
    _ensureScrollSegments(doc);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_crossChapterScroll || !_scroll.hasClients) return;
      if (_scroll.offset > 1) return;
      if (_segments.isEmpty) return;
      final first = _segments.first;
      if (_allowEntryPrepend &&
          !_entryPrependDone &&
          (first.start > 0 || first.chapter > 0)) {
        _entryPrependDone = true;
        _prependForUpwardScroll();
      }
    });
    final starts = <int>[];
    var total = 0;
    for (final segment in _segments) {
      starts.add(total);
      total += segment.end - segment.start;
    }
    return Padding(
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + _extraTopPadding,
      ),
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is OverscrollNotification &&
              notification.overscroll < 0) {
            _prependForUpwardScroll();
          } else if (notification is ScrollStartNotification &&
              notification.metrics.pixels <= 0) {
            _prependForUpwardScroll();
          }
          return false;
        },
        child: ListView.builder(
        key: _listViewKey,
        controller: _scroll,
        physics: const _ReaderScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          _horizontalPadding,
          0,
          _horizontalPadding,
          _bottomBarHeight +
              MediaQuery.paddingOf(context).bottom +
              16 +
              _extraBottomPadding,
        ),
        itemCount: total,
        itemBuilder: (context, globalIndex) {
          var si = 0;
          while (si + 1 < starts.length && starts[si + 1] <= globalIndex) {
            si++;
          }
          final segment = _segments[si];
          final chapter = doc.chapters[segment.chapter];
          final index = segment.start + (globalIndex - starts[si]);
          final block = chapter.blocks[index];
          final key = _keys.putIfAbsent(
            _blockKey(chapter.index, index),
            GlobalKey.new,
          );
          return Padding(
            padding: EdgeInsets.only(top: si > 0 && index == segment.start ? 24 : 0),
            child: KeyedSubtree(
              key: key,
              child: _MeasureSize(
                onSize: (height) {
                  _measuredHeights[
                      '${chapter.index}:$index:${_fontSize.toStringAsFixed(1)}:${_lastScrollWidth.round()}'] = height;
                },
                child: _blockView(chapter, block, index, theme),
              ),
            ),
          );
        },
      ),
      ),
    );
  }

  Widget _buildScroll(EpubDocument doc, ThemeData theme) {
    if (_pendingLocator != null) {
      final locator = _pendingLocator!;
      _restoreBlock = locator.block;
      _chapterIndex = locator.chapter.clamp(0, doc.chapters.length - 1);
      _segments = <_ScrollSegment>[];
      _pendingScrollStart =
          _scrollOffsetFor(locator.chapter, locator.block) +
          _withinBlockOffsetPx(locator.chapter, locator.block, locator.offset);
      _pendingLocator = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _finishEntry();
    });
    if (_crossChapterScroll) {
      return _buildFlatScroll(doc, theme);
    }
    _lastScrollWidth = MediaQuery.sizeOf(context).width - 40;
    if (_pendingScrollStart != null) {
      final start = _pendingScrollStart!;
      _pendingScrollStart = null;
      final old = _scroll;
      _scroll = ScrollController(initialScrollOffset: start);
      _scroll.addListener(_onScroll);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old.dispose();
        if (mounted) {
          _settleScroll(start);
          _finishEntry();
        }
      });
    }
    final chapter = doc.chapters[_chapterIndex.clamp(0, doc.chapters.length - 1)];
    _chapterTitle = chapter.title;
    return Padding(
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + _extraTopPadding,
      ),
      child: ListView.builder(
      key: _listViewKey,
      controller: _scroll,
      physics: const _ReaderScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        _horizontalPadding,
        0,
        _horizontalPadding,
        _bottomBarHeight +
            MediaQuery.paddingOf(context).bottom +
            16 +
            _extraBottomPadding,
      ),
      itemCount: chapter.blocks.length + 1,
      itemBuilder: (context, index) {
        if (index == chapter.blocks.length) {
          final isLast =
              _chapterIndex + 1 >= doc.chapters.length;
          if (isLast) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  '全书完',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Center(
              child: _crossChapterScroll
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : FilledButton(
                      onPressed: () => _advanceChapter(),
                      child: const Text('下一章'),
                    ),
            ),
          );
        }
        final block = chapter.blocks[index];
        final key = _keys.putIfAbsent(
          _blockKey(chapter.index, index),
          GlobalKey.new,
        );
        return KeyedSubtree(
          key: key,
          child: _MeasureSize(
            onSize: (height) {
              _measuredHeights[
                  '${chapter.index}:$index:${_fontSize.toStringAsFixed(1)}:${_lastScrollWidth.round()}'] = height;
            },
            child: _blockView(chapter, block, index, theme),
          ),
        );
      },
    ),
    );
  }

  Widget _blockView(
    EpubChapter chapter,
    EpubBlock block,
    int index,
    ThemeData theme, {
    String? overrideText,
    bool showTranslation = true,
    bool showBusy = true,
    bool firstFragment = true,
    int sliceStart = 0,
  }) {
    final locator = EpubLocator(chapter: chapter.index, paragraph: index);
    final translation = _translations[locator.encode()];
    final busy = _busy.contains(locator.encode());
    final base = theme.textTheme.bodyLarge?.copyWith(
      fontSize: _fontSize * block.fontScale,
      height: block.lineHeight ?? 1.7,
      fontFamily: block.fontFamily,
      color: block.colorValue == null
          ? _originalColor
          : Color(block.colorValue!),
    );
    final align = switch (block.align) {
      'center' => TextAlign.center,
      'right' => TextAlign.end,
      'justify' => TextAlign.justify,
      _ => block.centered ? TextAlign.center : TextAlign.start,
    };
    Widget content;
    switch (block.type) {
      case EpubBlockType.heading:
        content = Text(
          block.text,
          textAlign: align,
          style: theme.textTheme.titleLarge?.copyWith(
            fontSize: _fontSize * 1.25,
            fontWeight: FontWeight.w600,
            color: _originalColor,
          ),
        );
        break;
      case EpubBlockType.quote:
        content = Container(
          padding: const EdgeInsets.only(left: 12),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(width: 3, color: theme.dividerColor),
            ),
          ),
          child: _richText(
            block,
            base?.copyWith(fontStyle: FontStyle.italic),
            theme,
            align,
          ),
        );
        break;
      case EpubBlockType.listItem:
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('• ', style: base),
            Expanded(child: _richText(block, base, theme, align)),
          ],
        );
        break;
      case EpubBlockType.pre:
        content = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          color: theme.colorScheme.surfaceContainerHighest,
          child: Text(
            block.text,
            style: base?.copyWith(fontFamily: 'monospace', fontSize: _fontSize * 0.9),
          ),
        );
        break;
      case EpubBlockType.tableRow:
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final cell in block.cells)
              Expanded(
                child: Text.rich(
                  TextSpan(
                    style: base,
                    children: [
                      for (final run in cell)
                        TextSpan(
                          text: run.text,
                          style: TextStyle(
                            fontWeight:
                                run.bold ? FontWeight.bold : null,
                            fontStyle:
                                run.italic ? FontStyle.italic : null,
                            decoration: run.underline
                                ? TextDecoration.underline
                                : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
        break;
      case EpubBlockType.image:
        content = Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: _imageView(block, 420),
        );
        break;
      case EpubBlockType.paragraph:
        content = overrideText == null
            ? _richText(block, base, theme, align)
            : _richText(
                block,
                base,
                theme,
                align,
                start: sliceStart,
                length: overrideText.length,
                indent: block.indentEm > 0 && firstFragment,
              );
        break;
    }
    return Padding(
      padding: EdgeInsets.only(
        top: 7 + block.marginTopEm * _fontSize,
        bottom: 7,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: block.type == EpubBlockType.image ||
                    block.inlines.any((i) => i.href != null)
                ? null
                : () => _scheduleParagraphTap(locator, block.text),
            onLongPress: block.inlines.any((i) => i.href != null)
                ? null
                : null,
            child: content,
          ),
          if (translation != null && showTranslation && !_hideTranslations)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                border: Border(
                  left: BorderSide(width: 3, color: theme.colorScheme.primary),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TranslationText(
                    text: translation,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.6,
                      color: _translationColor,
                    ),
                    onTap: () => unawaited(_retranslate(locator, block.text)),
                  ),
                  if (_retranslateBusy.contains(locator.encode()))
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                ],
              ),
            ),
          if (busy && showBusy && translation == null)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }

  Widget _richText(
    EpubBlock block,
    TextStyle? base,
    ThemeData theme,
    TextAlign align, {
    int start = 0,
    int? length,
    bool indent = true,
  }) {
    if (block.inlines.isEmpty) {
      final text = block.text;
      return Text.rich(
        TextSpan(
          style: base,
          children: [
            if (block.indentEm > 0)
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: SizedBox(
                  width: block.indentEm * (base?.fontSize ?? _fontSize),
                ),
              ),
            TextSpan(text: text),
          ],
        ),
        textAlign: align,
      );
    }
    final spans = <InlineSpan>[];
    final end = length == null ? null : start + length;
    var cursor = 0;
    if (block.indentEm > 0 && indent && start == 0) {
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: SizedBox(width: block.indentEm * (base?.fontSize ?? _fontSize)),
        ),
      );
    }
    for (final inline in block.inlines) {
      final runStart = cursor;
      cursor += inline.text.length;
      if (end != null && runStart >= end) break;
      if (end != null && cursor <= start) continue;
      final localStart = start <= runStart ? 0 : start - runStart;
      final localEnd = end == null
          ? inline.text.length
          : (end - runStart).clamp(0, inline.text.length);
      if (localStart >= localEnd) continue;
      final runText = inline.text.substring(localStart, localEnd);
      final href = inline.href;
      if (href == null) {
        spans.add(
          TextSpan(
            text: runText,
            style: TextStyle(
              fontWeight: inline.bold ? FontWeight.bold : null,
              fontStyle: inline.italic ? FontStyle.italic : null,
              decoration:
                  inline.underline ? TextDecoration.underline : null,
              fontSize: (base?.fontSize ?? _fontSize) * inline.fontScale,
            ),
          ),
        );
        continue;
      }
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          unawaited(_openHref(href));
        };
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: runText,
          recognizer: recognizer,
          style: TextStyle(
            color: theme.colorScheme.primary,
            decoration: TextDecoration.underline,
            fontWeight: inline.bold ? FontWeight.bold : null,
            fontStyle: inline.italic ? FontStyle.italic : null,
            fontSize: (base?.fontSize ?? _fontSize) * inline.fontScale,
          ),
        ),
      );
    }
    return Text.rich(
      TextSpan(style: base, children: spans),
      textAlign: align,
    );
  }

  Widget _buildPaged(EpubDocument doc, ThemeData theme) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth - _horizontalPadding * 2;
        final topInset = MediaQuery.paddingOf(context).top +
            40 +
            8 +
            _extraTopPadding;
        final bottomInset = _bottomBarHeight +
            MediaQuery.paddingOf(context).bottom +
            8 +
            _extraBottomPadding;
        final height = constraints.maxHeight - topInset - bottomInset;
        _lastPagingWidth = width;
        _lastPagingHeight = height;
        final revision = Object.hash(
          _fontSize,
          width.round(),
          height.round(),
          _keepTogether,
          doc.chapters.length,
        );
        if (revision != _pagingRevision) {
          _pagingRevision = revision;
          _pageCache = {};
          _chapterChars = {};
          _charsPerPage = 1200;
          _prefetching.clear();
          _ensureChapter(doc, theme, _chapterIndex);
          final pending = _pendingLocator;
          if (pending != null && pending.chapter == _chapterIndex) {
            _pageIndex = _pageForOffset(
              pending.chapter,
              pending.block,
              pending.offset,
            );
            _pendingLocator = null;
          }
          _bookIndex = _globalIndex(_chapterIndex, _pageIndex);
          _pageController?.dispose();
          _pageController = PageController(
            initialPage: _bookIndex.clamp(0, _totalPages - 1),
          );
          for (final neighbour in [_chapterIndex - 1, _chapterIndex + 1]) {
            _prefetch(doc, theme, neighbour);
          }
        } else {
          _ensureChapter(doc, theme, _chapterIndex);
        }
        _currentChapterCount = _pageCache[_chapterIndex]?.length ?? 0;
        if (_totalPages <= 0) {
          return const _LoadingIndicator();
        }
        _bookIndex = _bookIndex.clamp(0, _totalPages - 1);
        _pageController ??= PageController(initialPage: _bookIndex);
        WidgetsBinding.instance.addPostFrameCallback((_) => _finishEntry());
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is ScrollStartNotification) {
              _gestureActive = true;
            } else if (notification is ScrollEndNotification) {
              _gestureActive = false;
              if (_deferredPrefetch.isNotEmpty) {
                final pending = _deferredPrefetch.toList();
                _deferredPrefetch.clear();
                for (final chapter in pending) {
                  _prefetch(doc, theme, chapter);
                }
              }
            }
            return false;
          },
          child: PageView.builder(
          controller: _pageController,
          itemCount: _totalPages,
          onPageChanged: (index) {
            final location = _locate(index);
            if (location == null) return;
            setState(() {
              _bookIndex = index;
              _chapterIndex = location.chapter;
              _pageIndex = location.page;
            });
            _chapterTitle = doc.chapters[location.chapter].title;
            if (_translationMode) unawaited(_autoTranslateAhead());
            unawaited(_savePosition());
            _prefetch(doc, theme, location.chapter + 1);
          },
          itemBuilder: (context, index) {
            final location = _locate(index);
            if (location == null) return const SizedBox.shrink();
            final pages = _pageCache[location.chapter];
            if (pages == null || location.page >= pages.length) {
              _prefetch(doc, theme, location.chapter);
              return const _LoadingIndicator();
            }
            final page = pages[location.page];
            final pageChapter = doc.chapters[location.chapter];
            return ClipRect(
              child: SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  _horizontalPadding,
                  topInset,
                  _horizontalPadding,
                  bottomInset,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final entry in page.entries)
                      _pagedEntry(pageChapter, entry, theme),
                  ],
                ),
              ),
            );
          },
          ),
        );
      },
    );
  }

  int _chapterTextLength(EpubChapter chapter) {
    return _chapterChars.putIfAbsent(
      chapter.index,
      () => chapter.blocks.fold<int>(0, (sum, block) => sum + block.text.length),
    );
  }

  int _estimatePages(EpubChapter chapter) {
    final cached = _pageCache[chapter.index];
    if (cached != null) return cached.length;
    final chars = _chapterTextLength(chapter);
    return (chars / _charsPerPage).ceil().clamp(1, 100000);
  }

  void _recount(EpubDocument doc) {
    _chapterOffsets = List<int>.filled(doc.chapters.length + 1, 0);
    var total = 0;
    for (var i = 0; i < doc.chapters.length; i++) {
      _chapterOffsets[i] = total;
      total += _estimatePages(doc.chapters[i]);
    }
    _chapterOffsets[doc.chapters.length] = total;
    _totalPages = total;
  }

  int _globalIndex(int chapter, int page) {
    if (chapter >= _chapterOffsets.length - 1) return 0;
    return _chapterOffsets[chapter] + page;
  }

  ({int chapter, int page})? _locate(int index) {
    if (_chapterOffsets.length < 2) return null;
    for (var chapter = 0; chapter < _chapterOffsets.length - 1; chapter++) {
      if (index < _chapterOffsets[chapter + 1]) {
        return (chapter: chapter, page: index - _chapterOffsets[chapter]);
      }
    }
    return null;
  }

  List<ChapterPage>? _ensureChapter(
    EpubDocument doc,
    ThemeData theme,
    int chapter,
  ) {
    if (chapter < 0 || chapter >= doc.chapters.length) return null;
    final cached = _pageCache[chapter];
    if (cached != null) return cached;
    final pages = _paginateChapter(
      doc.chapters[chapter],
      theme,
      _lastPagingWidth,
      _lastPagingHeight,
    );
    _pageCache[chapter] = pages;
    final chars = _chapterTextLength(doc.chapters[chapter]);
    if (pages.isNotEmpty && chars > 0) {
      _charsPerPage = (chars / pages.length).clamp(200, 4000).toDouble();
    }
    _recount(doc);
    return pages;
  }

  Future<void> _prefetch(EpubDocument doc, ThemeData theme, int chapter) async {
    if (chapter < 0 || chapter >= doc.chapters.length) return;
    if (_gestureActive) {
      _deferredPrefetch.add(chapter);
      return;
    }
    if (_pageCache.containsKey(chapter) || _prefetching.contains(chapter)) {
      return;
    }
    _prefetching.add(chapter);
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    _ensureChapter(doc, theme, chapter);
    _prefetching.remove(chapter);
    if (!mounted) return;
    final target = _globalIndex(_chapterIndex, _pageIndex);
    setState(() {
      _bookIndex = target.clamp(0, _totalPages - 1);
    });
    // Only pages before the current chapter change the user's page index.
    // Jumping while a swipe is in flight would cut the gesture short.
    final affectsBefore = chapter < _chapterIndex;
    final scrolling =
        _pageController?.position.isScrollingNotifier.value ?? false;
    if (affectsBefore && !scrolling) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController != null && _pageController!.hasClients) {
          _pageController!.jumpToPage(
            _bookIndex.clamp(0, _totalPages - 1),
          );
        }
      });
    }
  }

  int _pageForBlock(int chapter, int block) {
    final pages = _pageCache[chapter];
    if (pages == null) return _globalIndex(chapter, 0);
    for (var i = 0; i < pages.length; i++) {
      for (final entry in pages[i].entries) {
        if (!entry.translation && entry.index == block) {
          return _globalIndex(chapter, i);
        }
      }
    }
    return _globalIndex(chapter, 0);
  }

  List<ChapterPage> _paginateChapter(
    EpubChapter chapter,
    ThemeData theme,
    double width,
    double height,
  ) {
    final translations = <int, String>{};
    if (!_hideTranslations) {
      for (final entry in _translations.entries) {
        final locator = EpubLocator.parse(entry.key);
        if (locator != null && locator.chapter == chapter.index) {
          translations[locator.paragraph] = entry.value;
        }
      }
    }
    final base = theme.textTheme.bodyLarge!.copyWith(
      fontSize: _fontSize,
      height: 1.7,
    );
    final translationStyle = theme.textTheme.bodyMedium!.copyWith(height: 1.6);
    return _paginator.paginate(
      blocks: chapter.blocks,
      translations: translations,
      styleFor: (block) {
        final scaled = base.copyWith(
          fontSize: _fontSize * block.fontScale,
          height: block.lineHeight ?? 1.7,
          fontFamily: block.fontFamily,
          color: block.colorValue == null ? null : Color(block.colorValue!),
        );
        if (block.type == EpubBlockType.heading) {
          return scaled.copyWith(
            fontSize: _fontSize * 1.2,
            fontWeight: FontWeight.w600,
          );
        }
        if (block.type == EpubBlockType.pre) {
          return scaled.copyWith(
            fontFamily: 'monospace',
            fontSize: _fontSize * 0.9,
          );
        }
        return scaled;
      },
      translationStyle: translationStyle,
      width: width,
      height: height,
      gap: 10,
      keepTranslationTogether: _keepTogether,
    );
  }

  Future<void> _repaginateCurrentChapter(
    EpubDocument doc,
    ThemeData theme,
  ) async {
    if (_lastPagingWidth <= 0 || _lastPagingHeight <= 0) return;
    final chapter = _chapterIndex.clamp(0, doc.chapters.length - 1);
    final pages = _paginateChapter(
      doc.chapters[chapter],
      theme,
      _lastPagingWidth,
      _lastPagingHeight,
    );
    if (!mounted) return;
    _pageCache[chapter] = pages;
    _recount(doc);
    // Keep the same page slot: translation insertion changes page content
    // below the current page start, not the page the reader is looking at.
    final local = _pageIndex.clamp(0, pages.length - 1);
    final target = _globalIndex(chapter, local);
    final samePage = local == _pageIndex;
    if (!samePage) {
      _pageController?.dispose();
      _pageController = PageController(initialPage: target);
    }
    setState(() {
      _bookIndex = target;
      _pageIndex = local;
      _currentChapterCount = pages.length;
    });
    if (!samePage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController != null && _pageController!.hasClients) {
          _pageController!.jumpToPage(target.clamp(0, _totalPages - 1));
        }
      });
    }
  }

  void _settleScroll(double target, [int attempts = 10]) {
    if (!mounted || !_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    _scroll.jumpTo(target.clamp(0.0, max));
    if (attempts > 0 && max < target) {
      Future<void>.delayed(const Duration(milliseconds: 120), () {
        if (mounted && _scroll.hasClients) _settleScroll(target, attempts - 1);
      });
    }
  }

  double _scrollOffsetFor(int chapter, int block) {
    final doc = _doc;
    if (doc == null || chapter >= doc.chapters.length) return 0;
    final width = _lastScrollWidth.clamp(120, 2000).toDouble();
    var offset = 12.0;
    if (_crossChapterScroll) {
      if (_segments.isEmpty) {
        _initScrollSegments(doc, block: block);
      }
      var offset = 0.0;
      for (final segment in _segments) {
        if (segment.chapter < chapter ||
            (segment.chapter == chapter && segment.end <= block)) {
          offset += _segmentHeight(doc, segment);
          continue;
        }
        if (segment.chapter == chapter &&
            segment.start <= block &&
            block < segment.end) {
          final chapterBlocks = doc.chapters[chapter].blocks;
          for (var i = segment.start; i < block; i++) {
            offset += _blockHeight(
              chapterBlocks[i],
              width,
              chapter: chapter,
              index: i,
            );
          }
        }
        break;
      }
      return offset;
    }
    final blocks = doc.chapters[chapter].blocks;
    for (var i = 0; i < blocks.length && i < block; i++) {
      offset += _blockHeight(blocks[i], width, chapter: chapter, index: i);
    }
    return offset;
  }

  Widget _imageView(EpubBlock block, double maxHeight) {
    final alignment = block.centered ? Alignment.center : Alignment.centerLeft;
    final width = block.imageWidth;
    final height = block.imageHeight;
    final child = Image.memory(
      block.image!,
      fit: BoxFit.contain,
      errorBuilder: (context, error, stack) => const SizedBox.shrink(),
    );
    if (width > 0 && height > 0 && (width < 40 || height < 40)) {
      return Align(
        alignment: alignment,
        child: SizedBox(
          width: width.toDouble(),
          height: height.toDouble(),
          child: child,
        ),
      );
    }
    if (width > 0 && height > 0) {
      return Align(
        alignment: alignment,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: AspectRatio(
            aspectRatio: width / height,
            child: child,
          ),
        ),
      );
    }
    return Align(
      alignment: alignment,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: child,
      ),
    );
  }

  double _blockHeight(
    EpubBlock block,
    double width, {
    int? chapter,
    int? index,
  }) {
    if (chapter != null && index != null) {
      final measured = _measuredHeights['$chapter:$index:${_fontSize.toStringAsFixed(1)}:${width.round()}'];
      if (measured != null) return measured;
    }
    if (block.type == EpubBlockType.image) {
      final w = block.imageWidth;
      final h = block.imageHeight;
      if (w > 0 && h > 0) {
        if (w < 40 || h < 40) return h.clamp(1.0, 220.0) + 16;
        final natural = width * h / w;
        return natural.clamp(40.0, 420.0) + 16;
      }
      return 240;
    }
    final base = Theme.of(context).textTheme.bodyLarge!.copyWith(
      fontSize: _fontSize * block.fontScale,
      height: block.lineHeight ?? 1.7,
      fontFamily: block.fontFamily,
    );
    final text = block.type == EpubBlockType.tableRow
        ? block.cells
              .map((cell) => cell.map((run) => run.text).join())
              .join('  ')
        : block.text;
    final painter = TextPainter(
      text: TextSpan(text: text, style: base),
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(maxWidth: width);
    var height = painter.height + 14 + block.marginTopEm * _fontSize;
    if (!_hideTranslations && chapter != null && index != null) {
      final translated = _translations['canvas:$chapter:$index'];
      if (translated != null) {
        final style = Theme.of(context).textTheme.bodyMedium!.copyWith(
          height: 1.6,
        );
        final tp = TextPainter(
          text: TextSpan(text: translated, style: style),
          textDirection: TextDirection.ltr,
          maxLines: null,
        )..layout(maxWidth: width - 30);
        height += tp.height + 22;
      }
    }
    return height;
  }

  Widget _pagedEntry(EpubChapter chapter, PagedEntry entry, ThemeData theme) {
    if (entry.translation) {
      if (_hideTranslations) return const SizedBox.shrink();
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 4, bottom: 10),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          border: Border(
            left: BorderSide(width: 3, color: theme.colorScheme.primary),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TranslationText(
              text: entry.text,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.6,
                color: _translationColor,
              ),
              onTap: () => unawaited(
                _retranslate(
                  EpubLocator(chapter: chapter.index, paragraph: entry.index),
                  entry.block.text,
                ),
              ),
            ),
            if (_retranslateBusy.contains('canvas:${chapter.index}:${entry.index}'))
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: LinearProgressIndicator(minHeight: 2),
              ),
          ],
        ),
      );
    }
    final full = entry.text.trim() == entry.block.text.trim();
    return _blockView(
      chapter,
      entry.block,
      entry.index,
      theme,
      overrideText: full ? null : entry.text,
      showTranslation: false,
      showBusy: true,
      firstFragment: entry.startsParagraph,
      sliceStart: entry.startOffset,
    );
  }

}

class _ReadingLocator {
  const _ReadingLocator({
    required this.chapter,
    required this.block,
    this.offset = 0,
    this.pixel = 0,
    this.translation = false,
  });

  final int chapter;
  final int block;

  /// Character offset inside [block] (0..text.length).
  final int offset;

  /// Pixel offset inside [block], measured with the current font metrics.
  final int pixel;
  final bool translation;

  String encode() => 'arpos:3:$chapter:$block:$offset:$pixel';

  static _ReadingLocator? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    if (raw.startsWith('arpos:3:')) {
      final parts = raw.split(':');
      if (parts.length < 6) return null;
      final chapter = int.tryParse(parts[2]);
      final block = int.tryParse(parts[3]);
      final offset = int.tryParse(parts[4]);
      final pixel = int.tryParse(parts[5]);
      if (chapter == null || block == null) return null;
      return _ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (offset ?? 0).clamp(0, 1 << 30),
        pixel: (pixel ?? 0).clamp(0, 1 << 30),
      );
    }
    if (raw.startsWith('arpos:2:')) {
      final parts = raw.split(':');
      if (parts.length < 5) return null;
      final chapter = int.tryParse(parts[2]);
      final block = int.tryParse(parts[3]);
      final offset = int.tryParse(parts[4]);
      if (chapter == null || block == null) return null;
      return _ReadingLocator(
        chapter: chapter,
        block: block,
        offset: (offset ?? 0).clamp(0, 1 << 30),
      );
    }
    if (raw.startsWith('arpos:1:')) {
      final parts = raw.split(':');
      if (parts.length != 8) return null;
      final chapter = int.tryParse(parts[3]);
      final block = int.tryParse(parts[4]);
      if (chapter == null || block == null) return null;
      return _ReadingLocator(
        chapter: chapter,
        block: block,
        offset: int.tryParse(parts[5]) ?? 0,
        translation: parts[7] == '1',
      );
    }
    return null;
  }
}

class _LoadingIndicator extends StatelessWidget {
  const _LoadingIndicator();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.menu_book_outlined,
            size: 28,
            color: theme.colorScheme.primary.withValues(alpha: 0.7),
          ),
          const SizedBox(height: 10),
          Text(
            '正在载入…',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _EntryOverlay extends StatelessWidget {
  const _EntryOverlay({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.menu_book_outlined,
                size: 44,
                color: theme.colorScheme.primary.withValues(alpha: 0.8),
              ),
              const SizedBox(height: 14),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              Text(
                '正在打开…',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _TranslationText extends StatefulWidget {
  const _TranslationText({
    required this.text,
    required this.style,
    required this.onTap,
  });

  final String text;
  final TextStyle? style;
  final VoidCallback onTap;

  @override
  State<_TranslationText> createState() => _TranslationTextState();
}

class _TranslationTextState extends State<_TranslationText> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.text);
  final FocusNode _focusNode = FocusNode();
  bool _editing = false;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_editing) {
      return TextField(
        controller: _controller,
        focusNode: _focusNode,
        readOnly: true,
        autofocus: true,
        enableInteractiveSelection: true,
        maxLines: null,
        style: widget.style,
        decoration: const InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
        onTapOutside: (_) => setState(() => _editing = false),
      );
    }
    return GestureDetector(
      onTap: widget.onTap,
      onLongPress: () {
        _controller.text = widget.text;
        setState(() => _editing = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _focusNode.requestFocus();
          _controller.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _controller.text.length,
          );
        });
      },
      child: Text(widget.text, style: widget.style),
    );
  }
}


class _ReaderScrollPhysics extends ClampingScrollPhysics {
  const _ReaderScrollPhysics({super.parent});

  @override
  _ReaderScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return _ReaderScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    const maxVelocity = 3600.0;
    final clamped = velocity.clamp(-maxVelocity, maxVelocity);
    return super.createBallisticSimulation(position, clamped);
  }
}


class _ScrollSegment {
  _ScrollSegment(this.chapter, this.start, this.end);

  final int chapter;
  final int start;
  final int end;
}


class _MeasureSize extends SingleChildRenderObjectWidget {
  const _MeasureSize({required this.onSize, required Widget super.child});

  final ValueChanged<double> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MeasureSizeRenderObject(onSize);

  @override
  void updateRenderObject(
    BuildContext context,
    _MeasureSizeRenderObject renderObject,
  ) {
    renderObject.onSize = onSize;
  }
}

class _MeasureSizeRenderObject extends RenderProxyBox {
  _MeasureSizeRenderObject(this.onSize);

  ValueChanged<double> onSize;

  @override
  void performLayout() {
    super.performLayout();
    if (size.height > 0) onSize(size.height);
  }
}
