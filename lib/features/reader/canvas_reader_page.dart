import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../app/palette.dart';
import '../../core/widgets/fixed_viewport.dart';
import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/services/epub_parser_service.dart';
import '../../data/services/dictionary_service.dart';
import '../../data/services/lookup_token_rules_store.dart';
import '../../data/services/translation_service.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../data/repositories/word_favorites_repository.dart';
import '../favorites/word_note_page.dart';
import '../settings/reader_settings_widgets.dart';
import '../settings/typography_controls.dart';
import '../../data/services/translation_queue.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/reader/block_typography.dart';
import '../../domain/reader/epub_document.dart';
import '../../domain/reader/first_line_indent.dart';
import '../../domain/reader/hyphenator.dart';
import '../../domain/reader/reader_interaction.dart';
import '../../domain/reader/reader_preferences.dart';
import '../../domain/reader/reader_tap_hit.dart';
import '../../domain/reader/lookup_menu.dart';
import '../../domain/reader/lookup_token_rules.dart';
import '../../domain/reader/non_paragraph_lookup.dart';
import '../../domain/reader/reading_locator.dart';
import '../../domain/reader/scroll_stability.dart';
import '../../domain/reader/typography_settings.dart';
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
    required this.dictionaryService,
    required this.favoritesRepository,
    required this.glossaryRepository,
    this.tokenRulesStore,
    required this.initialFontSize,
    required this.initialVerticalScroll,
  });

  final ShelfBook book;
  final BookRepository repository;
  final TranslationService translationService;
  final DictionaryService dictionaryService;
  final WordFavoritesRepository favoritesRepository;
  final GlossaryRepository glossaryRepository;
  final LookupTokenRulesStore? tokenRulesStore;
  final double initialFontSize;
  final bool initialVerticalScroll;

  @override
  State<CanvasReaderPage> createState() => _CanvasReaderPageState();
}

class _CanvasReaderPageState extends State<CanvasReaderPage>
    with WidgetsBindingObserver {
  final _parser = const EpubParserService();
  final _paginator = const ChapterPaginator();
  final _translations = <String, String>{};
  final _deferredTranslations = <String, String>{};
  final _busy = <String>{};
  final _pending = <String>{};
  final _linkRecognizers = <String, TapGestureRecognizer>{};
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  EpubDocument? _doc;
  EpubImageSource? _imageSource;
  String? _error;
  late double _fontSize;
  late bool _verticalScroll;
  String _chapterTitle = '';
  Timer? _saveThrottle;
  Timer? _toolbarTimer;
  ReaderGestures _gestures = ReaderGestures.defaults();
  double _toolbarHideSeconds = 3;
  bool _volumePaging = true;
  bool _edgePaging = true;
  bool _edgeLeftNext = false;
  bool _readyToSave = false;
  bool _interactionLoaded = false;
  bool _progressLoaded = false;
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();
  late List<int> _chapterStart;
  int _totalBlocks = 0;
  int? _jumpIndex;
  double _jumpAlignment = 0.0;
  double _lastScrollViewportWidth = 0;
  double _lastScrollViewportHeight = 0;
  String _themeId = 'paper';
  String _doubleTapAction = 'translate';
  bool _showTopInfo = true;
  bool _showBottomInfo = true;
  bool _hideTranslations = false;
  bool _translationMode = false;
  int _translationQueueSize = ReaderPreferences.defaultTranslationQueueSize;
  bool _refillScheduled = false;
  final Set<String> _autoInFlight = <String>{};
  final Set<String> _retranslateBusy = <String>{};
  Timer? _autoRepaginateTimer;
  int _lastTranslationErrorAt = 0;
  final GlobalKey _stackKey = GlobalKey();
  List<Rect> _wordHighlightRects = const <Rect>[];
  LookupMenuConfig _lookupMenus = LookupMenuConfig.initial();
  TypographySettings _typography = TypographySettings.defaults;
  Hyphenator? _hyphenator;
  Size _lookupSize = const Size(340, 320);
  double _brightness = -1;
  bool _toolbarVisible = true;
  bool _modalOpen = false;
  Timer? _tapTimer;
  int _lastParagraphTapMs = 0;
  String? _lastParagraphKey;
  static const _brightnessChannel = MethodChannel('anchorreader/brightness');
  static const double _topToolbarHeight = 40;
  static const double _bottomBarHeight = 48;
  static const double _settingsSheetHeightRatio = 0.7;
  // Reserved knobs for extra dynamic viewport insets.
  // ignore: prefer_final_fields
  double _extraTopPadding = 0;
  // ignore: prefer_final_fields
  double _extraBottomPadding = 0;
  static const _keysChannel = MethodChannel('anchorreader/keys');
  bool _gestureActive = false;
  bool _showEntryOverlay = true;
  bool _entryFinished = false;
  bool _overlayRemoved = false;
  final DateTime _entryStartedAt = DateTime.now();
  final Set<int> _deferredPrefetch = {};

  int _chapterIndex = 0;
  int _pageIndex = 0;
  PageController? _pageController;
  bool _tocOpen = false;
  Map<int, List<ChapterPage>> _pageCache = {};
  static const int _pageCacheWindow = 4;
  Map<int, int> _chapterChars = {};
  List<int> _chapterOffsets = const [0];
  double _charsPerPage = 1200;
  final Set<int> _prefetching = {};
  int _pagingRevision = -1;
  int _pagingEpoch = 0;
  bool _suppressPageChange = false;
  int _totalPages = 0;
  int _currentChapterCount = 0;
  double _lastPagingWidth = 0;
  double _lastPagingHeight = 0;
  int _bookIndex = 0;
  ReadingLocator? _pendingLocator;
  ReadingLocator? _settingsAnchorLocator;
  double _pendingScrollOriginFraction = 0.0;
  bool _keepTogether = true;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.initialFontSize
        .clamp(BookRepository.minFontSize, BookRepository.maxFontSize)
        .toDouble();
    _verticalScroll = widget.initialVerticalScroll;
    WidgetsBinding.instance.addObserver(this);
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
    unawaited(widget.tokenRulesStore?.load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_savePosition());
    } else if (state == AppLifecycleState.resumed) {
      if (_brightness >= 0) unawaited(_setBrightness(_brightness));
      unawaited(widget.tokenRulesStore?.load());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    _toolbarTimer?.cancel();
    _tapTimer?.cancel();
    _autoRepaginateTimer?.cancel();
    unawaited(_keysChannel.invokeMethod('setVolumeEnabled', false));
    _keysChannel.setMethodCallHandler(null);
    unawaited(_restoreBrightness());
    _saveThrottle?.cancel();
    widget.translationService.cancelPending(abortActive: true);
    unawaited(_savePosition());
    _pageController?.dispose();
    for (final recognizer in _linkRecognizers.values) {
      recognizer.dispose();
    }
    _linkRecognizers.clear();
    super.dispose();
  }

  Future<void> _load() async {
    _settingsAnchorLocator = null;
    try {
      final doc = await _parser.parseFile(File(widget.book.filePath));
      if (!mounted) return;
      setState(() => _doc = doc);
      try {
        final bytes = await File(widget.book.filePath).readAsBytes();
        _imageSource = EpubImageSource.fromBytes(bytes);
      } catch (_) {}
      final starts = <int>[0];
      var acc = 0;
      for (final chapter in doc.chapters) {
        acc += chapter.blocks.length;
        starts.add(acc);
      }
      _chapterStart = starts;
      _totalBlocks = acc;
      final progress = await widget.repository.getProgressCfi(widget.book.id);
      final locator = ReadingLocator.parse(progress);
      if (locator != null) {
        _pendingLocator = locator;
        _chapterIndex = locator.chapter.clamp(0, doc.chapters.length - 1);
      } else {
        // Legacy epubcfi/canvas data: start from the first page.
        _pendingLocator = const ReadingLocator(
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
      if (mounted) setState(() => _progressLoaded = true);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _progressLoaded = true;
        });
        _finishEntry();
      }
    }
  }

  void _scrollToLocator(ReadingLocator locator) {
    final doc = _doc;
    if (doc == null || _totalBlocks <= 0) return;
    _chapterIndex = locator.chapter.clamp(0, doc.chapters.length - 1);
    _pendingLocator = locator.copyWith(chapter: _chapterIndex);
    if (mounted) setState(() {});
  }

  void _jumpToBlock(int chapter, int index) {
    _settingsAnchorLocator = null;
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
      _pruneDistantTranslationTasks();
      _flushVisibleDeferredTranslations();
      if (_translationMode) _scheduleQueueRefill();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final controller = _pageController;
        if (controller != null && controller.hasClients) {
          controller.jumpToPage(page.clamp(0, _totalPages - 1));
        }
      });
      return;
    }
    _scrollToLocator(ReadingLocator(chapter: target, block: index));
    _pruneDistantTranslationTasks();
    if (_translationMode) _scheduleQueueRefill();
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
    _settingsAnchorLocator = null;
    _readyToSave = true;
    if (_deferredTranslations.isNotEmpty) {
      _flushVisibleDeferredTranslations();
    }
    if (_saveThrottle != null) return;
    _saveThrottle = Timer(const Duration(milliseconds: 250), () {
      _saveThrottle = null;
      if (!mounted) return;
      final locator = _captureLocator();
      if (locator.chapter != _chapterIndex) {
        setState(() => _chapterIndex = locator.chapter);
      }
      _flushVisibleDeferredTranslations();
      _evictTranslations();
      _pruneDistantTranslationTasks();
      if (_translationMode) unawaited(_autoTranslateAhead());
    });
  }

  (int, int) _factorizeIndex(int global) {
    var lo = 0;
    var hi = _chapterStart.length - 2;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (_chapterStart[mid] <= global) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return (lo, global - _chapterStart[lo]);
  }

  int _globalBlockIndex(int chapter, int block) {
    final c = chapter.clamp(0, _chapterStart.length - 2);
    return _chapterStart[c] + block;
  }

  double _settingsScrollOriginFraction() {
    if (!mounted || _lastScrollViewportHeight <= 0) return 0.2;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final safeTop = MediaQuery.paddingOf(context).top;
    final viewportTop = safeTop + _extraTopPadding;
    final visibleTop = safeTop + _topToolbarHeight;
    final visibleBottom = screenHeight * (1.0 - _settingsSheetHeightRatio);
    final originScreenY = (visibleTop + visibleBottom) * 0.5;
    return ((originScreenY - viewportTop) / _lastScrollViewportHeight)
        .clamp(0.05, 0.45)
        .toDouble();
  }

  ReadingLocator _captureScrollLocator({double originFraction = 0.0}) {
    final doc = _doc;
    if (doc == null || _totalBlocks == 0) {
      return const ReadingLocator(chapter: 0, block: 0, offset: 0);
    }
    final positions = _itemPositionsListener.itemPositions.value.toList();
    ItemPosition? targetPosition;
    for (final p in positions) {
      if (p.itemLeadingEdge <= originFraction &&
          p.itemTrailingEdge > originFraction) {
        targetPosition = p;
        break;
      }
    }
    if (targetPosition == null && positions.isNotEmpty) {
      targetPosition = positions.reduce((a, b) {
        final distA = (a.itemLeadingEdge - originFraction).abs();
        final distB = (b.itemLeadingEdge - originFraction).abs();
        return distA <= distB ? a : b;
      });
    }
    if (targetPosition == null) {
      return ReadingLocator(chapter: _chapterIndex, block: 0, offset: 0);
    }
    final g = targetPosition.index.clamp(0, _totalBlocks - 1);
    final (chapterIndex, blockIndex) = _factorizeIndex(g);
    final scrolledPixels =
        ((originFraction - targetPosition.itemLeadingEdge) *
                _lastScrollViewportHeight)
            .clamp(0.0, double.infinity);
    if (scrolledPixels <= 0.5 ||
        _lastScrollViewportHeight <= 0 ||
        _lastScrollViewportWidth <= 0) {
      return ReadingLocator(
        chapter: chapterIndex,
        block: blockIndex,
        offset: 0,
        pixel: 0,
      );
    }
    final chapter = doc.chapters[chapterIndex];
    if (blockIndex < 0 || blockIndex >= chapter.blocks.length) {
      return ReadingLocator(
        chapter: chapterIndex,
        block: 0,
        offset: 0,
        pixel: 0,
      );
    }
    final block = chapter.blocks[blockIndex];
    final pixelRounded = scrolledPixels.round().clamp(0, 1 << 30);
    if (block.type == EpubBlockType.image ||
        block.type == EpubBlockType.tableRow ||
        block.text.trim().isEmpty) {
      return ReadingLocator(
        chapter: chapterIndex,
        block: blockIndex,
        offset: 0,
        pixel: pixelRounded,
      );
    }
    final topPadding = _scrollBlockTopPadding(chapterIndex, blockIndex, block);
    final scrolledInText =
        (scrolledPixels - topPadding).clamp(0.0, double.infinity);
    if (scrolledInText <= 0.5 || !mounted) {
      return ReadingLocator(
        chapter: chapterIndex,
        block: blockIndex,
        offset: 0,
        pixel: pixelRounded,
      );
    }
    final measured = measureScrollOffset(
      text: block.text,
      style: _styleForBlock(block, Theme.of(context)),
      maxWidth: _scrollTextWidthForBlock(block, _lastScrollViewportWidth),
      indentEm: _indentEmForBlock(block),
      scrolledPixelsInText: scrolledInText,
      displayText: _displayTextForBlock(block),
      textAlign: _alignForBlock(block),
    );
    return ReadingLocator(
      chapter: chapterIndex,
      block: blockIndex,
      offset: measured.offset,
      pixel: pixelRounded,
    );
  }

  ReadingLocator _capturePagedLocator({required bool forSettingsSheet}) {
    final pages = _pageCache[_chapterIndex] ?? const <ChapterPage>[];
    if (pages.isEmpty) {
      return ReadingLocator(chapter: _chapterIndex, block: 0, offset: 0);
    }
    final page = pages[_pageIndex.clamp(0, pages.length - 1)];
    if (!mounted || _lastPagingWidth <= 40 || _lastPagingHeight <= 40) {
      if (page.entries.isEmpty) {
        return ReadingLocator(
          chapter: _chapterIndex,
          block: page.firstBlock,
          offset: 0,
        );
      }
      final entry = page.entries.first;
      return ReadingLocator(
        chapter: _chapterIndex,
        block: entry.index,
        offset: entry.translation ? 0 : entry.startOffset,
        translation: entry.translation,
      );
    }
    double visibleTopInPage = 0.0;
    double visibleBottomInPage = _lastPagingHeight;
    if (forSettingsSheet) {
      final media = MediaQuery.of(context);
      final topInset =
          media.padding.top + _typography.marginTop + _extraTopPadding;
      final visibleTopScreen = media.padding.top + _topToolbarHeight;
      final visibleBottomScreen =
          media.size.height * (1.0 - _settingsSheetHeightRatio);
      visibleTopInPage =
          (visibleTopScreen - topInset).clamp(0.0, _lastPagingHeight);
      visibleBottomInPage = (visibleBottomScreen - topInset)
          .clamp(visibleTopInPage, _lastPagingHeight);
    }
    final theme = Theme.of(context);
    final translationStyle = theme.textTheme.bodyMedium!.copyWith(
      height: 1.6,
      fontFamily: _readerFontFamily,
    );
    return captureVisiblePagedLocator(
      page: page,
      chapterIndex: _chapterIndex,
      pageWidth: _lastPagingWidth,
      visibleTopInPage: visibleTopInPage,
      visibleBottomInPage: visibleBottomInPage,
      styleFor: (block) => _styleForBlock(block, theme),
      translationStyle: translationStyle,
      indentEmFor: _indentEmForBlock,
      textAlignFor: _alignForBlock,
      displayTextFor: _displayTextForBlock,
      boldFontWeight: _typography.effectiveBoldFontWeight,
      boldFontVariations: _typography.effectiveBoldFontVariations,
    );
  }

  ReadingLocator _captureSettingsAnchor() {
    if (_verticalScroll) {
      return _captureScrollLocator(
        originFraction: _settingsScrollOriginFraction(),
      );
    }
    return _capturePagedLocator(forSettingsSheet: true);
  }

  ReadingLocator _captureLocator() {
    if (_doc == null) {
      return const ReadingLocator(chapter: 0, block: 0, offset: 0);
    }
    if (_verticalScroll) {
      return _captureScrollLocator(originFraction: 0.0);
    }
    return _capturePagedLocator(forSettingsSheet: false);
  }

  Future<void> _saveLocator(ReadingLocator locator) async {
    await widget.repository.saveProgress(
      bookId: widget.book.id,
      cfi: locator.encode(),
      progress: _progress(
        EpubLocator(chapter: locator.chapter, paragraph: locator.block),
      ),
      chapterTitle: _chapterTitle,
    );
  }

  Future<void> _savePosition() async {
    if (!_readyToSave) return;
    if (_verticalScroll && !_itemScrollController.isAttached) return;
    await _saveLocator(_captureLocator());
  }

  int _pageForLocator(ReadingLocator locator) {
    final pages = _pageCache[locator.chapter] ?? const <ChapterPage>[];
    return pageIndexForLocator(pages, locator);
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



  void _handleBlankTap(Offset globalPosition) {
    final dy = globalPosition.dy;
    final topLimit = MediaQuery.paddingOf(context).top + kToolbarHeight;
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
  }

  void _cancelPendingParagraphTap() {
    _tapTimer?.cancel();
    _tapTimer = null;
    _lastParagraphKey = null;
    _lastParagraphTapMs = 0;
  }

  void _scheduleParagraphTap(
    EpubLocator locator,
    String text, {
    String? word,
    List<Rect>? highlight,
    Offset? tapPosition,
  }) {
    _resetToolbarTimer();
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = locator.encode();
    if (_lastParagraphKey == key && now - _lastParagraphTapMs < 350) {
      _cancelPendingParagraphTap();
      if (_doubleTapAction == 'translate') {
        unawaited(_toggleTranslation(locator, text));
      } else if (word != null) {
        unawaited(_lookupWord(
          word,
          highlight: highlight,
          tapPosition: tapPosition,
        ));
      }
      return;
    }
    _lastParagraphKey = key;
    _lastParagraphTapMs = now;
    _tapTimer?.cancel();
    _tapTimer = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      if (_doubleTapAction == 'translate') {
        if (word != null) {
          unawaited(_lookupWord(
            word,
            highlight: highlight,
            tapPosition: tapPosition,
          ));
        } else if (tapPosition != null) {
          _handleBlankTap(tapPosition);
        }
      } else {
        unawaited(_toggleTranslation(locator, text));
      }
    });
  }

  void _handleBlockTextTap({
    required BuildContext tapContext,
    required Offset globalPosition,
    required EpubLocator locator,
    required EpubBlockType blockType,
    required String sourceText,
    required int sliceStart,
    int leadingIndentChars = 0,
  }) {
    final hit = _inspectParagraphTap(
      tapContext,
      globalPosition,
      sourceText,
      sliceStart,
      leadingIndentChars: leadingIndentChars,
    );
    if (!hit.inTextLine) {
      _cancelPendingParagraphTap();
      _handleBlankTap(globalPosition);
      return;
    }
    final mode = blockTapModeFor(blockType);
    if (mode == BlockTapMode.lookupOnlyNonParagraph) {
      _cancelPendingParagraphTap();
      if (hit.word != null) {
        unawaited(_lookupWord(
          hit.word!,
          highlight: hit.rects,
          tapPosition: globalPosition,
        ));
      } else {
        _handleBlankTap(globalPosition);
      }
      return;
    }
    _scheduleParagraphTap(
      locator,
      sourceText,
      word: hit.word,
      highlight: hit.rects,
      tapPosition: globalPosition,
    );
  }

  RenderParagraph? _findParagraphAt(RenderObject? root, Offset globalPosition) {
    if (root == null) return null;
    if (root is RenderParagraph && root.hasSize) {
      final local = root.globalToLocal(globalPosition);
      if (Offset.zero & root.size case final rect when rect.inflate(4).contains(local)) {
        return root;
      }
    }
    RenderParagraph? found;
    root.visitChildren((child) {
      found ??= _findParagraphAt(child, globalPosition);
    });
    return found;
  }

  LookupTokenRules get _tokenRules =>
      widget.tokenRulesStore?.current ?? LookupTokenRules.defaults;

  ({bool inTextLine, String? word, List<Rect>? rects}) _inspectParagraphTap(
    BuildContext tapContext,
    Offset globalPosition,
    String fullText,
    int sliceStart, {
    int leadingIndentChars = 0,
  }) {
    final paragraph =
        _findParagraphAt(tapContext.findRenderObject(), globalPosition);
    if (paragraph == null) {
      return (inTextLine: false, word: null, rects: null);
    }
    final local = paragraph.globalToLocal(globalPosition);
    final renderedPlain = paragraph.text.toPlainText();
    final safeIndent = leadingIndentChars.clamp(0, renderedPlain.length);
    if (safeIndent >= renderedPlain.length) {
      return (inTextLine: false, word: null, rects: null);
    }
    final contentBoxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: safeIndent, extentOffset: renderedPlain.length),
    );
    if (!pointHitsRenderedText(localPoint: local, lineBoxes: contentBoxes)) {
      return (inTextLine: false, word: null, rects: null);
    }

    final position = paragraph.getPositionForOffset(local);
    final sliceDisplay = renderedPlain.substring(safeIndent);
    // 首行缩进使用零高 WidgetSpan 占位（在 plainText 中占 1 个 U+FFFC 字符），映射回原文时减去它，再还原软连字符偏移。
    final localDisplayOffset =
        (position.offset - safeIndent).clamp(0, sliceDisplay.length);
    final resolved = resolveWordInSource(
      sourceText: fullText,
      sliceStart: sliceStart,
      sliceDisplay: sliceDisplay,
      localDisplayOffset: localDisplayOffset,
      rules: _tokenRules,
    );
    if (resolved == null) {
      return (inTextLine: true, word: null, rects: null);
    }

    final base = originalOffsetToDisplay(
          sliceDisplay,
          (resolved.start - sliceStart).clamp(0, fullText.length),
          preferAfterSoftHyphen: true,
        ) +
        safeIndent;
    final extent = originalOffsetToDisplay(
          sliceDisplay,
          (resolved.end - sliceStart).clamp(0, fullText.length),
          preferAfterSoftHyphen: false,
        ) +
        safeIndent;
    final selection = TextSelection(
      baseOffset: base.clamp(0, renderedPlain.length),
      extentOffset: extent.clamp(0, renderedPlain.length),
    );
    final boxes = paragraph.getBoxesForSelection(selection);
    if (!pointHitsTextBoxes(local, boxes)) {
      return (inTextLine: true, word: null, rects: null);
    }
    final overlayBox =
        _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final rects = <Rect>[];
    if (overlayBox != null) {
      for (final box in boxes) {
        final topLeft = overlayBox.globalToLocal(
          paragraph.localToGlobal(Offset(box.left, box.top)),
        );
        final bottomRight = overlayBox.globalToLocal(
          paragraph.localToGlobal(Offset(box.right, box.bottom)),
        );
        rects.add(Rect.fromPoints(topLeft, bottomRight));
      }
    }
    return (inTextLine: true, word: resolved.word, rects: rects);
  }

  Future<_LookupSnapshot> _buildSnapshot(String raw) async {
    final word = raw.trim();
    final found = await widget.dictionaryService.lookup(word);
    final entry = found ??
        DictionaryEntry(
          word: word,
          phonetic: '',
          translation: '',
          definition: '',
          exchange: '',
        );
    final terms = await widget.glossaryRepository.termsForBook(widget.book.id);
    GlossaryTerm? glossaryTerm;
    for (final term in terms) {
      if (!term.active) continue;
      final matched = term.caseSensitive
          ? (term.source == word || term.variants.contains(word))
          : (term.source.toLowerCase() == word.toLowerCase() ||
              term.variants.any(
                (variant) => variant.toLowerCase() == word.toLowerCase(),
              ));
      if (matched) {
        glossaryTerm = term;
        break;
      }
    }
    // 顶部显示词：术语库命中时按大小写规则决定，否则用词典结果。
    var headerWord = entry.word;
    if (glossaryTerm != null) {
      headerWord =
          glossaryTerm.caseSensitive ? word : glossaryTerm.source;
    } else if (found == null) {
      headerWord = word;
    }
    final favorite =
        await widget.favoritesRepository.isFavorite(headerWord);
    final note = glossaryTerm != null
        ? glossaryTerm.note
        : await widget.favoritesRepository.getNote(headerWord);
    return _LookupSnapshot(
      entry: entry,
      dictionaryFound: found != null,
      glossaryTerm: glossaryTerm,
      favorite: favorite,
      note: note,
      headerWord: headerWord,
    );
  }

  Future<void> _lookupWord(
    String raw, {
    List<Rect>? highlight,
    Offset? tapPosition,
  }) async {
    final word = raw.trim();
    if (word.isEmpty) return;
    if (highlight != null && highlight.isNotEmpty && mounted) {
      setState(() => _wordHighlightRects = highlight);
    }
    try {
      await widget.tokenRulesStore?.load();
      final snapshot = await _buildSnapshot(word);
      if (!mounted) return;
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '关闭释义',
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 120),
        pageBuilder: (context, animation, secondaryAnimation) => _WordPopup(
          initial: snapshot,
          tapPosition: tapPosition ??
              MediaQuery.sizeOf(context).center(Offset.zero),
          config: _lookupMenus,
          tokenRules: _tokenRules,
          fontSize: _fontSize,
          initialSize: _lookupSize,
          onSizeChanged: (size) {
            _lookupSize = size;
            unawaited(
              widget.repository.setLookupSizeRaw(
                '${size.width.toStringAsFixed(1)},${size.height.toStringAsFixed(1)}',
              ),
            );
          },
          onLookup: (next) async {
            final result = await _buildSnapshot(next);
            if (!result.dictionaryFound && result.glossaryTerm == null) {
              return null;
            }
            return result;
          },
          onToggleFavorite: (entry, displayWord, currentlyFavorite) =>
              _toggleFavorite(entry, displayWord, currentlyFavorite),
          onEditNote: (entry, currentNote) =>
              _editWordNote(entry, currentNote),
          onTranslateWord: (next) => _translateWord(next),
          onAddGlossary: (next) => _addGlossaryEntry(next),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('查词失败：$error')),
      );
    } finally {
      if (mounted) {
        setState(() => _wordHighlightRects = const <Rect>[]);
      }
    }
  }

  Future<String> _translateWord(String word) async {
    try {
      final results = await widget.translationService.translateBlocks(
        bookId: widget.book.id,
        blocks: [word],
        cfiStart: 'lookup:${word.toLowerCase()}',
      );
      final result = results.isEmpty ? null : results.first;
      return (result?.targetText ?? '').trim();
    } catch (error) {
      return '翻译失败：$error';
    }
  }

  Future<void> _addGlossaryEntry(String word) async {
    // 预留：后续从查词窗口快速创建术语条目。
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('快捷添加术语：$word（后续版本提供）')),
    );
  }

  Future<String> _editWordNote(
    DictionaryEntry entry,
    String currentNote,
  ) async {
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => WordNotePage(
          word: entry.word,
          initialNote: currentNote,
        ),
      ),
    );
    if (result == null) return currentNote;
    final terms = await widget.glossaryRepository.termsForBook(widget.book.id);
    GlossaryTerm? term;
    for (final item in terms) {
      if (item.active &&
          item.source.toLowerCase() == entry.word.toLowerCase()) {
        term = item;
        break;
      }
    }
    if (term != null) {
      await widget.glossaryRepository.updateNoteForWord(
        widget.book.id,
        term.source,
        result,
      );
    } else {
      await widget.favoritesRepository.setNote(entry.word, result);
    }
    return result;
  }

  Future<bool> _toggleFavorite(
    DictionaryEntry entry,
    String displayWord,
    bool currentlyFavorite,
  ) async {
    if (currentlyFavorite) {
      await widget.favoritesRepository.removeWord(displayWord);
      return false;
    }
    var translation = entry.translation;
    if (translation.trim().isEmpty) {
      // 词典未收录：收藏时调用模型翻译并保存结果。
      translation = await _translateWord(displayWord);
    }
    await widget.favoritesRepository.add(
      displayWord,
      phonetic: entry.phonetic,
      translation: translation,
    );
    return true;
  }

  bool _isTranslatableParagraph(EpubBlock block) =>
      block.type == EpubBlockType.paragraph && !block.centered;

  void _toggleTranslationMode() {
    _resetToolbarTimer();
    final next = !_translationMode;
    setState(() => _translationMode = next);
    if (!next) {
      widget.translationService.cancelPending(abortActive: true);
    }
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

  void _reportTranslationError(Object error) {
    if (error is TranslationCancelled) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastTranslationErrorAt < 4000) return;
    _lastTranslationErrorAt = now;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('翻译失败：${error.toString()}')),
    );
  }

  int _currentPageFirstBlock() {
    final pages = _pageCache[_chapterIndex];
    if (pages == null || pages.isEmpty) return 0;
    final page = pages[_pageIndex.clamp(0, pages.length - 1)];
    for (final entry in page.entries) {
      if (!entry.translation) return entry.index;
    }
    return page.firstBlock;
  }

  void _scheduleQueueRefill() {
    if (!_translationMode || _refillScheduled || !mounted) return;
    _refillScheduled = true;
    Future<void>.delayed(const Duration(milliseconds: 20), () {
      _refillScheduled = false;
      if (mounted && _translationMode) {
        unawaited(_autoTranslateAhead());
      }
    });
  }

  void _pruneDistantTranslationTasks() {
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return;
    final currentChapter = _chapterIndex.clamp(0, doc.chapters.length - 1);
    final currentBlock = _verticalScroll
        ? _captureLocator().block.clamp(
              0,
              (doc.chapters[currentChapter].blocks.length - 1).clamp(0, 1 << 30),
            )
        : _currentPageFirstBlock();
    widget.translationService.cancelTasksWhere(
      ({required key, required manual, required isActive}) =>
          shouldCancelTranslationTask(
        key: key,
        manual: manual,
        isActive: isActive,
        verticalScroll: _verticalScroll,
        currentChapter: currentChapter,
        currentBlock: currentBlock,
        currentPageIndex: _pageIndex,
        queueWindow: _translationQueueSize,
        toGlobalBlock: _globalBlockIndex,
        pageIndexForBlock: (chapter, block) {
          final pages = _pageCache[chapter];
          if (pages == null || pages.isEmpty) return null;
          for (var i = 0; i < pages.length; i++) {
            for (final entry in pages[i].entries) {
              if (!entry.translation && entry.index == block) return i;
            }
          }
          return null;
        },
      ),
    );
  }

  bool _applyTranslation(
    int chapterIndex,
    int blockIndex,
    String targetText, {
    bool allowDefer = true,
  }) {
    final key = 'canvas:$chapterIndex:$blockIndex';
    if (allowDefer) {
      if (_verticalScroll) {
        if (_itemScrollController.isAttached) {
          final visible = _itemPositionsListener.itemPositions.value.map(
            (pos) => (
              index: pos.index,
              leadingEdge: pos.itemLeadingEdge,
              trailingEdge: pos.itemTrailingEdge,
            ),
          );
          if (shouldDeferScrollTranslation(
            visibleItems: visible,
            translatedGlobalIndex: _globalBlockIndex(chapterIndex, blockIndex),
          )) {
            _deferredTranslations[key] = targetText;
            return false;
          }
        }
      } else if (shouldDeferPagedTranslation(
        currentChapter: _chapterIndex,
        currentPageFirstBlock: _currentPageFirstBlock(),
        translatedChapter: chapterIndex,
        translatedBlock: blockIndex,
      )) {
        _deferredTranslations[key] = targetText;
        return false;
      }
    }
    _deferredTranslations.remove(key);
    setState(() => _translations[key] = targetText);
    return true;
  }

  void _flushVisibleDeferredTranslations() {
    if (_deferredTranslations.isEmpty || !mounted) return;
    if (_verticalScroll) {
      if (!_itemScrollController.isAttached) return;
      final visible = _itemPositionsListener.itemPositions.value.map(
        (pos) => (
          index: pos.index,
          leadingEdge: pos.itemLeadingEdge,
          trailingEdge: pos.itemTrailingEdge,
        ),
      );
      final anchorIndex = firstUnclippedScrollIndex(visible);
      if (anchorIndex == null) return;
      final toPromote = <String, String>{};
      for (final entry in _deferredTranslations.entries) {
        final loc = EpubLocator.parse(entry.key);
        if (loc == null) continue;
        if (_globalBlockIndex(loc.chapter, loc.paragraph) >= anchorIndex) {
          toPromote[entry.key] = entry.value;
        }
      }
      if (toPromote.isEmpty) return;
      for (final key in toPromote.keys) {
        _deferredTranslations.remove(key);
      }
      setState(() => _translations.addAll(toPromote));
      return;
    }

    final firstBlock = _currentPageFirstBlock();
    final toPromote = <String, String>{};
    for (final entry in _deferredTranslations.entries) {
      final loc = EpubLocator.parse(entry.key);
      if (loc == null) continue;
      if (loc.chapter == _chapterIndex && loc.paragraph >= firstBlock) {
        toPromote[entry.key] = entry.value;
      }
    }
    if (toPromote.isEmpty) return;
    for (final key in toPromote.keys) {
      _deferredTranslations.remove(key);
    }
    _translations.addAll(toPromote);
    final doc = _doc;
    if (doc != null) {
      unawaited(_repaginateCurrentChapter(doc, Theme.of(context)));
    } else {
      setState(() {});
    }
  }

  Future<void> _autoTranslateAhead() async {
    if (!_translationMode || !mounted) return;
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return;

    _pruneDistantTranslationTasks();

    final slots = _translationQueueSize - _autoInFlight.length;
    if (slots <= 0) return;

    Future<void> translateOne(int chapterIdx, int index) async {
      if (!_translationMode || !mounted) return;
      final blocks = doc.chapters[chapterIdx].blocks;
      if (index < 0 || index >= blocks.length) return;
      final key = 'canvas:$chapterIdx:$index';
      if (_translations.containsKey(key) ||
          _deferredTranslations.containsKey(key) ||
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
          taskKey: key,
          manual: false,
        );
        final result = results.isEmpty ? null : results.first;
        if (result != null && result.targetText.isNotEmpty && mounted) {
          final expanded = _applyTranslation(chapterIdx, index, result.targetText);
          if (expanded) _scheduleAutoRepaginate();
        }
      } catch (error) {
        _reportTranslationError(error);
      } finally {
        _autoInFlight.remove(key);
        if (mounted) setState(() => _busy.remove(key));
        if (mounted && _translationMode) {
          _scheduleQueueRefill();
        }
      }
    }

    final startLocator = _verticalScroll ? _captureLocator() : null;
    final startChapter =
        (startLocator?.chapter ?? _chapterIndex).clamp(0, doc.chapters.length - 1);
    final startBlock = startLocator != null
        ? startLocator.block.clamp(
            0,
            (doc.chapters[startChapter].blocks.length - 1).clamp(0, 1 << 30),
          )
        : _visibleParagraphBlock();

    bool isCandidate(int chapterIdx, int blockIdx) {
      if (!_isTranslatableParagraph(doc.chapters[chapterIdx].blocks[blockIdx])) {
        return false;
      }
      final key = 'canvas:$chapterIdx:$blockIdx';
      return !_translations.containsKey(key) &&
          !_deferredTranslations.containsKey(key) &&
          !_busy.contains(key) &&
          !_retranslateBusy.contains(key) &&
          !_autoInFlight.contains(key);
    }

    final targets = _verticalScroll
        ? collectScrollAutoTranslateTargets(
            chapterBlockCounts: [
              for (final c in doc.chapters) c.blocks.length,
            ],
            isTranslatable: isCandidate,
            startChapter: startChapter,
            startBlock: startBlock,
            maxTargets: slots,
          )
        : [
            for (var i = startBlock;
                i < doc.chapters[startChapter].blocks.length && i < startBlock + 48;
                i++)
              if (isCandidate(startChapter, i)) (chapter: startChapter, block: i),
          ].take(slots).toList();

    for (final target in targets) {
      unawaited(translateOne(target.chapter, target.block));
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
        taskKey: key,
        manual: true,
      );
      final result = results.isEmpty ? null : results.first;
      if (!mounted || result == null) return;
      if (result.targetText.isNotEmpty) {
        _applyTranslation(
          locator.chapter,
          locator.paragraph,
          result.targetText,
          allowDefer: false,
        );
      }
      if (!_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          await _repaginateCurrentChapter(doc, Theme.of(context));
        }
      }
    } catch (error) {
      _reportTranslationError(error);
    } finally {
      if (mounted) setState(() => _retranslateBusy.remove(key));
    }
  }

  Future<void> _toggleTranslation(EpubLocator locator, String text) async {
    final key = locator.encode();
    _resetToolbarTimer();
    final deferred = _deferredTranslations.remove(key);
    if (deferred != null) {
      _applyTranslation(
        locator.chapter,
        locator.paragraph,
        deferred,
        allowDefer: false,
      );
      if (mounted && !_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          unawaited(_repaginateCurrentChapter(doc, Theme.of(context)));
        }
      }
      return;
    }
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
        taskKey: key,
        manual: true,
      );
      final result = results.isEmpty ? null : results.first;
      _pending.remove(key);
      if (!mounted) return;
      setState(() => _busy.remove(key));
      if (result != null && result.targetText.isNotEmpty) {
        _applyTranslation(
          locator.chapter,
          locator.paragraph,
          result.targetText,
          allowDefer: false,
        );
      }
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
      _reportTranslationError(error);
    }
  }



  Future<void> _toggleFlow() async {
    final locator = _settingsAnchorLocator ?? _captureLocator();
    _pendingLocator = locator;
    _pendingScrollOriginFraction =
        _settingsAnchorLocator != null ? _settingsScrollOriginFraction() : 0.0;
    _chapterIndex = locator.chapter;
    setState(() {
      _verticalScroll = !_verticalScroll;
      _pageIndex = 0;
      _pagingRevision = -1;
    });
    _pruneDistantTranslationTasks();
    if (_translationMode) _scheduleQueueRefill();
    await widget.repository.setVerticalScroll(_verticalScroll);
    await _saveLocator(locator);
    _syncVolumeKeys();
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
        preferredSize: const Size.fromHeight(_topToolbarHeight),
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
        toolbarHeight: _topToolbarHeight,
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
          _syncVolumeKeys();
          _resetToolbarTimer();
        }
        if (!open && _tocOpen) setState(() => _tocOpen = false);
      },
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: (details) => _handleBlankTap(details.globalPosition),
        child: Stack(
          key: _stackKey,
          children: [
            Positioned.fill(
              child: _error != null
                  ? Center(child: Text('解析失败：${_error ?? ''}'))
                  : doc == null ||
                          !_interactionLoaded ||
                          !_progressLoaded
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
          if (_wordHighlightRects.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _WordHighlightPainter(
                    rects: _wordHighlightRects,
                    color: Theme.of(context)
                            .textSelectionTheme
                            .selectionColor ??
                        Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.25),
                  ),
                ),
              ),
            ),
          if (!_showEntryOverlay && _effectiveEdgePaging) ...[
            Positioned(
              left: 0,
              top: MediaQuery.paddingOf(context).top + kToolbarHeight,
              bottom: _bottomBarHeight + MediaQuery.paddingOf(context).bottom,
              width: _typography.marginLeft,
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
              width: _typography.marginRight,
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

  Size _parseLookupSize(String? raw) {
    if (raw == null || raw.isEmpty) return const Size(340, 320);
    final parts = raw.split(',');
    final w = double.tryParse(parts.first);
    final h = parts.length > 1 ? double.tryParse(parts[1]) : null;
    if (w == null || h == null) return const Size(340, 320);
    return Size(w.clamp(240.0, 420.0), h.clamp(140.0, 800.0));
  }

  Future<void> _loadInteraction() async {
    try {
      final values = await Future.wait<Object?>([
        widget.repository.getToolbarHideSeconds(),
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
        widget.repository.getLookupMenusRaw(),
        widget.repository.getLookupSizeRaw(),
        widget.repository.getTypography(),
        widget.repository.getHideTranslations(),
        widget.repository.getTranslationQueueSize(),
      ]);
      if (!mounted) return;
      setState(() {
        _toolbarHideSeconds = values[0] as double;
        _volumePaging = values[1] as bool;
        _gestures = ReaderGestures.parse(values[2] as String?);
        _themeId = values[3] as String;
        _brightness = values[4] as double;
        _doubleTapAction = values[5] as String;
        _showTopInfo = values[6] as bool;
        _showBottomInfo = values[7] as bool;
        _edgePaging = values[8] as bool;
        _edgeLeftNext = values[9] as bool;
        _translationMode = values[10] as bool;
        _lookupMenus = LookupMenuConfig.parse(values[11] as String?);
        _lookupSize = _parseLookupSize(values[12] as String?);
        _typography = values[13] as TypographySettings;
        _hideTranslations = values[14] as bool;
        _translationQueueSize = values[15] as int;
        _interactionLoaded = true;
      });
      if (_typography.hyphenation) {
        _ensureHyphenatorLoaded();
      }
      if (_brightness >= 0) {
        unawaited(_setBrightness(_brightness));
      }
      _syncVolumeKeys();
      _resetToolbarTimer();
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
    unawaited(_keysChannel.invokeMethod('setVolumeEnabled', false));
    _toolbarTimer?.cancel();
    if (!_toolbarVisible && mounted) setState(() => _toolbarVisible = true);
    try {
      return await action();
    } finally {
      _modalOpen = false;
      if (mounted) {
        _syncVolumeKeys();
        _resetToolbarTimer();
      }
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
        _turnPage(-1);
      case ReaderAction.nextPage:
        if (_verticalScroll) return;
        _turnPage(1);
      case ReaderAction.lookup:
        // 查词由正文点按触发；该动作保留给旧手势配置，不再显示调试提示。
        return;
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

  void _ensureHyphenatorLoaded() {
    if (_hyphenator != null) return;
    final shared = Hyphenator.shared;
    if (shared != null) {
      _hyphenator = shared;
      return;
    }
    unawaited(Hyphenator.loadBundled().then((loaded) {
      if (!mounted) return;
      final shouldReflow = _typography.hyphenation;
      final locator = shouldReflow
          ? (_settingsAnchorLocator ?? _captureLocator())
          : null;
      setState(() {
        _hyphenator = loaded;
        if (shouldReflow && locator != null) {
          _pendingLocator = locator;
          if (_verticalScroll && _settingsAnchorLocator != null) {
            _pendingScrollOriginFraction = _settingsScrollOriginFraction();
          }
          _pagingRevision = -1;
        }
      });
    }));
  }

  Future<void> _updateTypography(TypographySettings settings) async {
    final locator = _settingsAnchorLocator ?? _captureLocator();
    if (_readyToSave && _settingsAnchorLocator == null) {
      unawaited(_saveLocator(locator));
    }
    if (settings.hyphenation) {
      _ensureHyphenatorLoaded();
    }
    setState(() {
      _typography = settings;
      _pendingLocator = locator;
      if (_verticalScroll) {
        _pendingScrollOriginFraction = _settingsAnchorLocator != null
            ? _settingsScrollOriginFraction()
            : 0.0;
      } else {
        _pagingRevision = -1;
      }
    });
    await widget.repository.setTypography(settings);
  }

  Future<void> _showReaderSettings() async {
    var settingsSection = 0;
    if (_verticalScroll) {
      _settingsAnchorLocator = _captureSettingsAnchor();
    } else {
      _settingsAnchorLocator ??= _captureSettingsAnchor();
    }
    try {
      await _withToolbarPinned(() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        isDismissible: true,
        builder: (context) => StatefulBuilder(
          builder: (context, setSheetState) {
            return SizedBox(
              height: MediaQuery.sizeOf(context).height * _settingsSheetHeightRatio,
              child: SafeArea(
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: IconButton(
                        tooltip: '返回',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: ReaderSettingsSegmentedBar(
                        selected: settingsSection,
                        onChanged: (section) =>
                            setSheetState(() => settingsSection = section),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                        children: [
                          if (settingsSection == 0)
                            ReaderReadingSettingsSection(
                              themeId: _themeId,
                              onThemeChanged: (id) async {
                                setState(() => _themeId = id);
                                setSheetState(() {});
                                await widget.repository.setThemeId(id);
                              },
                              typography: _typography,
                              onTypographyChanged: (next) async {
                                setSheetState(() {});
                                await _updateTypography(next);
                              },
                              fontSize: _fontSize,
                              onFontSizeChanged: (next) async {
                                final locator =
                                    _settingsAnchorLocator ?? _captureLocator();
                                _pendingLocator = locator;
                                if (_verticalScroll) {
                                  _pendingScrollOriginFraction =
                                      _settingsAnchorLocator != null
                                          ? _settingsScrollOriginFraction()
                                          : 0.0;
                                }
                                if (_readyToSave &&
                                    _settingsAnchorLocator == null) {
                                  unawaited(_saveLocator(locator));
                                }
                                setState(() {
                                  _fontSize = next;
                                  _pagingRevision = -1;
                                });
                                setSheetState(() {});
                                await widget.repository.setFontSize(next);
                              },
                              brightness: _brightness,
                              onBrightnessPreview: (value) {
                                setState(() => _brightness = value);
                                setSheetState(() {});
                                unawaited(_setBrightness(value));
                              },
                              onBrightnessChanged: (value) async {
                                setState(() => _brightness = value);
                                setSheetState(() {});
                                if (value < 0) {
                                  await _restoreBrightness();
                                } else {
                                  await _setBrightness(value);
                                }
                                await widget.repository.setBrightness(value);
                              },
                              showTopInfo: _showTopInfo,
                              onShowTopInfoChanged: (value) async {
                                setState(() => _showTopInfo = value);
                                setSheetState(() {});
                                await widget.repository.setShowTopInfo(value);
                              },
                              showBottomInfo: _showBottomInfo,
                              onShowBottomInfoChanged: (value) async {
                                setState(() => _showBottomInfo = value);
                                setSheetState(() {});
                                await widget.repository.setShowBottomInfo(value);
                              },
                              verticalScroll: _verticalScroll,
                              onVerticalScrollChanged: (_) async {
                                await _toggleFlow();
                                setSheetState(() {});
                              },
                              volumePaging: _volumePaging,
                              onVolumePagingChanged: (value) async {
                                setState(() => _volumePaging = value);
                                setSheetState(() {});
                                await widget.repository.setVolumePaging(value);
                                _syncVolumeKeys();
                              },
                              edgePaging: _edgePaging,
                              onEdgePagingChanged: (value) async {
                                setState(() => _edgePaging = value);
                                setSheetState(() {});
                                await widget.repository.setEdgePaging(value);
                              },
                              edgeLeftNext: _edgeLeftNext,
                              onEdgeLeftNextChanged: (value) async {
                                setState(() => _edgeLeftNext = value);
                                setSheetState(() {});
                                await widget.repository.setEdgeLeftNext(value);
                              },
                              toolbarHideSeconds: _toolbarHideSeconds,
                              onToolbarHideSecondsChanged: (value) async {
                                setState(() => _toolbarHideSeconds = value);
                                setSheetState(() {});
                                _resetToolbarTimer();
                                await widget.repository
                                    .setToolbarHideSeconds(value);
                              },
                            ),
                          if (settingsSection == 1)
                            TypographyControls(
                              settings: _typography,
                              verticalScroll: _verticalScroll,
                              keepTranslationTogether: _keepTogether,
                              onChanged: (settings) {
                                setSheetState(() {});
                                _updateTypography(settings);
                              },
                              onKeepTranslationTogetherChanged: (value) async {
                                setState(() => _keepTogether = value);
                                setSheetState(() {});
                                await widget.repository
                                    .setKeepTranslationTogether(value);
                              },
                            ),
                          if (settingsSection == 2)
                            ReaderTranslationSettingsSection(
                              translationMode: _translationMode,
                              onTranslationModeChanged: (_) {
                                _toggleTranslationMode();
                                setSheetState(() {});
                              },
                              translationQueueSize: _translationQueueSize,
                              onTranslationQueueSizeChanged: (value) async {
                                setState(() => _translationQueueSize = value);
                                setSheetState(() {});
                                await widget.repository
                                    .setTranslationQueueSize(value);
                                _pruneDistantTranslationTasks();
                                if (_translationMode) _scheduleQueueRefill();
                              },
                              hideTranslations: _hideTranslations,
                              onHideTranslationsChanged: (value) async {
                                setState(() => _hideTranslations = value);
                                setSheetState(() {});
                                await widget.repository
                                    .setHideTranslations(value);
                                if (!_verticalScroll) {
                                  final doc = _doc;
                                  if (doc != null && mounted) {
                                    await _repaginateCurrentChapter(
                                      doc,
                                      Theme.of(this.context),
                                    );
                                  }
                                }
                              },
                              doubleTapAction: _doubleTapAction,
                              onDoubleTapActionChanged: (action) async {
                                setState(() => _doubleTapAction = action);
                                setSheetState(() {});
                                await widget.repository
                                    .setDoubleTapAction(action);
                              },
                              onClearBookCache: () async {
                                final messenger = ScaffoldMessenger.of(context);
                                await widget.translationService
                                    .clearBookCache(widget.book.id);
                                if (!mounted) return;
                                setState(() {
                                  _translations.clear();
                                  _deferredTranslations.clear();
                                });
                                messenger.showSnackBar(
                                  const SnackBar(content: Text('已清理本书译文缓存')),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ));
    } finally {
      if (_verticalScroll) {
        _settingsAnchorLocator = null;
      }
      final doc = _doc;
      if (mounted && doc != null && !_verticalScroll && _deferredPrefetch.isNotEmpty) {
        final theme = Theme.of(context);
        final pending = _deferredPrefetch.toList();
        _deferredPrefetch.clear();
        for (final chapter in pending) {
          unawaited(_prefetch(doc, theme, chapter));
        }
      }
      if (mounted && _readyToSave) {
        unawaited(_savePosition());
      }
    }
  }

  Future<void> _openGlossary() async {
    await _withToolbarPinned(() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FixedViewport(
          child: GlossaryPage(
            bookId: widget.book.id,
            bookTitle: widget.book.title,
            collectionId: widget.book.collectionId,
            collectionName: widget.book.collectionName,
          ),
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
                    unawaited(_keysChannel.invokeMethod('setVolumeEnabled', false));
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



  double _scrollBlockTopPadding(int chapterIndex, int blockIndex, EpubBlock block) {
    if (chapterIndex == 0 && blockIndex == 0) {
      return 8.0 + block.marginTopEm * _fontSize;
    }
    if (blockIndex == 0 && chapterIndex > 0) {
      return 32.0 + block.marginTopEm * _fontSize;
    }
    return _paragraphSpacingForBlock(block);
  }

  double _scrollTextWidthForBlock(EpubBlock block, double viewportWidth) {
    var width =
        viewportWidth - _typography.marginLeft - _typography.marginRight;
    switch (block.type) {
      case EpubBlockType.quote:
        width -= 15;
        break;
      case EpubBlockType.pre:
        width -= 16;
        break;
      case EpubBlockType.listItem:
        width -= _fontSize * 1.1;
        break;
      default:
        break;
    }
    return width;
  }

  double _computeScrollAlignment(
    EpubDocument doc,
    ReadingLocator locator,
    ThemeData theme,
    double viewportWidth,
    double viewportHeight, {
    double originFraction = 0.0,
  }) {
    if (viewportHeight <= 0) return 0.0;
    final chapterIndex = locator.chapter.clamp(0, doc.chapters.length - 1);
    final blocks = doc.chapters[chapterIndex].blocks;
    if (blocks.isEmpty) return 0.0;
    final blockIndex = locator.block.clamp(0, blocks.length - 1);
    final block = blocks[blockIndex];
    final topPadding = _scrollBlockTopPadding(chapterIndex, blockIndex, block);

    var blockPixelOffset = 0.0;
    if (locator.offset > 0 &&
        block.type != EpubBlockType.image &&
        block.type != EpubBlockType.tableRow &&
        block.text.trim().isNotEmpty &&
        viewportWidth > 40) {
      final textPixel = measurePixelForOffset(
        text: block.text,
        style: _styleForBlock(block, theme),
        maxWidth: _scrollTextWidthForBlock(block, viewportWidth),
        indentEm: _indentEmForBlock(block),
        charOffset: locator.offset,
        displayText: _displayTextForBlock(block),
        textAlign: _alignForBlock(block),
      );
      blockPixelOffset = textPixel > 0 ? topPadding + textPixel : 0.0;
    } else if (locator.pixel > 0) {
      blockPixelOffset = locator.pixel.toDouble();
    }

    var alignment = scrollAlignmentForPixel(
      blockPixelOffset: blockPixelOffset,
      viewportHeight: viewportHeight,
      originFraction: originFraction,
    );

    // Avoid pulling the very start of the book down below the viewport top.
    if (chapterIndex == 0 && alignment > 0) {
      if (blockIndex == 0) {
        alignment = 0.0;
      } else {
        var precedingHeight = 0.0;
        for (var i = 0; i < blockIndex; i++) {
          final prev = blocks[i];
          precedingHeight += _scrollBlockTopPadding(0, i, prev);
          if (prev.type == EpubBlockType.image) {
            precedingHeight +=
                ChapterPaginator.imageDisplayHeight(prev, viewportWidth) + 16;
          } else if (prev.text.trim().isNotEmpty) {
            precedingHeight += ChapterPaginator.measureTextHeight(
              prev.text,
              _styleForBlock(prev, theme),
              _scrollTextWidthForBlock(prev, viewportWidth),
            );
          }
          if (precedingHeight >= alignment * viewportHeight) break;
        }
        final maxAlignment = precedingHeight / viewportHeight;
        if (alignment > maxAlignment) alignment = maxAlignment;
      }
    }
    return alignment;
  }

  Widget _buildScroll(EpubDocument doc, ThemeData theme) {
    return Padding(
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + _extraTopPadding,
        bottom: MediaQuery.paddingOf(context).bottom + _extraBottomPadding,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          _lastScrollViewportWidth = constraints.maxWidth;
          _lastScrollViewportHeight = constraints.maxHeight;
          if (_pendingLocator != null) {
            final locator = _pendingLocator!;
            _chapterIndex = locator.chapter.clamp(0, doc.chapters.length - 1);
            final maxBlock =
                (doc.chapters[_chapterIndex].blocks.length - 1).clamp(0, 1 << 30);
            final blockIndex = locator.block.clamp(0, maxBlock);
            _jumpIndex = _globalBlockIndex(_chapterIndex, blockIndex)
                .clamp(0, _totalBlocks - 1);
            _jumpAlignment = _computeScrollAlignment(
              doc,
              locator.copyWith(chapter: _chapterIndex, block: blockIndex),
              theme,
              constraints.maxWidth,
              constraints.maxHeight,
              originFraction: _pendingScrollOriginFraction,
            );
            _pendingLocator = null;
            _pendingScrollOriginFraction = 0.0;
          }
          final jump = _jumpIndex;
          final alignment = _jumpAlignment;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _finishEntry();
            if (jump != null && _itemScrollController.isAttached) {
              _itemScrollController.jumpTo(
                index: jump.clamp(0, _totalBlocks),
                alignment: alignment,
              );
              if (_jumpIndex == jump) {
                _jumpIndex = null;
                _jumpAlignment = 0.0;
              }
            }
          });
          return NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              _onScroll();
              if (notification is ScrollEndNotification) {
                _flushVisibleDeferredTranslations();
                _pruneDistantTranslationTasks();
                if (_translationMode) _scheduleQueueRefill();
              }
              return false;
            },
            child: ScrollablePositionedList.builder(
              itemCount: _totalBlocks + 1,
              initialScrollIndex: jump ?? 0,
              initialAlignment: alignment,
              itemScrollController: _itemScrollController,
              itemPositionsListener: _itemPositionsListener,
              padding: EdgeInsets.only(
                left: _typography.marginLeft,
                right: _typography.marginRight,
              ),
              physics: const _ReaderScrollPhysics(),
              itemBuilder: (context, globalIndex) {
                if (globalIndex >= _totalBlocks) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(0, 28, 0, 48),
                    child: Center(
                      child: Text('全书完', style: theme.textTheme.bodySmall),
                    ),
                  );
                }
                final (chapterIndex, blockIndex) = _factorizeIndex(globalIndex);
                final chapter = doc.chapters[chapterIndex];
                final block = chapter.blocks[blockIndex];
                final topSpacing =
                    _scrollBlockTopPadding(chapterIndex, blockIndex, block);
                return _blockView(
                  chapter,
                  block,
                  blockIndex,
                  theme,
                  scrollTopPadding: topSpacing,
                );
              },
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
    bool paged = false,
    double firstLineIndentEm = 0,
    double? scrollTopPadding,
    List<({int start, int end})>? cellRanges,
  }) {
    final effectiveIndent = firstLineIndentEm > 0
        ? firstLineIndentEm
        : _indentEmForBlock(block);
    final locator = EpubLocator(chapter: chapter.index, paragraph: index);
    final translation = _translations[locator.encode()];
    final busy = _busy.contains(locator.encode());
    final base = theme.textTheme.bodyLarge?.copyWith(
      fontSize: _fontSize * block.fontScale,
      height: _typography.lineHeight,
      fontWeight: _typography.effectiveTextFontWeight,
      fontVariations: _typography.effectiveTextFontVariations,
      fontFamily: _readerFontFamily ?? block.fontFamily,
      letterSpacing: _typography.letterSpacingEm * _fontSize,
      wordSpacing: _typography.wordSpacingEm * _fontSize,
      color: block.colorValue == null
          ? _originalColor
          : Color(block.colorValue!),
    );
    final align = _alignForBlock(block);
    Widget content;
    switch (block.type) {
      case EpubBlockType.heading:
        content = Text(
          overrideText ?? block.text,
          textAlign: align,
          style: _styleForBlock(block, theme).copyWith(color: _originalColor),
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
            start: sliceStart,
            length: overrideText?.length,
            indent: false,
          ),
        );
        break;
      case EpubBlockType.listItem:
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (firstFragment)
              Text('• ', style: base)
            else
              SizedBox(width: _fontSize * 0.8),
            Expanded(
              child: Builder(
                builder: (itemContext) => GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: block.inlines.any((i) => i.href != null)
                      ? null
                      : (details) => _handleBlockTextTap(
                            tapContext: itemContext,
                            globalPosition: details.globalPosition,
                            locator: locator,
                            blockType: block.type,
                            sourceText: block.text,
                            sliceStart: sliceStart,
                          ),
                  child: _richText(
                    block,
                    base,
                    theme,
                    align,
                    start: sliceStart,
                    length: overrideText?.length,
                    indent: false,
                  ),
                ),
              ),
            ),
          ],
        );
        break;
      case EpubBlockType.pre:
        content = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(8),
          color: theme.colorScheme.surfaceContainerHighest,
          child: Text(
            overrideText ?? block.text,
            style: base?.copyWith(
              fontFamily: 'monospace',
              fontSize: _fontSize * 0.9,
            ),
          ),
        );
        break;
      case EpubBlockType.tableRow:
        content = Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < block.cells.length; c++) ...[
                if (c > 0) const SizedBox(width: tableColumnGap),
                Expanded(
                  child: Builder(
                    builder: (cellContext) {
                      final cellText =
                          block.cells[c].map((r) => r.text).join();
                      final cellStart = cellRanges != null &&
                              c < cellRanges.length
                          ? cellRanges[c].start
                          : 0;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: cellText.isEmpty
                            ? null
                            : (details) => _handleBlockTextTap(
                                  tapContext: cellContext,
                                  globalPosition: details.globalPosition,
                                  locator: locator,
                                  blockType: block.type,
                                  sourceText: cellText,
                                  sliceStart: cellStart,
                                ),
                        child: _tableCellText(
                          block.cells[c],
                          base,
                          range: cellRanges != null && c < cellRanges.length
                              ? cellRanges[c]
                              : null,
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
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
            ? _richText(
                block,
                base,
                theme,
                align,
                indent: block.type == EpubBlockType.paragraph && firstFragment,
                firstLineIndentEm: effectiveIndent,
              )
            : _richText(
                block,
                base,
                theme,
                align,
                start: sliceStart,
                length: overrideText.length,
                indent: block.type == EpubBlockType.paragraph && firstFragment,
                firstLineIndentEm: effectiveIndent,
              );
        break;
    }
    return Padding(
      padding: paged
          ? EdgeInsets.zero
          : EdgeInsets.only(
              top: scrollTopPadding ?? _paragraphSpacingForBlock(block),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Builder(
            builder: (tapContext) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: block.type == EpubBlockType.image ||
                      block.type == EpubBlockType.tableRow ||
                      block.type == EpubBlockType.listItem ||
                      block.inlines.any((i) => i.href != null)
                  ? null
                  : (details) => _handleBlockTextTap(
                        tapContext: tapContext,
                        globalPosition: details.globalPosition,
                        locator: locator,
                        blockType: block.type,
                        sourceText: block.text,
                        sliceStart: sliceStart,
                        leadingIndentChars: firstFragment && sliceStart == 0
                            ? firstLineIndentCodeUnits(effectiveIndent)
                            : 0,
                      ),
              onLongPress: block.inlines.any((i) => i.href != null)
                  ? null
                  : null,
              child: content,
            ),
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
                      fontFamily: _readerFontFamily,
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
    double firstLineIndentEm = 0,
  }) {
    final hyphenate = _shouldHyphenateBlock(block);
    final indentSpan = indent && start == 0
        ? buildFirstLineIndentSpan(
            firstLineIndentEm,
            base?.fontSize ?? _fontSize,
          )
        : null;
    if (block.inlines.isEmpty) {
      final displayFull = _displayTextForBlock(block);
      final text = length == null
          ? displayFull
          : sliceDisplayByOriginalRange(
              displayFull,
              start.clamp(0, block.text.length),
              (start + length).clamp(0, block.text.length),
            );
      return Text.rich(
        TextSpan(
          style: base,
          children: [
            ?indentSpan,
            TextSpan(text: text),
          ],
        ),
        textAlign: align,
      );
    }
    final displayJoined = hyphenate
        ? _hyphenator!.hyphenateText(block.inlines.map((i) => i.text).join())
        : null;
    final spans = <InlineSpan>[
      ?indentSpan,
    ];
    final end = length == null ? null : start + length;
    var cursor = 0;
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
      final runText = displayJoined == null
          ? inline.text.substring(localStart, localEnd)
          : sliceDisplayByOriginalRange(
              displayJoined,
              runStart + localStart,
              runStart + localEnd,
            );
      final href = inline.href;
      if (href == null) {
        spans.add(
          TextSpan(
            text: runText,
            style: TextStyle(
              fontWeight:
                  inline.bold ? _typography.effectiveBoldFontWeight : null,
              fontVariations:
                  inline.bold ? _typography.effectiveBoldFontVariations : null,
              fontStyle: inline.italic ? FontStyle.italic : null,
              decoration:
                  inline.underline ? TextDecoration.underline : null,
              fontSize: (base?.fontSize ?? _fontSize) * inline.fontScale,
            ),
          ),
        );
        continue;
      }
      final recognizer = _linkRecognizers.putIfAbsent(href, () {
        return TapGestureRecognizer()
          ..onTap = () {
            unawaited(_openHref(href));
          };
      });
      spans.add(
        TextSpan(
          text: runText,
          recognizer: recognizer,
          style: TextStyle(
            color: AnchorColors.of(context).brand,
            decoration: TextDecoration.underline,
            fontWeight:
                inline.bold ? _typography.effectiveBoldFontWeight : null,
            fontVariations:
                inline.bold ? _typography.effectiveBoldFontVariations : null,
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

  Widget _tableCellText(
    List<EpubInline> cell,
    TextStyle? base, {
    ({int start, int end})? range,
  }) {
    if (range == null) {
      return Text.rich(
        TextSpan(
          style: base,
          children: [
            for (final run in cell)
              TextSpan(
                text: run.text,
                style: TextStyle(
                  fontWeight:
                      run.bold ? _typography.effectiveBoldFontWeight : null,
                  fontVariations: run.bold
                      ? _typography.effectiveBoldFontVariations
                      : null,
                  fontStyle: run.italic ? FontStyle.italic : null,
                  decoration: run.underline ? TextDecoration.underline : null,
                ),
              ),
          ],
        ),
      );
    }
    if (range.end <= range.start) {
      return const SizedBox.shrink();
    }
    final children = <InlineSpan>[];
    var cursor = 0;
    for (final run in cell) {
      final runStart = cursor;
      cursor += run.text.length;
      if (runStart >= range.end) break;
      if (cursor <= range.start) continue;
      final localStart = range.start <= runStart ? 0 : range.start - runStart;
      final localEnd = (range.end - runStart).clamp(0, run.text.length);
      if (localStart >= localEnd) continue;
      children.add(
        TextSpan(
          text: run.text.substring(localStart, localEnd),
          style: TextStyle(
            fontWeight: run.bold ? _typography.effectiveBoldFontWeight : null,
            fontVariations:
                run.bold ? _typography.effectiveBoldFontVariations : null,
            fontStyle: run.italic ? FontStyle.italic : null,
            decoration: run.underline ? TextDecoration.underline : null,
          ),
        ),
      );
    }
    if (children.isEmpty) {
      return const SizedBox.shrink();
    }
    return Text.rich(TextSpan(style: base, children: children));
  }

  Widget _buildPaged(EpubDocument doc, ThemeData theme) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final leftMargin = _typography.marginLeft;
        final rightMargin = _typography.marginRight;
        final width = constraints.maxWidth - leftMargin - rightMargin;
        final topInset = MediaQuery.paddingOf(context).top +
            _typography.marginTop +
            _extraTopPadding;
        final bottomInset = MediaQuery.paddingOf(context).bottom +
            _typography.marginBottom +
            _extraBottomPadding;
        final height = constraints.maxHeight - topInset - bottomInset;
        _lastPagingWidth = width;
        _lastPagingHeight = height;
        final revision = Object.hash(
          _fontSize,
          width.round(),
          height.round(),
          _keepTogether,
          _typography.hashCode,
          _hyphenator != null,
          doc.chapters.length,
        );
        if (revision != _pagingRevision) {
          _pagingRevision = revision;
          _pagingEpoch++;
          _pageCache = {};
          _chapterChars = {};
          _charsPerPage = 1200;
          _prefetching.clear();
          _ensureChapter(doc, theme, _chapterIndex);
          final pending = _pendingLocator;
          if (pending != null && pending.chapter == _chapterIndex) {
            _pageIndex = _pageForLocator(pending);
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
          key: ValueKey(_pagingEpoch),
          controller: _pageController,
          itemCount: _totalPages,
          onPageChanged: (index) {
            if (_suppressPageChange) return;
            _settingsAnchorLocator = null;
            _readyToSave = true;
            final location = _locate(index);
            if (location == null) return;
            setState(() {
              _bookIndex = index;
              _chapterIndex = location.chapter;
              _pageIndex = location.page;
            });
            _chapterTitle = doc.chapters[location.chapter].title;
            _pruneDistantTranslationTasks();
            _flushVisibleDeferredTranslations();
            if (_translationMode) _scheduleQueueRefill();
            unawaited(_savePosition());
            _evictPages();
            _evictTranslations();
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
                  leftMargin,
                  topInset,
                  rightMargin,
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

  void _evictPages() {
    _pageCache.removeWhere(
      (chapter, _) => (chapter - _chapterIndex).abs() > _pageCacheWindow,
    );
    _chapterChars.removeWhere(
      (chapter, _) => (chapter - _chapterIndex).abs() > _pageCacheWindow,
    );
  }

  void _evictTranslations() {
    if (_translations.length > 600) {
      _translations.removeWhere(
        (key, _) => shouldEvictTranslationKey(
          key,
          currentChapter: _chapterIndex,
        ),
      );
    }
    if (_deferredTranslations.length > 200) {
      _deferredTranslations.removeWhere(
        (key, _) => shouldEvictTranslationKey(
          key,
          currentChapter: _chapterIndex,
        ),
      );
    }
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
    if (_pageCache.length == 1 && pages.isNotEmpty && chars > 0) {
      _charsPerPage = (chars / pages.length).clamp(200, 4000).toDouble();
    }
    _recount(doc);
    return pages;
  }

  Future<void> _prefetch(EpubDocument doc, ThemeData theme, int chapter) async {
    if (chapter < 0 || chapter >= doc.chapters.length) return;
    if (_gestureActive || _modalOpen) {
      _deferredPrefetch.add(chapter);
      return;
    }
    if (_pageCache.containsKey(chapter) || _prefetching.contains(chapter)) {
      return;
    }
    _prefetching.add(chapter);
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    final oldGlobal = _bookIndex;
    _ensureChapter(doc, theme, chapter);
    _prefetching.remove(chapter);
    if (!mounted) return;
    final newGlobal =
        _globalIndex(_chapterIndex, _pageIndex).clamp(0, _totalPages - 1);
    final scrolling =
        _pageController?.position.isScrollingNotifier.value ?? false;
    if (newGlobal != oldGlobal) {
      setState(() {
        _bookIndex = newGlobal;
      });
      if (!scrolling) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _pageController != null &&
              _pageController!.hasClients) {
            _suppressPageChange = true;
            try {
              _pageController!.jumpToPage(
                _bookIndex.clamp(0, _totalPages - 1),
              );
            } finally {
              _suppressPageChange = false;
            }
          }
        });
      }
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

  TextAlign _alignForBlock(EpubBlock block) =>
      resolveBlockTextAlign(block, _typography.alignMode);

  bool _shouldHyphenateBlock(EpubBlock block) {
    return _typography.hyphenation &&
        _hyphenator != null &&
        (block.type == EpubBlockType.paragraph ||
            block.type == EpubBlockType.quote ||
            block.type == EpubBlockType.listItem);
  }

  String _displayTextForBlock(EpubBlock block) {
    if (!_shouldHyphenateBlock(block)) return block.text;
    return _hyphenator!.hyphenateText(block.text);
  }

  String? get _readerFontFamily => _typography.fontFamily.fontFamily;

  double _indentEmForBlock(EpubBlock block) =>
      resolveBlockIndentEm(block, _typography);

  double _paragraphSpacingForBlock(EpubBlock block) {
    return _typography.paragraphSpacingEm * _fontSize +
        block.marginTopEm * _fontSize;
  }

  TextStyle _styleForBlock(EpubBlock block, ThemeData theme) {
    final base = theme.textTheme.bodyLarge!.copyWith(
      fontSize: _fontSize,
      height: _typography.lineHeight,
      fontWeight: _typography.effectiveTextFontWeight,
      fontVariations: _typography.effectiveTextFontVariations,
      fontFamily: _readerFontFamily,
      letterSpacing: _typography.letterSpacingEm * _fontSize,
      wordSpacing: _typography.wordSpacingEm * _fontSize,
    );
    final scaled = base.copyWith(
      fontSize: _fontSize * block.fontScale,
      height: _typography.lineHeight,
      fontWeight: _typography.effectiveTextFontWeight,
      fontVariations: _typography.effectiveTextFontVariations,
      fontFamily: _readerFontFamily ?? block.fontFamily,
      letterSpacing: _typography.letterSpacingEm * _fontSize,
      wordSpacing: _typography.wordSpacingEm * _fontSize,
      color: block.colorValue == null ? null : Color(block.colorValue!),
    );
    if (block.type == EpubBlockType.heading) {
      return scaled.copyWith(
        fontSize: _fontSize * 1.2,
        fontWeight: _typography.effectiveHeadingFontWeight,
        fontVariations: _typography.effectiveHeadingFontVariations,
      );
    }
    if (block.type == EpubBlockType.quote) {
      return scaled.copyWith(fontStyle: FontStyle.italic);
    }
    if (block.type == EpubBlockType.pre) {
      return scaled.copyWith(
        fontFamily: 'monospace',
        fontSize: _fontSize * 0.9,
      );
    }
    return scaled;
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
    final translationStyle = theme.textTheme.bodyMedium!.copyWith(
      height: 1.6,
      fontFamily: _readerFontFamily,
      fontWeight: _typography.effectiveTextFontWeight,
      fontVariations: _typography.effectiveTextFontVariations,
    );
    return _paginator.paginate(
      blocks: chapter.blocks,
      translations: translations,
      styleFor: (block) => _styleForBlock(block, theme),
      translationStyle: translationStyle,
      width: width,
      height: height,
      gap: 0,
      indentEmFor: _indentEmForBlock,
      paragraphSpacingFor: _paragraphSpacingForBlock,
      textAlignFor: _alignForBlock,
      displayTextFor: _displayTextForBlock,
      boldFontWeight: _typography.effectiveBoldFontWeight,
      boldFontVariations: _typography.effectiveBoldFontVariations,
      keepTranslationTogether: _keepTogether,
    );
  }

  Future<void> _repaginateCurrentChapter(
    EpubDocument doc,
    ThemeData theme,
  ) async {
    if (_lastPagingWidth <= 0 || _lastPagingHeight <= 0) return;
    final chapter = _chapterIndex.clamp(0, doc.chapters.length - 1);
    final anchor = _captureLocator();
    final pages = _paginateChapter(
      doc.chapters[chapter],
      theme,
      _lastPagingWidth,
      _lastPagingHeight,
    );
    if (!mounted) return;
    _pageCache[chapter] = pages;
    _recount(doc);
    final local = anchor.chapter == chapter
        ? pageIndexForLocator(pages, anchor).clamp(0, pages.length - 1)
        : _pageIndex.clamp(0, pages.length - 1);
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
          _suppressPageChange = true;
          try {
            _pageController!.jumpToPage(target.clamp(0, _totalPages - 1));
          } finally {
            _suppressPageChange = false;
          }
        }
      });
    }
  }

  Widget _imageView(EpubBlock block, double maxHeight) {
    final alignment = block.centered ? Alignment.center : Alignment.centerLeft;
    final width = block.imageWidth;
    final height = block.imageHeight;
    final bytes = block.image ?? _imageSource?.read(block.imageHref);
    if (bytes == null) return const SizedBox.shrink();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth =
        (MediaQuery.sizeOf(context).width * dpr).round().clamp(160, 2400);
    final child = Image.memory(
      bytes,
      fit: BoxFit.contain,
      cacheWidth: cacheWidth,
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
                fontFamily: _readerFontFamily,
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
    final full = entry.cellRanges == null &&
        entry.text.trim() == entry.block.text.trim();
    return Padding(
      padding: EdgeInsets.only(top: entry.spacingBefore),
      child: _blockView(
        chapter,
        entry.block,
        entry.index,
        theme,
        overrideText: full ? null : entry.text,
        showTranslation: false,
        showBusy: true,
        firstFragment: entry.startsParagraph,
        sliceStart: entry.startOffset,
        paged: true,
        firstLineIndentEm: _indentEmForBlock(entry.block),
        cellRanges: entry.cellRanges,
      ),
    );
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


class _DictLine {
  const _DictLine(this.depth, this.text, this.number);

  final int depth;
  final String text;
  final int? number;
}

List<_DictLine> _parseDictText(String raw) {
  // ECDICT 只有几种换行：\n\n、\n\r、以及 \n + 若干空格。
  // - 空行（\n\n / \n\r）视为新条目；
  // - 换行后跟空格/制表符视为自动换行，交给排版，合并回上一条。
  final source = raw.replaceAll('\r', '').replaceAll('\t', '');
  final lines = <String>[];
  final buffer = StringBuffer();
  for (var i = 0; i < source.length; i++) {
    final ch = source[i];
    if (ch != '\n') {
      buffer.write(ch);
      continue;
    }
    var j = i + 1;
    while (j < source.length && (source[j] == ' ' || source[j] == '\t')) {
      j++;
    }
    if (j < source.length && source[j] == '\n') {
      // 空行：结束当前条目，并跳过第二个换行。
      lines.add(buffer.toString());
      buffer.clear();
      i = j;
      continue;
    }
    if (j > i + 1) {
      // 换行 + 空格：自动换行，合并并保留词间空格。
      if (buffer.isNotEmpty && !buffer.toString().endsWith(' ')) {
        buffer.write(' ');
      }
      i = j - 1;
      continue;
    }
    lines.add(buffer.toString());
    buffer.clear();
  }
  if (buffer.isNotEmpty) lines.add(buffer.toString());

  final result = <_DictLine>[];
  var number = 0;
  for (final line in lines) {
    final text = line.trim();
    if (text.isEmpty) continue;
    number++;
    result.add(_DictLine(0, text, number));
  }
  return result;
}

class _LookupSnapshot {
  const _LookupSnapshot({
    required this.entry,
    required this.dictionaryFound,
    required this.glossaryTerm,
    required this.favorite,
    required this.note,
    required this.headerWord,
  });

  final DictionaryEntry entry;
  final bool dictionaryFound;
  final GlossaryTerm? glossaryTerm;
  final bool favorite;
  final String note;
  final String headerWord;
}

class _WordPopup extends StatefulWidget {
  const _WordPopup({
    required this.initial,
    required this.tapPosition,
    required this.config,
    required this.tokenRules,
    required this.fontSize,
    required this.onToggleFavorite,
    required this.onEditNote,
    required this.onTranslateWord,
    required this.onAddGlossary,
    required this.initialSize,
    required this.onSizeChanged,
    required this.onLookup,
  });

  final _LookupSnapshot initial;
  final Offset tapPosition;
  final LookupMenuConfig config;
  final LookupTokenRules tokenRules;
  final double fontSize;
  final Future<bool> Function(
    DictionaryEntry entry,
    String displayWord,
    bool currentlyFavorite,
  ) onToggleFavorite;
  final Future<String> Function(DictionaryEntry entry, String currentNote)
      onEditNote;
  final Future<String> Function(String word) onTranslateWord;
  final Future<void> Function(String word) onAddGlossary;
  final Size initialSize;
  final ValueChanged<Size> onSizeChanged;
  final Future<_LookupSnapshot?> Function(String word) onLookup;

  @override
  State<_WordPopup> createState() => _WordPopupState();
}

class _WordPopupState extends State<_WordPopup> {
  late _LookupSnapshot _current = widget.initial;
  late bool _saved = _current.favorite;
  late String _note = _current.note;
  final List<_LookupSnapshot> _history = <_LookupSnapshot>[];
  Offset? _offset;
  Offset _dragStart = Offset.zero;
  Offset _offsetAtDragStart = Offset.zero;
  late Size _size = widget.initialSize;
  final Map<String, bool> _expanded = <String, bool>{};
  String _translation = '';
  bool _translating = false;
  final Map<String, TapGestureRecognizer> _wordRecognizers = {};
  final ScrollController _listScroll = ScrollController();

  @override
  void dispose() {
    for (final recognizer in _wordRecognizers.values) {
      recognizer.dispose();
    }
    _listScroll.dispose();
    super.dispose();
  }

  TapGestureRecognizer _recognizerFor(String word) {
    return _wordRecognizers.putIfAbsent(word, () {
      return TapGestureRecognizer()..onTap = () => _drillWord(word);
    });
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listScroll.hasClients) {
        _listScroll.jumpTo(0);
      }
    });
  }

  Future<void> _drillWord(String word) async {
    final next = await widget.onLookup(word);
    if (!mounted || next == null) return;
    if (next.entry.word == entry.word &&
        next.headerWord == headerWord &&
        next.glossaryTerm?.id == glossaryTerm?.id) {
      return;
    }
    _history.add(_current);
    setState(() {
      _current = next;
      _saved = next.favorite;
      _note = next.note;
      _prepareForSnapshot();
    });
    _scrollToTop();
  }

  List<InlineSpan> _clickableSpans(String text, TextStyle? style) {
    final spans = <InlineSpan>[];
    for (final tokenSpan in tokenizeDictionaryText(text, widget.tokenRules)) {
      if (!tokenSpan.clickable) {
        spans.add(TextSpan(text: tokenSpan.text));
      } else {
        spans.add(
          TextSpan(
            text: tokenSpan.text,
            style: style?.copyWith(
              decoration: TextDecoration.underline,
              decorationStyle: TextDecorationStyle.dotted,
              decorationColor: style.color?.withValues(alpha: 0.5),
            ),
            recognizer: _recognizerFor(tokenSpan.lookupText),
          ),
        );
      }
    }
    return spans;
  }

  DictionaryEntry get entry => _current.entry;
  bool get dictionaryFound => _current.dictionaryFound;
  GlossaryTerm? get glossaryTerm => _current.glossaryTerm;
  String get headerWord => _current.headerWord;

  List<String> _visibleSectionTitles() {
    final titles = <String>[];
    for (final option in widget.config.options) {
      if (!option.visible) continue;
      switch (option.key) {
        case 'chinese':
          if (_chinese.isNotEmpty) titles.add(option.title);
        case 'english':
          if (_english.isNotEmpty) titles.add(option.title);
        case 'professional':
          if (_professional.isNotEmpty) titles.add(option.title);
        case 'custom':
          if (glossaryTerm != null) titles.add(option.title);
        case 'inflection':
          if (entry.exchange.trim().isNotEmpty) titles.add(option.title);
        case 'difficulty':
          if (entry.tag.trim().isNotEmpty ||
              entry.bnc > 0 ||
              entry.frq > 0) {
            titles.add(option.title);
          }
      }
    }
    if (!dictionaryFound && glossaryTerm == null) {
      titles.add('翻译');
    }
    titles.add('笔记');
    return titles;
  }

  @override
  void initState() {
    super.initState();
    _prepareForSnapshot();
  }

  void _prepareForSnapshot() {
    _expanded.clear();
    _translation = '';
    _translating = false;
    final titles = _visibleSectionTitles();
    var expandedCount = 0;
    for (final title in titles) {
      if (title == '笔记') continue;
      if (expandedCount < widget.config.defaultExpanded) {
        _expanded[title] = true;
        expandedCount++;
      }
    }
    if (_note.trim().isNotEmpty) _expanded['笔记'] = true;
    if (!dictionaryFound && glossaryTerm == null) {
      _expanded['翻译'] = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _translate();
      });
    }
  }

  Future<void> _drillDown() async {
    final next = await widget.onLookup(headerWord);
    if (!mounted || next == null) return;
    if (next.headerWord == headerWord &&
        next.entry.word == entry.word &&
        next.glossaryTerm?.id == glossaryTerm?.id) {
      return;
    }
    _history.add(_current);
    setState(() {
      _current = next;
      _saved = next.favorite;
      _note = next.note;
      _prepareForSnapshot();
    });
  }

  void _goBackLookup() {
    if (_history.isEmpty) return;
    setState(() {
      _current = _history.removeLast();
      _saved = _current.favorite;
      _note = _current.note;
      _prepareForSnapshot();
    });
    _scrollToTop();
  }

  Future<void> _translate() async {
    setState(() => _translating = true);
    final result = await widget.onTranslateWord(headerWord);
    if (!mounted) return;
    setState(() {
      _translating = false;
      _translation = result;
      _expanded['翻译'] = true;
    });
  }

  Widget _customBody(ThemeData theme) {
    final term = glossaryTerm;
    if (term == null) return const SizedBox.shrink();
    final numberStyle = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 26,
              child: Text('1.', style: numberStyle),
            ),
            Expanded(
              child: Text(term.target, style: theme.textTheme.bodyLarge),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () => widget.onAddGlossary(headerWord),
            child: const Text('修改当前术语条目'),
          ),
        ),
      ],
    );
  }

  Widget _translateBody(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_translating)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 26,
                child: Text(
                  '1.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant
                        .withValues(alpha: 0.55),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  _translation.isEmpty ? '暂无译文' : _translation,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ],
          ),
        const SizedBox(height: 6),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: () => widget.onAddGlossary(headerWord),
            child: const Text('加入术语库'),
          ),
        ),
      ],
    );
  }

  Widget _inflectionBody(ThemeData theme) {
    const labels = <String, String>{
      'p': '过去式',
      'd': '过去分词',
      'i': '现在分词',
      '3': '第三人称单数',
      'r': '比较级',
      't': '最高级',
      's': '复数',
      '0': '原形',
    };
    final lines = <String>[];
    for (final part in entry.exchange.split('/')) {
      final idx = part.indexOf(':');
      if (idx <= 0) continue;
      final type = part.substring(0, idx);
      final form = part.substring(idx + 1);
      final label = labels[type];
      if (label == null) continue;
      lines.add('$label：$form');
    }
    return _linesWidget(
      [for (var i = 0; i < lines.length; i++) _DictLine(0, lines[i], i + 1)],
      theme,
    );
  }

  Widget _difficultyBody(ThemeData theme) {
    const tagLabels = <String, String>{
      'zk': '中考',
      'gk': '高考',
      'cet4': '四级',
      'cet6': '六级',
      'ky': '考研',
      'toefl': '托福',
      'ielts': '雅思',
      'gre': 'GRE',
    };
    final tags = entry.tag
        .split(' ')
        .where((tag) => tag.trim().isNotEmpty)
        .map((tag) => tagLabels[tag] ?? tag)
        .toList();
    final rows = <String>[
      if (tags.isNotEmpty) '考试标签：${tags.join(' / ')}',
      if (entry.bnc > 0) 'BNC 词频：第 ${entry.bnc} 位',
      if (entry.frq > 0) '当代词频：第 ${entry.frq} 位',
    ];
    return _linesWidget(
      [for (var i = 0; i < rows.length; i++) _DictLine(0, rows[i], i + 1)],
      theme,
    );
  }

  List<Widget> _buildSections(ThemeData theme) {
    final sections = <Widget>[];
    for (final option in widget.config.options) {
      if (!option.visible) continue;
      switch (option.key) {
        case 'chinese':
          sections.add(_section(
            title: option.title,
            lines: _chinese,
            theme: theme,
          ));
        case 'english':
          sections.add(_section(
            title: option.title,
            lines: _english,
            theme: theme,
          ));
        case 'professional':
          sections.add(_section(
            title: option.title,
            lines: _professional,
            theme: theme,
          ));
        case 'custom':
          if (glossaryTerm != null) {
            sections.add(_section(
              title: option.title,
              lines: const [],
              theme: theme,
              alwaysShow: true,
              customBody: _customBody(theme),
            ));
          }
        case 'inflection':
          if (entry.exchange.trim().isNotEmpty) {
            sections.add(_section(
              title: option.title,
              lines: const [],
              theme: theme,
              alwaysShow: true,
              customBody: _inflectionBody(theme),
            ));
          }
        case 'difficulty':
          if (entry.tag.trim().isNotEmpty ||
              entry.bnc > 0 ||
              entry.frq > 0) {
            sections.add(_section(
              title: option.title,
              lines: const [],
              theme: theme,
              alwaysShow: true,
              customBody: _difficultyBody(theme),
            ));
          }
      }
    }
    if (!dictionaryFound && glossaryTerm == null) {
      sections.add(_section(
        title: '翻译',
        lines: const [],
        theme: theme,
        alwaysShow: true,
        customBody: _translateBody(theme),
      ));
    }
    sections.add(_section(
      title: '笔记',
      lines: const [],
      theme: theme,
      alwaysShow: true,
      customBody: InkWell(
        onTap: _editNote,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Text(
            _note.trim().isEmpty ? '点击编辑' : _note,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: _note.trim().isEmpty ? theme.colorScheme.primary : null,
            ),
          ),
        ),
      ),
    ));
    return sections;
  }

  List<_DictLine> get _chinese => _parseDictText(
        entry.translation
            .split('\n')
            .where((line) => !line.trim().startsWith('['))
            .join('\n'),
      );

  List<_DictLine> get _english =>
      _parseDictText(entry.definition);

  List<_DictLine> get _professional => _parseDictText(
        entry.translation
            .split('\n')
            .where((line) => line.trim().startsWith('['))
            .join('\n'),
      );

  Widget _linesWidget(List<_DictLine> lines, ThemeData theme) {
    final bodyStyle = theme.textTheme.bodyLarge;
    final numberStyle = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: EdgeInsets.only(
              left: line.depth * 16,
              bottom: 5,
            ),
            child: line.depth == 0
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 26,
                        child: Text(
                          '${line.number ?? 1}.',
                          style: numberStyle,
                        ),
                      ),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: bodyStyle,
                            children: _clickableSpans(line.text, bodyStyle),
                          ),
                        ),
                      ),
                    ],
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('•  ', style: numberStyle),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: bodyStyle,
                            children: _clickableSpans(line.text, bodyStyle),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
      ],
    );
  }

  Widget _section({
    required String title,
    required List<_DictLine> lines,
    required ThemeData theme,
    Widget? customBody,
    bool alwaysShow = false,
  }) {
    if (!alwaysShow && lines.isEmpty && customBody == null) {
      return const SizedBox.shrink();
    }
    final expanded = _expanded[title] ?? false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: theme.colorScheme.surfaceContainerHigh,
          child: InkWell(
            onTap: () => setState(() => _expanded[title] = !expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  Icon(
                    expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: customBody ?? _linesWidget(lines, theme),
          ),
        const Divider(height: 1),
      ],
    );
  }

  Future<void> _editNote() async {
    final next = await widget.onEditNote(entry, _note);
    if (!mounted) return;
    setState(() {
      _note = next;
      if (_note.trim().isNotEmpty) _expanded['笔记'] = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final maxHeight = constraints.maxHeight;
        final width = _size.width.clamp(240.0, (maxWidth - 16).clamp(240.0, 420.0));
        final height = _size.height.clamp(140.0, maxHeight * 0.4);
        final maxX = maxWidth - width - 8;
        final maxY = maxHeight - height - 8;
        final gap = (widget.fontSize * 2.5).clamp(40.0, 120.0);
        final initial = _offset ??
            () {
              final estimate = height.clamp(220.0, maxHeight * 0.6);
              final top = widget.tapPosition.dy < maxHeight / 2
                  ? widget.tapPosition.dy + gap
                  : widget.tapPosition.dy - estimate - gap;
              final left = widget.tapPosition.dx - width / 2;
              return Offset(
                left.clamp(8.0, maxX < 8 ? 8.0 : maxX),
                top.clamp(8.0, maxY < 8 ? 8.0 : maxY),
              );
            }();
        _offset ??= initial;
        final offset = Offset(
          _offset!.dx.clamp(8.0, maxX < 8 ? 8.0 : maxX),
          _offset!.dy.clamp(8.0, maxY < 8 ? 8.0 : maxY),
        );

        return Stack(
          children: [
            Positioned(
              left: offset.dx,
              top: offset.dy,
              width: width,
              height: height,
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.10),
                      blurRadius: 6,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    children: [
                      Column(
                        children: [
                          GestureDetector(
                            onPanStart: (details) {
                              _dragStart = details.globalPosition;
                              _offsetAtDragStart = offset;
                            },
                            onPanUpdate: (details) {
                              final next = _offsetAtDragStart +
                                  (details.globalPosition - _dragStart);
                              setState(() => _offset = next);
                            },
                            child: Container(
                              color: theme.colorScheme.surfaceContainerHighest,
                              padding:
                                  const EdgeInsets.fromLTRB(12, 8, 8, 8),
                              child: Row(
                                children: [
                                  if (_history.isNotEmpty)
                                    IconButton(
                                      tooltip: '返回上一层',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: _goBackLookup,
                                      icon: const Icon(Icons.arrow_back, size: 20),
                                    ),
                                  Expanded(
                                    child: InkWell(
                                      onTap: _drillDown,
                                      child: Text(
                                        headerWord,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.headlineSmall
                                            ?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                  if (entry.phonetic.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: Text(
                                        '/${entry.phonetic}/',
                                        style:
                                            theme.textTheme.bodyMedium?.copyWith(
                                          color: theme
                                              .colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  IconButton(
                                    visualDensity: VisualDensity.compact,
                                    onPressed: () async {
                                      final next = await widget
                                          .onToggleFavorite(entry, headerWord, _saved);
                                      if (mounted) {
                                        setState(() => _saved = next);
                                      }
                                    },
                                    icon: Icon(
                                      _saved
                                          ? Icons.bookmark
                                          : Icons.bookmark_border,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: ListView(
                              controller: _listScroll,
                              padding: const EdgeInsets.only(bottom: 38),
                              children: _buildSections(theme),
                            ),
                          ),
                        ],
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (details) {
                            setState(() {
                              _size = Size(
                                (_size.width + details.delta.dx)
                                    .clamp(240.0, 420.0),
                                (_size.height + details.delta.dy)
                                    .clamp(140.0, maxHeight * 0.4),
                              );
                            });
                          },
                          onPanEnd: (_) => widget.onSizeChanged(_size),
                          child: Padding(
                            padding: const EdgeInsets.all(6),
                            child: Icon(
                              Icons.open_in_full,
                              size: 16,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _WordHighlightPainter extends CustomPainter {
  _WordHighlightPainter({required this.rects, required this.color});

  final List<Rect> rects;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final rect in rects) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WordHighlightPainter oldDelegate) =>
      oldDelegate.rects != rects || oldDelegate.color != color;
}
