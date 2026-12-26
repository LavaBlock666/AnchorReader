import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show BoxHeightStyle;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../app/palette.dart';
import '../../app/theme.dart';
import '../../core/widgets/app_section_tab_bar.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/fixed_viewport.dart';
import '../../core/widgets/smooth_scroll_behavior.dart';
import '../../data/models/shelf_book.dart';
import '../../data/repositories/book_edit_overlay_store.dart';
import '../../data/repositories/book_repository.dart';
import '../../data/repositories/reader_annotation_repository.dart';
import '../../data/services/system/custom_font_service.dart';
import '../../data/services/epub/epub_document_cache.dart';
import '../../data/services/epub/epub_parser_service.dart';
import '../../data/services/dictionary/dictionary_service.dart';
import '../../data/services/dictionary/lookup_token_rules_store.dart';
import '../../data/services/system/system_status_service.dart';
import '../../data/services/translation/translation_service.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../data/repositories/post_replace_repository.dart';
import '../../data/repositories/word_favorites_repository.dart';
import '../glossary/translation_preferences_tab_panel.dart';
import '../favorites/word_note_page.dart';
import '../settings/custom_theme_editor_page.dart';
import '../settings/font_picker_widgets.dart';
import '../settings/prompt_template_editor_page.dart';
import '../settings/reader_settings_widgets.dart';
import '../settings/translation_debug_log_page.dart';
import '../settings/typography_controls.dart';
import '../../data/services/translation/translation_queue.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_matcher.dart';
import '../../domain/glossary/term_type.dart';
import '../../domain/reader/translation/auto_translate_scope.dart';
import '../../domain/reader/typography/block_typography.dart';
import '../../domain/reader/epub/book_edit_overlay.dart';
import '../../domain/reader/navigation/bookmark_target.dart';
import '../../domain/reader/epub/epub_document.dart';
import '../../domain/reader/typography/first_line_indent.dart';
import '../../domain/reader/typography/font_config.dart';
import '../../domain/reader/typography/forced_hyphenation.dart';
import '../../domain/reader/typography/hyphenator.dart';
import '../../domain/reader/typography/image_layout.dart';
import '../../domain/reader/epub/inline_link_filter.dart';
import '../../domain/reader/navigation/annotation_remap.dart';
import '../../domain/reader/epub/paragraph_repair.dart';
import '../../domain/reader/translation/translation_remap.dart';
import '../../domain/reader/interaction/reader_interaction.dart';
import 'image_preview_page.dart';
import 'paragraph_editor_page.dart';
import '../../domain/reader/typography/reader_preferences.dart';
import '../../domain/reader/interaction/reader_tap_hit.dart';
import '../../domain/reader/interaction/lookup_menu.dart';
import '../../domain/reader/interaction/lookup_token_rules.dart';
import '../../domain/translation/inline_format_tags.dart';
import '../../domain/translation/model_runtime_config.dart';
import '../../domain/translation/post_replace_rules.dart';
import '../../domain/translation/prompt_builder.dart';
import '../../domain/translation/sentence_splitter.dart';
import '../../domain/translation/translation_options_config.dart';
import '../../domain/translation/translation_result.dart';
import '../../domain/reader/interaction/non_paragraph_lookup.dart';
import '../../domain/reader/navigation/reader_annotations.dart';
import '../../domain/reader/navigation/reading_notes_codec.dart';
import '../../domain/reader/typography/reader_display_config.dart';
import '../../domain/reader/navigation/reading_locator.dart';
import '../../domain/reader/navigation/scroll_chapter_progress.dart';
import '../../domain/reader/navigation/scroll_jitter_filter.dart';
import '../../domain/reader/navigation/scroll_stability.dart';
import '../../domain/reader/interaction/text_selection_range.dart';
import '../../domain/reader/epub/toc_helper.dart';
import '../../domain/reader/translation/translation_block_style.dart';
import '../../domain/reader/translation/translation_rich_text.dart';
import '../../domain/reader/translation/translation_typography.dart';
import '../../domain/reader/typography/typography_settings.dart';
import '../../domain/reader/typography/visible_hyphenation.dart';
import '../../domain/theme/app_theme_config.dart';
import '../glossary/glossary_page.dart';
import '../glossary/glossary_term_editor_dialog.dart';
import 'chapter_paginator.dart';
import 'book_search_drawer.dart';
import 'selection_action_bar.dart';
import '../../domain/reader/navigation/book_quick_jump.dart';
import '../../domain/reader/navigation/book_search.dart';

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
    this.postReplaceRepository,
    this.annotationRepository,
    this.tokenRulesStore,
    this.customFontService,
    required this.initialFontSize,
    required this.initialVerticalScroll,
  });

  final ShelfBook book;
  final BookRepository repository;
  final TranslationService translationService;
  final DictionaryService dictionaryService;
  final WordFavoritesRepository favoritesRepository;
  final GlossaryRepository glossaryRepository;
  final PostReplaceRepository? postReplaceRepository;
  final ReaderAnnotationRepository? annotationRepository;
  final LookupTokenRulesStore? tokenRulesStore;
  final CustomFontService? customFontService;
  final double initialFontSize;
  final bool initialVerticalScroll;

  @override
  State<CanvasReaderPage> createState() => _CanvasReaderPageState();
}

class _CanvasReaderPageState extends State<CanvasReaderPage>
    with WidgetsBindingObserver {
  final _paginator = const ChapterPaginator();
  final _translations = <String, String>{};
  final _sentenceTranslations = <String, List<String>>{};
  final _deferredTranslations = <String, String>{};
  final _deferredSentenceTranslations = <String, List<String>>{};
  final _streamingKeys = <String>{};
  final _streamingProgress = <String, ({int done, int total})>{};
  final _busy = <String>{};
  final _pending = <String>{};
  final _linkRecognizers = <String, TapGestureRecognizer>{};
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  EpubDocument? _doc;
  EpubImageSource? _imageSource;
  String? _error;
  late double _fontSize;
  late bool _verticalScroll;
  late String _bookTitle = widget.book.title;
  late String _bookAuthor = widget.book.author;
  String _chapterTitle = '';
  Timer? _saveThrottle;
  Timer? _toolbarTimer;
  ReaderGestures _gestures = ReaderGestures.defaults();
  double _toolbarHideSeconds = 3;
  bool _volumePaging = true;
  bool _edgePaging = true;
  bool _edgeLeftNext = false;
  bool _quickLookup = true;
  bool _suppressShortLinks = true;
  bool _advancedMode = false;
  bool _translationDebugButton = false;
  bool _settingsSheetOpen = false;
  VoidCallback? _settingsSheetSetState;
  ModelRuntimeConfig _modelRuntimeConfig = ModelRuntimeConfig.defaults;
  bool _paragraphRepairEnabled = false;
  int _paragraphRepairMergedCount = 0;
  EpubDocument? _rawDoc;
  BookEditOverlay? _activeOverlay;
  final BookEditOverlayStore _overlayStore = BookEditOverlayStore();
  bool _readyToSave = false;
  bool _interactionLoaded = false;
  bool _progressLoaded = false;
  final ItemScrollController _itemScrollController = ItemScrollController();
  final ScrollOffsetController _scrollOffsetController =
      ScrollOffsetController();
  final ItemPositionsListener _itemPositionsListener =
      ItemPositionsListener.create();
  late List<int> _chapterStart;
  int _totalBlocks = 0;
  int? _jumpIndex;
  double _jumpAlignment = 0.0;
  int _jumpToken = 0;
  int? _pendingScrollVerifyToken;
  int? _pendingScrollVerifyIndex;
  double _pendingScrollVerifyAlignment = 0.0;
  ScrollProgressIndex? _scrollProgressIndex;
  final Map<String, bool> _tocLikeChapterByHref = <String, bool>{};
  double _lastScrollViewportWidth = 0;
  double _lastScrollViewportHeight = 0;
  String _themeId = defaultThemeId;
  CustomThemeConfig _customTheme = CustomThemeConfig.defaults;
  String _uiFontId = AppFontCatalog.systemId;
  double _uiFontScale = ReaderPreferences.defaultUiFontScale;
  List<CustomFontEntry> _customFonts = const <CustomFontEntry>[];
  AnchorColors? _cachedReaderColors;
  String? _cachedReaderUiFontFamily;
  ThemeData? _cachedReaderTheme;
  TranslationBlockStyle _translationBlockStyle = TranslationBlockStyle.quote;
  TranslationTypographyConfig _translationTypography =
      TranslationTypographyConfig.defaults;
  TranslationOptionsConfig _translationOptions =
      TranslationOptionsConfig.defaults;
  List<GlossaryTerm> _bookGlossaryTerms = const <GlossaryTerm>[];
  PostReplaceBundle _postReplaceBundle = PostReplaceBundle.empty;
  int _glossaryVersion = 0;
  final TranslationRenderCache _translationRenderCache =
      TranslationRenderCache();
  StreamSubscription<ReaderPreferences>? _prefsSub;
  StreamSubscription<List<GlossaryTerm>>? _glossarySub;
  StreamSubscription<PostReplaceBundle>? _postReplaceSub;
  String _doubleTapAction = 'translate';
  StatusBarMode _statusBarMode = StatusBarMode.native;
  TopInfoPlacement _topInfoPlacement = TopInfoPlacement.pageTop;
  BottomInfoLayout _bottomInfoLayout = BottomInfoLayout.centered;
  ScrollInfoMode _scrollInfoMode = ScrollInfoMode.hidden;
  final _systemStatusService = const SystemStatusService();
  final ValueNotifier<SystemStatusSnapshot> _systemStatus =
      ValueNotifier<SystemStatusSnapshot>(
    SystemStatusSnapshot(
      timeText: SystemStatusService.formatTime(DateTime.now()),
      batteryLevel: -1,
      charging: false,
    ),
  );
  Timer? _systemStatusTimer;
  final ScrollJitterFilter _scrollJitterFilter = ScrollJitterFilter();
  int _lastScrollMetricsMs = 0;
  bool _scrollDragging = false;
  final ValueNotifier<({double chapterRemainPct, double totalPct})>
      _scrollProgress =
      ValueNotifier<({double chapterRemainPct, double totalPct})>(
    (chapterRemainPct: 100.0, totalPct: 0.0),
  );
  final ValueNotifier<({int chapter, int block})?> _activeScrollBookmarkTarget =
      ValueNotifier<({int chapter, int block})?>(null);
  TextHighlight? _activeHighlightMenu;
  List<Rect> _highlightMenuAnchorRects = const <Rect>[];
  bool _highlightColorDropdownOpen = false;
  List<TextHighlight> _highlights = const <TextHighlight>[];
  List<ReaderBookmark> _bookmarks = const <ReaderBookmark>[];
  HighlightColor _defaultHighlightColor = HighlightColor.amber;
  StreamSubscription<List<TextHighlight>>? _highlightsSub;
  StreamSubscription<List<ReaderBookmark>>? _bookmarksSub;
  int _drawerTab = 0;
  bool _hideTranslations = false;
  bool _translationMode = false;
  int _translationQueueSize = ReaderPreferences.defaultTranslationQueueSize;
  bool _refillScheduled = false;
  final Set<String> _autoInFlight = <String>{};
  final Set<String> _retranslateBusy = <String>{};
  final Set<String> _retranslateSentenceBusy = <String>{};
  final Map<String, ValueNotifier<int>> _blockVersionNotifiers =
      <String, ValueNotifier<int>>{};
  Timer? _autoRepaginateTimer;
  int _lastTranslationErrorAt = 0;
  bool _appLifecyclePaused = false;
  bool _switchingViewMode = false;
  Timer? _resizeDebounceTimer;
  Timer? _resumeRefillTimer;
  Size? _lastViewportSize;
  final Map<String, Timer> _busyDelayTimers = <String, Timer>{};
  String? _lastClickedHighlightId;
  ({int chapter, int block})? _lastClickedHighlightAnchor;
  final GlobalKey _stackKey = GlobalKey();
  final SelectableRegionRegistry _bodyRegistry = SelectableRegionRegistry();
  ReaderSelectionEndpoint? _activeDragAnchor;
  ReaderSelectionEndpoint? _activeDragRawFocus;
  ReaderTextSelection? _dragSelection;
  ReaderTextSelection? _lookupHighlightSelection;
  ReaderTextSelection? _searchHighlightSelection;
  List<Rect> _barAnchorRects = const <Rect>[];
  Rect? _startHandleRect;
  Rect? _endHandleRect;
  Rect? _lastStartHandleRect;
  Rect? _lastEndHandleRect;
  bool _draggingHandle = false;
  bool? _draggingHandleSlotIsStart;
  ReaderSelectionEndpoint? _handleFixedAnchor;
  int? _selectionOverlayPageIndex;
  final ValueNotifier<double> _pageScrollOffset = ValueNotifier<double>(0.0);
  final ValueNotifier<double> _scrollVisualShiftY = ValueNotifier<double>(0.0);
  int _activePointerCount = 0;
  Offset? _lookupPinnedOffset;
  bool _selectionBarVisible = false;
  bool _selectionBarRefreshScheduled = false;
  Offset? _lastBodyDragGlobal;
  Timer? _edgeAutoScrollTimer;
  Timer? _edgePageTurnTimer;
  int _edgePageDirection = 0;
  _LookupSnapshot? _activeLookupSnapshot;
  Offset _activeLookupTapPosition = Offset.zero;
  LookupMenuConfig _lookupMenus = LookupMenuConfig.initial();
  TypographySettings _typography = TypographySettings.defaults;
  Hyphenator? _hyphenator;
  Size _lookupSize = const Size(340, 320);
  double _brightness = -1;
  bool _toolbarVisible = true;
  bool _quickJumpVisible = false;
  bool _quickJumpDragging = false;
  double? _quickJumpDraftProgress;
  double? _quickJumpSettlingFraction;
  int? _quickJumpSettlingToken;
  final QuickJumpHistory<ReadingLocator> _quickJumpHistory =
      QuickJumpHistory<ReadingLocator>();
  final FocusNode _searchBarFocusNode = FocusNode();
  bool _searchDrawerOpen = false;
  bool _searchSessionActive = false;
  String _searchQuery = '';
  List<BookSearchMatch> _searchMatches = const <BookSearchMatch>[];
  List<BookSearchChapterGroup> _searchGroups =
      const <BookSearchChapterGroup>[];
  bool _searchTruncated = false;
  int _searchActiveIndex = -1;
  ReadingLocator? _searchOriginLocator;
  Timer? _searchDebounce;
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
  final Set<int> _deferredPrefetch = {};

  int _chapterIndex = 0;
  int _pageIndex = 0;
  PageController? _pageController;
  bool _tocOpen = false;
  int? _pinnedTocIndex;
  Map<int, List<ChapterPage>> _pageCache = {};
  final Map<int, int> _chapterPageCounts = {};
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
    unawaited(_load());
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
    _itemPositionsListener.itemPositions.addListener(_onScrollPositionsChanged);
    unawaited(_loadKeepTogether());
    unawaited(widget.tokenRulesStore?.load());
    widget.translationService.onReaderEntered(triggerPreload: false);
    _prefsSub = widget.repository.watchReaderPreferences().listen((prefs) {
      if (!mounted) return;
      final statusChanged = prefs.statusBarMode != _statusBarMode;
      final themeChanged =
          prefs.themeId != _themeId || prefs.customTheme != _customTheme;
      final fontChanged = prefs.uiFontId != _uiFontId ||
          !listEquals(prefs.customFonts, _customFonts);
      final uiFontScaleChanged = prefs.uiFontScale != _uiFontScale;
      final fontSizeChanged = prefs.fontSize != _fontSize;
      final typographyChanged = prefs.typography != _typography;
      final flowChanged = prefs.verticalScroll != _verticalScroll;
      final keepTogetherChanged =
          prefs.keepTranslationTogether != _keepTogether;
      final volumePagingChanged = prefs.volumePaging != _volumePaging;
      final edgePagingChanged = prefs.edgePaging != _edgePaging;
      final edgeLeftNextChanged = prefs.edgeLeftNext != _edgeLeftNext;
      final toolbarHideChanged = prefs.toolbarHideSeconds != _toolbarHideSeconds;
      final quickLookupChanged = prefs.quickLookup != _quickLookup;
      final brightnessChanged = prefs.brightness != _brightness;
      final translationModeChanged = prefs.translationMode != _translationMode;
      final hideTranslationsChanged =
          prefs.hideTranslations != _hideTranslations;
      final doubleTapChanged = prefs.doubleTapAction != _doubleTapAction;
      final queueSizeChanged =
          prefs.translationQueueSize != _translationQueueSize;
      final trFontOrItalicChanged =
          prefs.translationTypography.fontId != _translationTypography.fontId ||
              prefs.translationTypography.italicMode !=
                  _translationTypography.italicMode;
      final linksChanged = prefs.suppressShortLinks != _suppressShortLinks;
      final advChanged = prefs.advancedMode != _advancedMode;
      final debugBtnChanged =
          prefs.translationDebugButton != _translationDebugButton;
      final defaultHighlightChanged =
          prefs.defaultHighlightColor != _defaultHighlightColor;
      final runtimeChanged = prefs.modelRuntimeConfig != _modelRuntimeConfig;
      final optionsChanged = prefs.translationOptions != _translationOptions;
      final lookupMenusChanged = prefs.lookupMenus != _lookupMenus;
      final interleaveChanged = prefs.translationOptions.sentenceInterleaveDisplay !=
              _translationOptions.sentenceInterleaveDisplay ||
          (prefs.translationOptions.sentenceInterleaveDisplay &&
              prefs.translationOptions.sentenceMergeMode !=
                  _translationOptions.sentenceMergeMode);
      if (!themeChanged &&
          !fontChanged &&
          !uiFontScaleChanged &&
          !fontSizeChanged &&
          !typographyChanged &&
          !flowChanged &&
          !keepTogetherChanged &&
          !volumePagingChanged &&
          !edgePagingChanged &&
          !edgeLeftNextChanged &&
          !toolbarHideChanged &&
          !quickLookupChanged &&
          !brightnessChanged &&
          !translationModeChanged &&
          !hideTranslationsChanged &&
          !doubleTapChanged &&
          !queueSizeChanged &&
          prefs.translationBlockStyle == _translationBlockStyle &&
          prefs.translationTypography == _translationTypography &&
          !statusChanged &&
          !linksChanged &&
          !advChanged &&
          !debugBtnChanged &&
          !defaultHighlightChanged &&
          !runtimeChanged &&
          !optionsChanged &&
          !lookupMenusChanged &&
          prefs.topInfoPlacement == _topInfoPlacement &&
          prefs.bottomInfoLayout == _bottomInfoLayout &&
          prefs.scrollInfoMode == _scrollInfoMode) {
        return;
      }
      if (runtimeChanged) {
        widget.translationService.updateRuntimeConfig(prefs.modelRuntimeConfig);
      }
      if (optionsChanged) {
        widget.translationService.updateOptionsConfig(prefs.translationOptions);
      }
      if (prefs.translationTypography.inheritSourceFormat !=
          _translationTypography.inheritSourceFormat) {
        widget.translationService.updateInheritSourceFormat(
          prefs.translationTypography.inheritSourceFormat,
        );
      }
      final bodyFontMetaChanged =
          prefs.typography.fontId != _typography.fontId ||
              prefs.typography.fontWeight != _typography.fontWeight;
      if (flowChanged) {
        _pendingLocator = _settingsAnchorLocator ?? _captureLocator();
        _pendingScrollOriginFraction = 0.0;
      }
      setState(() {
        _themeId = prefs.themeId;
        _customTheme = prefs.customTheme;
        _uiFontId = prefs.uiFontId;
        _uiFontScale = prefs.uiFontScale;
        _customFonts = prefs.customFonts;
        _fontSize = prefs.fontSize;
        _typography = prefs.typography;
        _verticalScroll = prefs.verticalScroll;
        _keepTogether = prefs.keepTranslationTogether;
        _volumePaging = prefs.volumePaging;
        _edgePaging = prefs.edgePaging;
        _edgeLeftNext = prefs.edgeLeftNext;
        _toolbarHideSeconds = prefs.toolbarHideSeconds;
        _quickLookup = prefs.quickLookup;
        _brightness = prefs.brightness;
        _translationMode = prefs.translationMode;
        _hideTranslations = prefs.hideTranslations;
        _doubleTapAction = prefs.doubleTapAction;
        _translationQueueSize = prefs.translationQueueSize;
        _translationBlockStyle = prefs.translationBlockStyle;
        _translationTypography = prefs.translationTypography;
        _statusBarMode = prefs.statusBarMode;
        _topInfoPlacement = prefs.topInfoPlacement;
        _bottomInfoLayout = prefs.bottomInfoLayout;
        _scrollInfoMode = prefs.scrollInfoMode;
        _suppressShortLinks = prefs.suppressShortLinks;
        _advancedMode = prefs.advancedMode;
        _translationDebugButton = prefs.translationDebugButton;
        _defaultHighlightColor = prefs.defaultHighlightColor;
        _modelRuntimeConfig = prefs.modelRuntimeConfig;
        _translationOptions = prefs.translationOptions;
        _lookupMenus = prefs.lookupMenus;
        if ((interleaveChanged ||
                fontChanged ||
                fontSizeChanged ||
                typographyChanged ||
                keepTogetherChanged ||
                hideTranslationsChanged ||
                flowChanged ||
                trFontOrItalicChanged) &&
            !_verticalScroll) {
          _pagingRevision = -1;
        }
      });
      if (bodyFontMetaChanged) {
        _scheduleSelectionBarRefresh();
      }
      if (themeChanged) {
        _syncPersistentHighlights();
      }
      if (statusChanged) {
        _applySystemUiMode();
      }
      if (volumePagingChanged || flowChanged) {
        _syncVolumeKeys();
      }
      if (toolbarHideChanged) {
        _resetToolbarTimer();
      }
      if (brightnessChanged) {
        if (prefs.brightness < 0) {
          unawaited(_restoreBrightness());
        } else {
          unawaited(_setBrightness(prefs.brightness));
        }
      }
      if (queueSizeChanged || runtimeChanged) {
        _pruneDistantTranslationTasks();
        if (_translationMode && !_isAutoTranslationSuppressed) {
          _scheduleQueueRefill();
        }
      }
      if (typographyChanged &&
          prefs.typography.hyphenation &&
          _hyphenator == null) {
        _ensureHyphenatorLoaded();
      }
      if (translationModeChanged) {
        _pruneDistantTranslationTasks();
        if (!_translationMode) {
          _cancelAutoBusyIndicators();
          widget.translationService.cancelPending(abortActive: false);
        } else if (!_isAutoTranslationSuppressed) {
          _scheduleQueueRefill();
        }
      }
      _settingsSheetSetState?.call();
    });
    _highlightsSub = widget.annotationRepository
        ?.watchHighlightsForBook(widget.book.id)
        .listen((items) {
      if (!mounted) return;
      setState(() => _highlights = items);
      _syncPersistentHighlights();
    });
    _bookmarksSub = widget.annotationRepository
        ?.watchBookmarksForBook(widget.book.id)
        .listen((items) {
      if (!mounted) return;
      setState(() => _bookmarks = items);
    });
    _glossarySub = widget.glossaryRepository
        .watchForBook(widget.book.id)
        .listen((items) {
      if (!mounted) return;
      _translationRenderCache.clearRichLayouts();
      setState(() {
        _bookGlossaryTerms = items;
        _glossaryVersion++;
        if (!_verticalScroll &&
            _translationOptions.sentenceInterleaveDisplay &&
            _pageCache.isNotEmpty) {
          _pagingEpoch++;
          _pageCache = {};
          _chapterPageCounts.clear();
        }
      });
    });
    _postReplaceSub = widget.postReplaceRepository
        ?.watchForBook(
          widget.book.id,
          collectionId: widget.book.collectionId,
        )
        .listen((bundle) {
      if (!mounted) return;
      _translationRenderCache.clearRichLayouts();
      setState(() {
        _postReplaceBundle = bundle;
      });
    });
  }

  void _onScrollPositionsChanged() {
    if (_verticalScroll && _doc != null) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (!_scrollDragging || nowMs - _lastScrollMetricsMs >= 80) {
        _lastScrollMetricsMs = nowMs;
        _updateScrollProgress();
        _updateScrollBookmarkTarget();
      }
    }
    if (!_verticalScroll || _dragSelection == null || _isActivelySelecting) {
      return;
    }
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    final sel = _dragSelection!;
    final startBlock = sel.first.order ~/ 256;
    final endBlock = sel.last.order ~/ 256;
    var startVisible = false;
    var endVisible = false;
    var anyVisible = false;
    for (final p in positions) {
      if (p.index == startBlock) startVisible = true;
      if (p.index == endBlock) endVisible = true;
      if (p.index >= startBlock && p.index <= endBlock) anyVisible = true;
    }
    if ((_barAnchorRects.isEmpty && anyVisible) ||
        (_startHandleRect == null && startVisible) ||
        (_endHandleRect == null && endVisible)) {
      _scheduleSelectionBarRefresh();
    }
  }

  void _cancelAutoBusyIndicators() {
    final keysToDrop = <String>[];
    for (final entry in _busyDelayTimers.entries) {
      entry.value.cancel();
      keysToDrop.add(entry.key);
    }
    _busyDelayTimers.clear();
    var changed = false;
    for (final k in keysToDrop) {
      if (_pending.remove(k)) changed = true;
      if (_busy.remove(k)) changed = true;
    }
    if (changed && mounted) {
      for (final k in keysToDrop) {
        _notifyBlockState(k);
      }
    }
  }

  void _clearLastClickedHighlightIfFar(int chapter, int block) {
    final anchor = _lastClickedHighlightAnchor;
    if (anchor == null) return;
    if (anchor.chapter != chapter || (anchor.block - block).abs() > 3) {
      _lastClickedHighlightId = null;
      _lastClickedHighlightAnchor = null;
    }
  }

  bool get _isAutoTranslationSuppressed =>
      _tocOpen ||
      _searchDrawerOpen ||
      _settingsSheetOpen ||
      _appLifecyclePaused ||
      _switchingViewMode;

  ({double left, double right}) _effectiveHorizontalMargins(
    double viewportWidth,
  ) {
    final rawLeft = _typography.marginLeft;
    final rawRight = _typography.marginRight;
    final total = rawLeft + rawRight;
    if (viewportWidth >= 340 || total <= 0) {
      return (left: rawLeft, right: rawRight);
    }
    final minContent = math.min(viewportWidth, math.max(160.0, viewportWidth * 0.78));
    final maxTotal = math.max(0.0, viewportWidth - minContent);
    if (total <= maxTotal) return (left: rawLeft, right: rawRight);
    final scale = maxTotal / total;
    return (left: rawLeft * scale, right: rawRight * scale);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _appLifecyclePaused = true;
      _resumeRefillTimer?.cancel();
      _resumeRefillTimer = null;
      _cancelAutoBusyIndicators();
      widget.translationService.setAppBackgrounded(true);
      if (state == AppLifecycleState.paused) {
        unawaited(_savePosition());
      }
    } else if (state == AppLifecycleState.resumed) {
      _appLifecyclePaused = false;
      widget.translationService.setAppBackgrounded(false);
      if (_brightness >= 0) unawaited(_setBrightness(_brightness));
      unawaited(widget.tokenRulesStore?.load());
      if (_translationMode) {
        _resumeRefillTimer?.cancel();
        _resumeRefillTimer = Timer(const Duration(milliseconds: 160), () {
          if (mounted && _translationMode && !_isAutoTranslationSuppressed) {
            _scheduleQueueRefill();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _prefsSub?.cancel();
    _highlightsSub?.cancel();
    _bookmarksSub?.cancel();
    _glossarySub?.cancel();
    _postReplaceSub?.cancel();
    _searchDebounce?.cancel();
    _searchBarFocusNode.dispose();
    _systemStatusTimer?.cancel();
    _systemStatus.dispose();
    _scrollProgress.dispose();
    _activeScrollBookmarkTarget.dispose();
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).catchError(
        (_) {},
      ),
    );
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    _toolbarTimer?.cancel();
    _tapTimer?.cancel();
    _autoRepaginateTimer?.cancel();
    _resizeDebounceTimer?.cancel();
    _resumeRefillTimer?.cancel();
    for (final timer in _busyDelayTimers.values) {
      timer.cancel();
    }
    _busyDelayTimers.clear();
    _edgeAutoScrollTimer?.cancel();
    _edgePageTurnTimer?.cancel();
    _itemPositionsListener.itemPositions.removeListener(_onScrollPositionsChanged);
    _pageScrollOffset.dispose();
    _scrollVisualShiftY.dispose();
    _bodyRegistry.dispose();
    unawaited(_keysChannel.invokeMethod('setVolumeEnabled', false));
    _keysChannel.setMethodCallHandler(null);
    unawaited(_restoreBrightness());
    _saveThrottle?.cancel();
    widget.translationService.setAutoTranslationPaused(false);
    widget.translationService.cancelPending(abortActive: true);
    widget.translationService.onReaderExited();
    unawaited(_savePosition());
    _pageController?.dispose();
    for (final notifier in _blockVersionNotifiers.values) {
      notifier.dispose();
    }
    _blockVersionNotifiers.clear();
    for (final recognizer in _linkRecognizers.values) {
      recognizer.dispose();
    }
    _linkRecognizers.clear();
    super.dispose();
  }

  String _resolveChapterTitle(EpubDocument doc, int chapter, int block) =>
      resolveLogicalChapterTitleForLocation(doc, chapter, block);

  void _remapAndPersistAnnotations(EpubDocument oldDoc, EpubDocument newDoc) {
    if (_highlights.isEmpty && _bookmarks.isEmpty) return;
    final remapped = computeAnnotationRemapUpdates(
      oldDoc: oldDoc,
      newDoc: newDoc,
      highlights: _highlights,
      bookmarks: _bookmarks,
    );
    if (remapped.highlightUpdates.isNotEmpty) {
      final byId = <String, HighlightAnchorUpdate>{
        for (final u in remapped.highlightUpdates) u.id: u,
      };
      _highlights = [
        for (final h in _highlights)
          if (byId[h.id] case final u?)
            TextHighlight(
              id: h.id,
              bookId: h.bookId,
              chapter: u.chapter,
              startBlock: u.startBlock,
              startOffset: u.startOffset,
              endBlock: u.endBlock,
              endOffset: u.endOffset,
              selectedText: h.selectedText,
              note: h.note,
              color: h.color,
              chapterTitle: u.chapterTitle,
              noteId: h.noteId,
              createdAt: h.createdAt,
              updatedAt: h.updatedAt,
            )
          else
            h,
      ];
      unawaited(
        widget.annotationRepository?.batchUpdateHighlightAnchors(
          remapped.highlightUpdates,
        ),
      );
    }
    if (remapped.bookmarkUpdates.isNotEmpty) {
      final byId = <String, BookmarkAnchorUpdate>{
        for (final u in remapped.bookmarkUpdates) u.id: u,
      };
      _bookmarks = [
        for (final b in _bookmarks)
          if (byId[b.id] case final u?)
            ReaderBookmark(
              id: b.id,
              bookId: b.bookId,
              chapter: u.chapter,
              block: u.block,
              offset: u.offset,
              chapterTitle: u.chapterTitle,
              excerpt: b.excerpt,
              progress: b.progress,
              createdAt: b.createdAt,
            )
          else
            b,
      ];
      unawaited(
        widget.annotationRepository?.batchUpdateBookmarkAnchors(
          remapped.bookmarkUpdates,
        ),
      );
    }
  }

  int _currentTocIndexForReader(EpubDocument doc) {
    final pinned = _pinnedTocIndex;
    if (pinned != null &&
        pinned >= 0 &&
        pinned < doc.toc.length &&
        doc.toc[pinned].chapter == _chapterIndex) {
      return pinned;
    }
    var ch = _chapterIndex;
    var blk = 0;
    if (_verticalScroll && _doc != null) {
      final loc = _captureScrollLocator(originFraction: 0.0);
      ch = loc.chapter;
      blk = loc.block;
    } else if (!_verticalScroll) {
      final pages = _pageCache[_chapterIndex];
      if (pages != null && _pageIndex >= 0 && _pageIndex < pages.length) {
        blk = pages[_pageIndex].firstBlock;
      }
    }
    return activeTocIndex(doc: doc, currentChapter: ch, currentBlock: blk);
  }

  EpubDocument _rebuildEffectiveDocument(
    EpubDocument rawDoc, {
    ReadingLocator? preserveLocator,
  }) {
    final oldDoc = _doc;
    var effectiveDoc = rawDoc;
    var mergedCount = 0;
    if (_paragraphRepairEnabled) {
      final repaired = EpubParagraphRepairPass.repairDocument(rawDoc);
      mergedCount = repaired.mergedCount;
      if (repaired.chapters != rawDoc.chapters) {
        effectiveDoc = EpubDocument(
          title: rawDoc.title,
          author: rawDoc.author,
          chapters: repaired.chapters,
          toc: rawDoc.toc,
          aliases: rawDoc.aliases,
        );
      }
    }
    final overlay = _activeOverlay;
    if (overlay != null && !overlay.isEmpty) {
      effectiveDoc = overlay.applyToDocument(effectiveDoc);
    }
    if (oldDoc != null) {
      final changedChapters = remapDocumentTranslationMaps(
        oldDoc: oldDoc,
        newDoc: effectiveDoc,
        translations: _translations,
        sentenceTranslations: _sentenceTranslations,
        deferredTranslations: _deferredTranslations,
        deferredSentenceTranslations: _deferredSentenceTranslations,
      );
      _remapAndPersistAnnotations(oldDoc, effectiveDoc);
      if (changedChapters.isNotEmpty) {
        widget.translationService.cancelPending(abortActive: true);
        _autoInFlight.clear();
        _busy.clear();
        _pending.clear();
        _retranslateBusy.clear();
        _retranslateSentenceBusy.clear();
        _streamingKeys.clear();
        _streamingProgress.clear();
        for (final notifier in _blockVersionNotifiers.values) {
          notifier.value++;
        }
      }
    }
    _translationRenderCache.clearAll();

    final starts = <int>[0];
    var acc = 0;
    for (final chapter in effectiveDoc.chapters) {
      acc += chapter.blocks.length;
      starts.add(acc);
    }
    _chapterStart = starts;
    _totalBlocks = acc;
    _scrollProgressIndex = ScrollProgressIndex.fromDocument(effectiveDoc, starts);
    _tocLikeChapterByHref.clear();
    for (final chapter in effectiveDoc.chapters) {
      _tocLikeChapterByHref[chapter.href] = isTocLikeChapter(chapter);
    }
    _rawDoc = rawDoc;
    _paragraphRepairMergedCount = mergedCount;
    _pageCache = {};
    _chapterPageCounts.clear();
    _chapterChars = {};
    _prefetching.clear();
    setState(() {
      _doc = effectiveDoc;
      _pagingRevision = -1;
    });
    if (oldDoc != null) {
      _syncPersistentHighlights();
    }
    if (preserveLocator != null && effectiveDoc.chapters.isNotEmpty) {
      final ch = preserveLocator.chapter.clamp(
        0,
        effectiveDoc.chapters.length - 1,
      );
      final maxBlk =
          (effectiveDoc.chapters[ch].blocks.length - 1).clamp(0, 1 << 20);
      final blk = preserveLocator.block.clamp(0, maxBlk);
      final nextLoc = ReadingLocator(
        chapter: ch,
        block: blk,
        offset: preserveLocator.offset,
      );
      _chapterTitle = _resolveChapterTitle(effectiveDoc, ch, blk);
      _settingsAnchorLocator = null;
      _jumpToLocator(nextLoc);
    }
    return effectiveDoc;
  }

  Future<void> _openParagraphEditor() async {
    final raw = _rawDoc;
    final working = _doc;
    if (raw == null || working == null) return;
    final loc = _captureLocator();
    final outcome = await Navigator.of(context).push<ParagraphEditOutcome>(
      MaterialPageRoute<ParagraphEditOutcome>(
        builder: (_) => ParagraphEditorPage(
          book: widget.book,
          rawDoc: raw,
          workingDoc: working,
          initialChapterIndex: loc.chapter,
          initialBlockIndex: loc.block,
          hasExistingOverlay: _activeOverlay != null,
          bookRepository: widget.repository,
          overlayStore: _overlayStore,
        ),
      ),
    );
    if (!mounted || outcome == null) return;
    switch (outcome.kind) {
      case ParagraphEditActionKind.savedOverlay:
        _activeOverlay = outcome.overlay;
        _rebuildEffectiveDocument(raw, preserveLocator: loc);
        showAppToast(context, '已保存书内修订');
      case ParagraphEditActionKind.overwrittenBook:
        _activeOverlay = null;
        if (_paragraphRepairEnabled) {
          _paragraphRepairEnabled = false;
          await widget.repository.setBookParagraphRepair(widget.book.id, false);
        }
        await EpubDocumentCache.instance.invalidate(widget.book.filePath);
        await _load();
        if (mounted) {
          showAppToast(context, '已覆盖书架 EPUB 副本并重新载入');
        }
      case ParagraphEditActionKind.restoredOriginal:
        _activeOverlay = null;
        _rebuildEffectiveDocument(raw, preserveLocator: loc);
        showAppToast(context, '已恢复原书排版');
    }
  }

  Future<void> _load() async {
    _settingsAnchorLocator = null;
    try {
      final loaded = await Future.wait<Object?>([
        EpubDocumentCache.instance.loadOrParse(
          widget.book.filePath,
          sha256Hint: widget.book.sha256,
        ),
        widget.repository.hasCustomTitle(widget.book.id),
        widget.repository.getBookParagraphRepair(widget.book.id),
        _overlayStore.load(widget.book.id),
        widget.repository.getProgressCfi(widget.book.id),
      ]);
      if (!mounted) return;
      final rawDoc = loaded[0] as EpubDocument;
      final customTitle = loaded[1] as bool;
      _paragraphRepairEnabled = loaded[2] as bool;
      _activeOverlay = loaded[3] as BookEditOverlay?;
      final progress = loaded[4] as String?;
      final nextTitle = (!customTitle &&
              rawDoc.title.isNotEmpty &&
              rawDoc.title != '未命名')
          ? rawDoc.title
          : _bookTitle;
      final nextAuthor = rawDoc.author.isNotEmpty ? rawDoc.author : _bookAuthor;
      if (nextTitle != widget.book.title || nextAuthor != widget.book.author) {
        unawaited(
          widget.repository.updateMetadata(
            widget.book.id,
            title: !customTitle && nextTitle != widget.book.title
                ? nextTitle
                : null,
            author:
                nextAuthor != widget.book.author ? nextAuthor : null,
          ),
        );
      }
      _imageSource = EpubImageSource.lazyFromFile(widget.book.filePath);
      final doc = _rebuildEffectiveDocument(rawDoc);
      setState(() {
        _bookTitle = nextTitle;
        _bookAuthor = nextAuthor;
      });
      _syncPersistentHighlights();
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
      _chapterTitle = _resolveChapterTitle(
        doc,
        _chapterIndex,
        _pendingLocator?.block ?? 0,
      );
      _pageIndex = 0;
      if (mounted) {
        setState(() {
          _pagingRevision = -1;
          _pageController?.dispose();
          _pageController = null;
        });
      }
      if (_verticalScroll) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _updateScrollProgress();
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

  void _jumpToLocator(
    ReadingLocator locator, {
    int? tocIndex,
    String? tocTitleOverride,
    double scrollOriginFraction = 0.0,
  }) {
    _settingsAnchorLocator = null;
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return;
    final token = ++_jumpToken;
    final target = locator.chapter.clamp(0, doc.chapters.length - 1);
    final maxBlock =
        (doc.chapters[target].blocks.length - 1).clamp(0, 1 << 30);
    final block = locator.block.clamp(0, maxBlock);
    _pinnedTocIndex = tocIndex;
    if (tocTitleOverride != null && tocTitleOverride.isNotEmpty) {
      _chapterTitle = tocTitleOverride;
    } else {
      _chapterTitle = _resolveChapterTitle(doc, target, block);
    }
    if (!_verticalScroll) {
      _deferredPrefetch.clear();
      _prefetching.clear();
      final tailCut = _scrollProgressIndex?.trailingHeaderCarryoverStart(
        doc,
        target,
        _chapterStart,
      );
      final effectiveTarget =
          (tailCut != null && block >= tailCut && target + 1 < doc.chapters.length)
              ? target + 1
              : target;
      final effectiveBlock = effectiveTarget == target ? block : 0;
      final effectiveOffset = effectiveTarget == target ? locator.offset : 0;
      final theme = Theme.of(context);
      _ensureChapter(doc, theme, effectiveTarget);
      if (effectiveTarget > 0) {
        _ensureChapter(doc, theme, effectiveTarget - 1);
      }
      final pages = _pageCache[effectiveTarget] ?? const <ChapterPage>[];
      final localPage = pages.isEmpty
          ? 0
          : (effectiveTarget != target
              ? 0
              : pageIndexForLocator(
                  pages,
                  locator.copyWith(
                    chapter: effectiveTarget,
                    block: effectiveBlock,
                    offset: effectiveOffset,
                  ),
                ).clamp(0, pages.length - 1));
      final page =
          _globalIndex(effectiveTarget, localPage).clamp(0, _totalPages - 1);
      _suppressPageChange = true;
      setState(() {
        _closeHighlightMenu(notify: false);
        _clearHighlights(notify: false);
        _chapterIndex = effectiveTarget;
        _pageIndex = localPage;
        _bookIndex = page;
        _pageScrollOffset.value = page.toDouble();
        _pagingEpoch++;
        _createPageController(page);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _jumpToken == token) {
          _suppressPageChange = false;
        }
      });
      _pruneDistantTranslationTasks();
      _flushVisibleDeferredTranslations();
      if (_translationMode) _scheduleQueueRefill();
      return;
    }
    setState(() {
      _closeHighlightMenu(notify: false);
      _clearHighlights(notify: false);
      _chapterIndex = target;
      _pageIndex = 0;
    });
    _activeScrollBookmarkTarget.value = null;
    _pendingScrollVerifyToken = token;
    _pendingScrollVerifyIndex = _totalBlocks <= 0
        ? 0
        : _globalBlockIndex(target, block).clamp(0, _totalBlocks - 1);
    _pendingScrollVerifyAlignment = 0.0;
    _pendingScrollOriginFraction = scrollOriginFraction.clamp(0.0, 0.85);
    _scrollToLocator(locator.copyWith(chapter: target, block: block));
    _pruneDistantTranslationTasks();
    if (_translationMode) _scheduleQueueRefill();
  }

  void _jumpToBlock(
    int chapter,
    int index, {
    int? tocIndex,
    String? tocTitleOverride,
  }) {
    _jumpToLocator(
      ReadingLocator(chapter: chapter, block: index),
      tocIndex: tocIndex,
      tocTitleOverride: tocTitleOverride,
    );
  }

  Future<void> _openHref(
    String href, {
    String? sourceChapterHref,
    String? linkText,
  }) async {
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return;
    final raw = href.trim();
    if (raw.isEmpty) return;
    final lowerRaw = raw.toLowerCase();
    if (lowerRaw.startsWith('http://') ||
        lowerRaw.startsWith('https://') ||
        lowerRaw.startsWith('mailto:') ||
        lowerRaw.startsWith('tel:') ||
        lowerRaw.startsWith('javascript:')) {
      return;
    }

    final baseHref =
        sourceChapterHref ?? doc.chapters[_chapterIndex.clamp(0, doc.chapters.length - 1)].href;
    final parts = raw.split('#');
    final filePart = parts.first.split('?').first.trim();
    final anchor = parts.length > 1 && parts[1].trim().isNotEmpty
        ? Uri.decodeFull(parts[1].trim())
        : null;

    var targetChapter = _chapterIndex.clamp(0, doc.chapters.length - 1);
    var fileResolved = filePart.isEmpty;

    if (filePart.isNotEmpty) {
      final decoded = Uri.decodeFull(filePart);
      final normalized =
          decoded.startsWith('/') ? decoded.substring(1) : decoded;
      final path = _resolve(_dirName(baseHref), normalized);
      final pathLower = path.toLowerCase();
      final decodedLower = normalized.toLowerCase();
      final nameLower = normalized.split('/').last.toLowerCase();

      var index = doc.chapters.indexWhere((c) => c.href == path);
      if (index < 0) {
        index = doc.chapters.indexWhere(
          (c) => c.href.toLowerCase() == pathLower,
        );
      }
      if (index < 0) {
        final name = normalized.split('/').last;
        index = doc.chapters.indexWhere(
          (c) => c.href.split('/').last == name,
        );
      }
      if (index < 0) {
        index = doc.chapters.indexWhere(
          (c) => c.href.split('/').last.toLowerCase() == nameLower,
        );
      }
      if (index < 0) {
        final alias = doc.aliases[path] ??
            doc.aliases[normalized] ??
            doc.aliases.entries
                .where((e) =>
                    e.key.toLowerCase() == pathLower ||
                    e.key.toLowerCase() == decodedLower ||
                    e.key.split('/').last.toLowerCase() == nameLower)
                .map((e) => e.value)
                .firstOrNull;
        if (alias != null) {
          index = alias;
        }
      }
      if (index < 0) {
        // Fallback: links sometimes point directly to a cover/illustration image.
        for (var ci = 0; ci < doc.chapters.length; ci++) {
          final hasImage = doc.chapters[ci].blocks.any((b) {
            final img = b.imageHref;
            if (img == null || img.isEmpty) return false;
            final imgLower = img.toLowerCase();
            return imgLower == pathLower ||
                imgLower == decodedLower ||
                imgLower.split('/').last == nameLower;
          });
          if (hasImage) {
            index = ci;
            break;
          }
        }
      }
      if (index >= 0) {
        targetChapter = index;
        fileResolved = true;
      }
    }

    var blockIndex = 0;
    if (anchor != null) {
      blockIndex = resolveTocBlockIndex(doc.chapters[targetChapter], anchor);
      // If anchor wasn't found on the current/fallback chapter, scan all chapters.
      final foundHere = doc.chapters[targetChapter].blocks.any(
        (b) => b.hasAnchor(anchor),
      );
      if (!foundHere) {
        for (var ci = 0; ci < doc.chapters.length; ci++) {
          final idx = resolveTocBlockIndex(doc.chapters[ci], anchor);
          if (doc.chapters[ci].blocks.isNotEmpty &&
              doc.chapters[ci].blocks[idx].hasAnchor(anchor)) {
            targetChapter = ci;
            blockIndex = idx;
            fileResolved = true;
            break;
          }
        }
      }
    }

    if (!fileResolved) {
      final hint =
          '${linkText ?? ''} ${filePart.toLowerCase()} ${anchor ?? ''}'.toLowerCase();
      if (hint.contains('cover')) {
        final coverToc = doc.toc.where((t) {
          final titleLower = t.title.trim().toLowerCase();
          return titleLower == 'cover' || t.title.trim() == '封面';
        });
        if (coverToc.isNotEmpty) {
          targetChapter = coverToc.first.chapter.clamp(0, doc.chapters.length - 1);
          blockIndex = coverToc.first.anchor == null
              ? 0
              : resolveTocBlockIndex(
                  doc.chapters[targetChapter],
                  coverToc.first.anchor!,
                );
        } else {
          targetChapter = 0;
          blockIndex = 0;
        }
      } else {
        return;
      }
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
    if (_toolbarVisible) {
      _resetToolbarTimer();
    }
    if (!_verticalScroll) return;
    _settingsAnchorLocator = null;
    _readyToSave = true;
    if (_deferredTranslations.isNotEmpty) {
      _flushVisibleDeferredTranslations();
    }
    if (_saveThrottle != null) return;
    _saveThrottle = Timer(const Duration(milliseconds: 350), () {
      _saveThrottle = null;
      if (!mounted) return;
      if (!_scrollDragging) {
        final locator = _captureLocator();
        if (locator.chapter != _chapterIndex) {
          final doc = _doc;
          _pinnedTocIndex = null;
          setState(() {
            _chapterIndex = locator.chapter;
            if (doc != null) {
              _chapterTitle =
                  _resolveChapterTitle(doc, locator.chapter, locator.block);
            }
          });
        }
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
        chapter: entry.sourceChapterIndex ?? _chapterIndex,
        block: entry.index,
        offset: entry.translation ? 0 : entry.startOffset,
        translation: entry.translation,
      );
    }
    double visibleTopInPage = 0.0;
    double visibleBottomInPage = _lastPagingHeight;
    if (forSettingsSheet) {
      final media = MediaQuery.of(context);
      final topInset = _pagedTopInset(context);
      final visibleTopScreen =
          _effectiveTopSystemInset(context) + _topToolbarHeight;
      final visibleBottomScreen =
          media.size.height * (1.0 - _settingsSheetHeightRatio);
      visibleTopInPage =
          (visibleTopScreen - topInset).clamp(0.0, _lastPagingHeight);
      visibleBottomInPage = (visibleBottomScreen - topInset)
          .clamp(visibleTopInPage, _lastPagingHeight);
    }
    final theme = Theme.of(context);
    final translationStyle = _translationBaseStyle(theme);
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
      translationHorizontalOverhead:
          _translationTypography.pagedHorizontalOverhead,
      translationVerticalOverhead:
          _translationTypography.pagedVerticalOverhead,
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



  void _syncBodyHighlight() {
    _bodyRegistry.setHighlight(
      _dragSelection ?? _lookupHighlightSelection ?? _searchHighlightSelection,
    );
  }

  Rect? _readerLocalClipRect() {
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (stackBox == null || !stackBox.attached || !stackBox.hasSize) {
      return null;
    }
    final size = stackBox.size;
    final top = _viewportTopClip(context);
    final bottom = size.height - _viewportBottomClip(context);
    final left = _typography.marginLeft;
    final right = size.width - _typography.marginRight;
    if (right <= left || bottom <= top) return null;
    return Rect.fromLTRB(left, top, right, bottom);
  }

  Rect? _readerGlobalClipRect() {
    final stackBox = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final local = _readerLocalClipRect();
    if (stackBox == null || local == null || !stackBox.attached) return null;
    final topLeft = stackBox.localToGlobal(local.topLeft);
    final bottomRight = stackBox.localToGlobal(local.bottomRight);
    return Rect.fromPoints(topLeft, bottomRight);
  }

  List<SelectableBlockRef> _documentBlocksForSelection(
    ReaderTextSelection selection,
  ) {
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) {
      return _bodyRegistry.orderedBlocks;
    }
    final loOrder = selection.first.order;
    final hiOrder = selection.last.order;
    final out = <SelectableBlockRef>[];
    for (var chIdx = 0; chIdx < doc.chapters.length; chIdx++) {
      final chapter = doc.chapters[chIdx];
      final chStartOrder = _globalBlockIndex(chIdx, 0) * 256;
      final chEndOrder =
          (_globalBlockIndex(chIdx, chapter.blocks.length)) * 256;
      if (chEndOrder < loOrder || chStartOrder > hiOrder) continue;
      for (var bi = 0; bi < chapter.blocks.length; bi++) {
        final block = chapter.blocks[bi];
        final baseOrder = _globalBlockIndex(chIdx, bi) * 256;
        if (block.type == EpubBlockType.tableRow) {
          for (var c = 0; c < block.cells.length; c++) {
            final cellOrder = baseOrder + c;
            if (cellOrder < loOrder || cellOrder > hiOrder) continue;
            final cellText = block.cells[c].map((r) => r.text).join();
            out.add(
              SelectableBlockRef(
                id: 'ch${chapter.index}_b${bi}_c$c',
                order: cellOrder,
                sourceText: cellText,
              ),
            );
          }
        } else if (block.type != EpubBlockType.image) {
          if (baseOrder < loOrder || baseOrder > hiOrder) continue;
          out.add(
            SelectableBlockRef(
              id: 'ch${chapter.index}_b${bi}_c0',
              order: baseOrder,
              sourceText: block.text,
            ),
          );
        }
      }
    }
    if (out.isEmpty) return _bodyRegistry.orderedBlocks;
    out.sort((a, b) => a.order.compareTo(b.order));
    return out;
  }

  List<Rect> _computeVisibleBodySelectionRects(ReaderTextSelection selection) {
    return _bodyRegistry.computeSelectionOverlayRects(
      selection,
      _stackKey.currentContext,
      clipRect: _readerLocalClipRect(),
    );
  }

  bool _rectListsClose(List<Rect> a, List<Rect> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i].left - b[i].left).abs() > 0.5 ||
          (a[i].top - b[i].top).abs() > 0.5 ||
          (a[i].right - b[i].right).abs() > 0.5 ||
          (a[i].bottom - b[i].bottom).abs() > 0.5) {
        return false;
      }
    }
    return true;
  }

  bool get _isActivelySelecting =>
      _activeDragAnchor != null ||
      (_draggingHandle && _handleFixedAnchor != null);

  bool get _hasVisibleBodySelection {
    if (_dragSelection == null) return false;
    if (_verticalScroll && _scrollVisualShiftY.value != 0.0) {
      final dy = _scrollVisualShiftY.value;
      final clip = _readerLocalClipRect();
      bool shiftedVisible(Rect r) {
        final shifted = r.shift(Offset(0, dy));
        return clip == null ? true : shifted.overlaps(clip);
      }

      return _barAnchorRects.any(shiftedVisible) ||
          (_startHandleRect != null && shiftedVisible(_startHandleRect!)) ||
          (_endHandleRect != null && shiftedVisible(_endHandleRect!));
    }
    return _barAnchorRects.isNotEmpty ||
        _startHandleRect != null ||
        _endHandleRect != null;
  }

  void _syncBodySelectionVisuals(ReaderTextSelection? selection) {
    _scrollVisualShiftY.value = 0.0;
    if (selection == null) {
      _barAnchorRects = const <Rect>[];
      _startHandleRect = null;
      _endHandleRect = null;
      _lastStartHandleRect = null;
      _lastEndHandleRect = null;
      _selectionOverlayPageIndex = null;
      return;
    }
    _barAnchorRects = _computeVisibleBodySelectionRects(selection);
    final handles = _bodyRegistry.computeSelectionHandleAnchorRects(
      selection,
      _stackKey.currentContext,
      clipRect: _readerLocalClipRect(),
    );
    _startHandleRect = handles.startRect;
    _endHandleRect = handles.endRect;
    if (handles.startRect != null) _lastStartHandleRect = handles.startRect;
    if (handles.endRect != null) _lastEndHandleRect = handles.endRect;
    if (!_verticalScroll &&
        (_barAnchorRects.isNotEmpty ||
            handles.startRect != null ||
            handles.endRect != null)) {
      _selectionOverlayPageIndex = _bookIndex;
    }
  }

  bool _rectCloseNullable(Rect? a, Rect? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    return (a.left - b.left).abs() <= 0.5 &&
        (a.top - b.top).abs() <= 0.5 &&
        (a.right - b.right).abs() <= 0.5 &&
        (a.bottom - b.bottom).abs() <= 0.5;
  }

  void _scheduleSelectionBarRefresh() {
    if (_selectionBarRefreshScheduled || _dragSelection == null) {
      return;
    }
    _selectionBarRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _selectionBarRefreshScheduled = false;
      final selection = _dragSelection;
      if (!mounted || selection == null) return;
      final rects = _computeVisibleBodySelectionRects(selection);
      final handles = _bodyRegistry.computeSelectionHandleAnchorRects(
        selection,
        _stackKey.currentContext,
        clipRect: _readerLocalClipRect(),
      );
      if (handles.startRect != null) _lastStartHandleRect = handles.startRect;
      if (handles.endRect != null) _lastEndHandleRect = handles.endRect;
      if (!_verticalScroll &&
          (rects.isNotEmpty ||
              handles.startRect != null ||
              handles.endRect != null)) {
        _selectionOverlayPageIndex = _bookIndex;
      }
      if (_scrollVisualShiftY.value != 0.0 ||
          !_rectListsClose(rects, _barAnchorRects) ||
          !_rectCloseNullable(handles.startRect, _startHandleRect) ||
          !_rectCloseNullable(handles.endRect, _endHandleRect)) {
        setState(() {
          _scrollVisualShiftY.value = 0.0;
          _barAnchorRects = rects;
          _startHandleRect = handles.startRect;
          _endHandleRect = handles.endRect;
        });
      }
    });
  }

  void _refreshActiveDragAfterPageChange() {
    if (!_isActivelySelecting || _lastBodyDragGlobal == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isActivelySelecting || _lastBodyDragGlobal == null) {
        return;
      }
      _updateActiveDragFocus(_lastBodyDragGlobal!, force: true);
    });
  }

  void _stopDragEdgeTimers() {
    _edgeAutoScrollTimer?.cancel();
    _edgeAutoScrollTimer = null;
    _edgePageTurnTimer?.cancel();
    _edgePageTurnTimer = null;
    _edgePageDirection = 0;
  }

  void _onGlobalPointerUpOrCancel(PointerEvent _) {
    if (_activePointerCount > 0) _activePointerCount--;
    if (_activePointerCount == 0) {
      _scrollJitterFilter.reset();
    }
    if (_activePointerCount == 0 && _isActivelySelecting) {
      _stopDragEdgeTimers();
      if (_draggingHandle) {
        _onHandleDragEnd();
      } else {
        _activeDragAnchor = null;
        _activeDragRawFocus = null;
        _lastBodyDragGlobal = null;
        if (_dragSelection != null) {
          setState(() {
            _syncBodySelectionVisuals(_dragSelection);
            _selectionBarVisible = _barAnchorRects.isNotEmpty;
          });
        }
      }
    }
  }

  void _clearHighlights({bool notify = true}) {
    _stopDragEdgeTimers();
    if (_dragSelection == null &&
        _lookupHighlightSelection == null &&
        _searchHighlightSelection == null &&
        _barAnchorRects.isEmpty &&
        _startHandleRect == null &&
        _endHandleRect == null &&
        !_selectionBarVisible) {
      return;
    }
    void reset() {
      _activeDragAnchor = null;
      _activeDragRawFocus = null;
      _draggingHandle = false;
      _draggingHandleSlotIsStart = null;
      _handleFixedAnchor = null;
      _dragSelection = null;
      _lookupHighlightSelection = null;
      _searchHighlightSelection = null;
      _barAnchorRects = const <Rect>[];
      _startHandleRect = null;
      _endHandleRect = null;
      _lastStartHandleRect = null;
      _lastEndHandleRect = null;
      _selectionOverlayPageIndex = null;
      _scrollVisualShiftY.value = 0.0;
      _selectionBarVisible = false;
      _lastBodyDragGlobal = null;
    }

    if (notify && mounted) {
      setState(reset);
    } else {
      reset();
    }
    _syncBodyHighlight();
  }

  void _closeLookupPopup() {
    _cancelPendingParagraphTap();
    if (_activeLookupSnapshot == null &&
        _lookupHighlightSelection == null &&
        _lookupPinnedOffset == null) {
      return;
    }
    setState(() {
      _activeLookupSnapshot = null;
      _lookupHighlightSelection = null;
      _lookupPinnedOffset = null;
    });
    _syncBodyHighlight();
  }

  void _updateActiveDragFocus(Offset globalPosition, {bool force = false}) {
    if (_draggingHandle && _handleFixedAnchor != null) {
      _updateHandleDragFocus(globalPosition, force: force);
    } else {
      _updateBodyDragFocus(globalPosition, force: force);
    }
  }

  void _updateBodyDragFocus(Offset globalPosition, {bool force = false}) {
    final anchor = _activeDragAnchor;
    if (anchor == null) return;
    final endpoint = _bodyRegistry.hitEndpointAt(
      globalPosition,
      _tokenRules,
      allowNearest: true,
      globalClipRect: _readerGlobalClipRect(),
    );
    if (endpoint == null) return;
    if (!force && endpoint == _activeDragRawFocus) return;
    _activeDragRawFocus = endpoint;

    final rawSelection = ReaderTextSelection(anchor: anchor, focus: endpoint);
    final blocks = _documentBlocksForSelection(rawSelection);
    final adjusted = applySelectionPunctuationRule(rawSelection, blocks);
    if (!force && adjusted == _dragSelection) return;

    setState(() {
      _dragSelection = adjusted;
      _syncBodySelectionVisuals(adjusted);
    });
    _syncBodyHighlight();
  }

  void _updateHandleDragFocus(Offset globalPosition, {bool force = false}) {
    final anchor = _handleFixedAnchor;
    if (anchor == null) return;
    final endpoint = _bodyRegistry.hitEndpointAt(
      globalPosition,
      _tokenRules,
      allowNearest: true,
      globalClipRect: _readerGlobalClipRect(),
    );
    if (endpoint == null) return;
    if (!force && endpoint == _activeDragRawFocus) return;
    _activeDragRawFocus = endpoint;

    final rawSelection = ReaderTextSelection(anchor: anchor, focus: endpoint);
    final blocks = _documentBlocksForSelection(rawSelection);
    final adjusted = applySelectionPunctuationRule(rawSelection, blocks);
    if (!force && adjusted == _dragSelection) return;

    setState(() {
      _dragSelection = adjusted;
      _syncBodySelectionVisuals(adjusted);
    });
    _syncBodyHighlight();
  }

  void _updateEdgeDragBehavior(Offset globalPosition) {
    _lastBodyDragGlobal = globalPosition;
    if (!_isActivelySelecting) {
      _stopDragEdgeTimers();
      return;
    }

    if (_verticalScroll) {
      final clip = _readerGlobalClipRect();
      if (clip == null) return;
      const zone = 48.0;
      double step = 0.0;
      if (globalPosition.dy < clip.top + zone) {
        final ratio = ((clip.top + zone - globalPosition.dy) / zone)
            .clamp(0.15, 1.0);
        step = -(6.0 + 12.0 * ratio);
      } else if (globalPosition.dy > clip.bottom - zone) {
        final ratio = ((globalPosition.dy - (clip.bottom - zone)) / zone)
            .clamp(0.15, 1.0);
        step = 6.0 + 12.0 * ratio;
      }
      if (step == 0.0) {
        _edgeAutoScrollTimer?.cancel();
        _edgeAutoScrollTimer = null;
        return;
      }
      _edgeAutoScrollTimer ??= Timer.periodic(
          const Duration(milliseconds: 28),
          (_) {
            if (!mounted ||
                !_isActivelySelecting ||
                !_verticalScroll ||
                _lastBodyDragGlobal == null) {
              _edgeAutoScrollTimer?.cancel();
              _edgeAutoScrollTimer = null;
              return;
            }
            final c = _readerGlobalClipRect();
            final dragPos = _lastBodyDragGlobal!;
            if (c == null) return;
            var s = 0.0;
            if (dragPos.dy < c.top + zone) {
              final r = ((c.top + zone - dragPos.dy) / zone).clamp(0.15, 1.0);
              s = -(6.0 + 12.0 * r);
            } else if (dragPos.dy > c.bottom - zone) {
              final r = ((dragPos.dy - (c.bottom - zone)) / zone)
                  .clamp(0.15, 1.0);
              s = 6.0 + 12.0 * r;
            }
            if (s == 0.0) {
              _edgeAutoScrollTimer?.cancel();
              _edgeAutoScrollTimer = null;
              return;
            }
            if (s < 0 && _itemPositionsListener.itemPositions.value.isNotEmpty) {
              final first = _itemPositionsListener.itemPositions.value
                  .reduce((a, b) => a.index < b.index ? a : b);
              if (first.index == 0 && first.itemLeadingEdge >= 0.0) {
                return;
              }
            }
            unawaited(
              _scrollOffsetController
                  .animateScroll(
                    offset: s,
                    duration: const Duration(milliseconds: 28),
                    curve: Curves.linear,
                  )
                  .catchError((_) {}),
            );
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted ||
                  !_isActivelySelecting ||
                  _lastBodyDragGlobal == null) {
                return;
              }
              _updateActiveDragFocus(_lastBodyDragGlobal!, force: true);
            });
          },
        );
      return;
    }

    // Paged mode: horizontal left/right edge auto-page-turn.
    final screenW = MediaQuery.sizeOf(context).width;
    const pageEdgeWidth = 42.0;
    final dir = globalPosition.dx <= pageEdgeWidth
        ? -1
        : (globalPosition.dx >= screenW - pageEdgeWidth ? 1 : 0);
    if (dir == _edgePageDirection) return;
    _edgePageTurnTimer?.cancel();
    _edgePageTurnTimer = null;
    _edgePageDirection = dir;
    if (dir != 0) {
      _edgePageTurnTimer = Timer(
        const Duration(milliseconds: 550),
        _fireEdgePageTurn,
      );
    }
  }

  void _fireEdgePageTurn() {
    if (!mounted ||
        !_isActivelySelecting ||
        _verticalScroll ||
        _edgePageDirection == 0) {
      _edgePageTurnTimer = null;
      return;
    }
    final dir = _edgePageDirection;
    final targetBookPage = _bookIndex + dir;
    final controller = _pageController;
    if (controller == null ||
        !controller.hasClients ||
        targetBookPage < 0 ||
        targetBookPage >= _totalPages) {
      _edgePageTurnTimer = null;
      return;
    }
    final doc = _doc;
    final loc = _locate(targetBookPage);
    if (doc != null && loc != null) {
      _ensureChapter(doc, Theme.of(context), loc.chapter);
    }
    unawaited(
      controller.animateToPage(
        targetBookPage,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      ),
    );
    _edgePageTurnTimer = Timer(
      const Duration(milliseconds: 850),
      _fireEdgePageTurn,
    );
  }

  void _onBodyLongPressStart(LongPressStartDetails details) {
    _cancelPendingParagraphTap();
    _resetToolbarTimer();
    if (_activeLookupSnapshot != null) {
      _closeLookupPopup();
      return;
    }
    if (_activeHighlightMenu != null) {
      _closeHighlightMenu();
    }
    final clipRect = _readerGlobalClipRect();
    final hitHighlightId = _bodyRegistry.hitPersistentHighlightAt(
      details.globalPosition,
      globalClipRect: clipRect,
    );
    if (hitHighlightId != null) {
      TextHighlight? target;
      for (final item in _highlights) {
        if (item.id == hitHighlightId) {
          target = item;
          break;
        }
      }
      if (target != null) {
        HapticFeedback.selectionClick();
        _openHighlightMenu(target, details.globalPosition);
        return;
      }
    }
    final endpoint = _bodyRegistry.hitEndpointAt(
      details.globalPosition,
      _tokenRules,
      allowNearest: false,
      globalClipRect: clipRect,
    );
    if (endpoint == null) {
      _activeDragAnchor = null;
      _activeDragRawFocus = null;
      return;
    }
    final rawSelection = ReaderTextSelection(anchor: endpoint, focus: endpoint);
    final blocks = _documentBlocksForSelection(rawSelection);
    final selection = applySelectionPunctuationRule(rawSelection, blocks);
    HapticFeedback.selectionClick();
    setState(() {
      _lookupHighlightSelection = null;
      _draggingHandle = false;
      _draggingHandleSlotIsStart = null;
      _handleFixedAnchor = null;
      _activeDragAnchor = endpoint;
      _activeDragRawFocus = endpoint;
      _dragSelection = selection;
      _syncBodySelectionVisuals(selection);
      _selectionBarVisible = false;
      _lastBodyDragGlobal = details.globalPosition;
    });
    _syncBodyHighlight();
  }

  void _onBodyLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (_activeDragAnchor == null) return;
    _updateBodyDragFocus(details.globalPosition);
    _updateEdgeDragBehavior(details.globalPosition);
  }

  void _onBodyLongPressEnd(LongPressEndDetails details) {
    _stopDragEdgeTimers();
    if (_activeDragAnchor == null) return;
    _activeDragAnchor = null;
    _activeDragRawFocus = null;
    _lastBodyDragGlobal = null;
    if (_dragSelection == null) {
      _clearHighlights();
      return;
    }
    setState(() {
      _syncBodySelectionVisuals(_dragSelection);
      _selectionBarVisible = _barAnchorRects.isNotEmpty;
    });
  }

  void _onBodyLongPressCancel() {
    _stopDragEdgeTimers();
    _activeDragAnchor = null;
    _activeDragRawFocus = null;
    _lastBodyDragGlobal = null;
  }

  void _onHandleDragStart(bool isStart, DragStartDetails details) {
    final selection = _dragSelection;
    if (selection == null) return;
    if (_verticalScroll && _scrollVisualShiftY.value != 0.0) {
      _syncBodySelectionVisuals(selection);
    }
    final blocks = _documentBlocksForSelection(selection);
    final fixed = extractEdgeUnitEndpoint(
      selection,
      blocks,
      _tokenRules,
      fromStart: !isStart,
    );
    final targetGlobal = details.globalPosition - const Offset(0, 18);
    setState(() {
      _draggingHandle = true;
      _draggingHandleSlotIsStart = isStart;
      _handleFixedAnchor = fixed;
      _activeDragRawFocus = null;
      _selectionBarVisible = false;
      _lastBodyDragGlobal = targetGlobal;
    });
  }

  void _onHandleDragUpdate(DragUpdateDetails details) {
    if (!_draggingHandle || _handleFixedAnchor == null) return;
    final targetGlobal = details.globalPosition - const Offset(0, 18);
    _updateHandleDragFocus(targetGlobal);
    _updateEdgeDragBehavior(targetGlobal);
  }

  void _onHandleDragEnd() {
    _stopDragEdgeTimers();
    if (!_draggingHandle) return;
    _draggingHandle = false;
    _draggingHandleSlotIsStart = null;
    _handleFixedAnchor = null;
    _activeDragRawFocus = null;
    _lastBodyDragGlobal = null;
    if (_dragSelection == null) {
      _clearHighlights();
      return;
    }
    setState(() {
      _syncBodySelectionVisuals(_dragSelection);
      _selectionBarVisible = _barAnchorRects.isNotEmpty;
    });
  }

  void _expandSelectedBodyText() {
    final selection = _dragSelection;
    if (selection == null) return;
    final blocks = _documentBlocksForSelection(selection);
    final expanded = expandSelection(selection, blocks);
    if (expanded == null) return;
    setState(() {
      _dragSelection = expanded;
      _syncBodySelectionVisuals(expanded);
      _selectionBarVisible = true;
    });
    _syncBodyHighlight();
  }

  void _copySelectedBodyText() {
    final selection = _dragSelection;
    if (selection == null) return;
    final text = selection.extractSelectedText(
      _documentBlocksForSelection(selection),
    );
    if (text.trim().isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    if (!mounted) return;
    showAppToast(context, '已复制选中内容');
  }

  Future<void> _lookupSelectedBodyText() async {
    final selection = _dragSelection;
    if (selection == null) return;
    final text = selection
        .extractSelectedText(_documentBlocksForSelection(selection))
        .trim();
    final rects = _computeVisibleBodySelectionRects(selection);
    if (text.isEmpty) {
      _clearHighlights();
      return;
    }
    final size = MediaQuery.sizeOf(context);
    final anchor = rects.isNotEmpty
        ? Offset(
            (rects.first.left + rects.first.right) / 2,
            rects.last.bottom,
          )
        : size.center(Offset.zero);
    setState(() {
      _stopDragEdgeTimers();
      _activeDragAnchor = null;
      _activeDragRawFocus = null;
      _draggingHandle = false;
      _draggingHandleSlotIsStart = null;
      _handleFixedAnchor = null;
      _lastBodyDragGlobal = null;
      _dragSelection = null;
      _barAnchorRects = const <Rect>[];
      _startHandleRect = null;
      _endHandleRect = null;
      _lastStartHandleRect = null;
      _lastEndHandleRect = null;
      _selectionOverlayPageIndex = null;
      _selectionBarVisible = false;
      _lookupHighlightSelection = selection;
    });
    _syncBodyHighlight();
    await _lookupWord(
      text,
      selectionHighlight: selection,
      tapPosition: anchor,
    );
  }

  Future<void> _noteSelectedBodyText() async {
    final selection = _dragSelection;
    if (selection == null) return;
    final text = selection
        .extractSelectedText(_documentBlocksForSelection(selection))
        .trim();
    if (text.isEmpty) return;
    final annotationRepo = widget.annotationRepository;
    final doc = _doc;
    final startLoc = _parseBlockIdLocation(selection.first.blockId);
    final endLoc = _parseBlockIdLocation(selection.last.blockId);
    if (annotationRepo == null ||
        doc == null ||
        startLoc == null ||
        endLoc == null) {
      return;
    }
    if (startLoc.chapter != endLoc.chapter) {
      showAppToast(context, '暂不支持跨章添加阅读笔记');
      return;
    }
    final result = await Navigator.of(context).push<WordNoteEditResult>(
      MaterialPageRoute<WordNoteEditResult>(
        builder: (_) => WordNotePage(
          word: text,
          initialNote: '',
          initialTimestamp: DateTime.now(),
          initialColor: _defaultHighlightColor,
          returnDetailedResult: true,
        ),
      ),
    );
    if (!mounted || result == null) return;
    await annotationRepo.createHighlight(
      bookId: widget.book.id,
      chapter: startLoc.chapter,
      startBlock: startLoc.block,
      startOffset: selection.first.start,
      endBlock: endLoc.block,
      endOffset: selection.last.end,
      selectedText: text,
      note: result.text,
      color: result.color ?? _defaultHighlightColor,
      chapterTitle: _resolveChapterTitle(doc, startLoc.chapter, startLoc.block),
      timestamp: result.timestamp,
    );
    if (!mounted) return;
    _clearHighlights();
    showAppToast(
      context,
      result.text.trim().isEmpty ? '已添加高亮' : '已添加阅读笔记',
    );
  }

  ({int chapter, int block})? _parseBlockIdLocation(String blockId) {
    final match = RegExp(r'^ch(\d+)_b(\d+)_c\d+$').firstMatch(blockId);
    if (match == null) return null;
    final ch = int.tryParse(match.group(1)!);
    final blk = int.tryParse(match.group(2)!);
    if (ch == null || blk == null) return null;
    return (chapter: ch, block: blk);
  }

  ReaderTextSelection _selectionForResolvedHighlight(
    ResolvedHighlightRange r,
  ) {
    final sameBlock = r.startBlock == r.endBlock;
    final startOrder = _globalBlockIndex(r.chapter, r.startBlock) * 256;
    final endOrder = _globalBlockIndex(r.chapter, r.endBlock) * 256;
    return ReaderTextSelection(
      anchor: ReaderSelectionEndpoint(
        blockId: 'ch${r.chapter}_b${r.startBlock}_c0',
        order: startOrder,
        start: r.startOffset,
        end: sameBlock ? r.endOffset : r.startOffset + 1,
      ),
      focus: ReaderSelectionEndpoint(
        blockId: 'ch${r.chapter}_b${r.endBlock}_c0',
        order: endOrder,
        start: sameBlock ? r.startOffset : math.max(0, r.endOffset - 1),
        end: r.endOffset,
      ),
    );
  }

  ReaderTextSelection _selectionForHighlight(TextHighlight h) {
    final doc = _doc;
    final resolved = doc == null ? null : resolveHighlightRange(doc, h);
    if (resolved != null) {
      return _selectionForResolvedHighlight(resolved);
    }
    return _selectionForResolvedHighlight(
      ResolvedHighlightRange(
        chapter: h.chapter,
        startBlock: h.startBlock,
        startOffset: h.startOffset,
        endBlock: h.endBlock,
        endOffset: h.endOffset,
      ),
    );
  }

  void _syncPersistentHighlights() {
    final doc = _doc;
    if (doc == null || _highlights.isEmpty) {
      _bodyRegistry.setPersistentHighlights(const <PersistentHighlightSpan>[]);
      return;
    }
    final isDark = _effectiveAnchorColors().isDark;
    final spans = <PersistentHighlightSpan>[];
    for (final h in _highlights) {
      final resolved = resolveHighlightRange(doc, h);
      if (resolved == null) continue;
      spans.add(
        PersistentHighlightSpan(
          id: h.id,
          color: h.color.fillColor(isDark),
          selection: _selectionForResolvedHighlight(resolved),
        ),
      );
    }
    _bodyRegistry.setPersistentHighlights(spans);
  }

  void _closeHighlightMenu({bool notify = true}) {
    if (_activeHighlightMenu == null &&
        _highlightMenuAnchorRects.isEmpty &&
        !_highlightColorDropdownOpen) {
      return;
    }
    void reset() {
      _activeHighlightMenu = null;
      _highlightMenuAnchorRects = const <Rect>[];
      _highlightColorDropdownOpen = false;
    }

    if (notify && mounted) {
      setState(reset);
    } else {
      reset();
    }
  }

  void _openHighlightMenu(TextHighlight target, Offset globalPosition) {
    _clearHighlights(notify: false);
    final stackContext = _stackKey.currentContext;
    final clipRect = _readerLocalClipRect();
    var rects = _bodyRegistry.computeSelectionOverlayRects(
      _selectionForHighlight(target),
      stackContext,
      clipRect: clipRect,
    );
    if (rects.isEmpty && stackContext != null) {
      final stackBox = stackContext.findRenderObject() as RenderBox?;
      if (stackBox != null && stackBox.attached) {
        final local = stackBox.globalToLocal(globalPosition);
        rects = <Rect>[Rect.fromCenter(center: local, width: 24, height: 24)];
      }
    }
    if (rects.isEmpty) return;
    _resetToolbarTimer();
    setState(() {
      _activeHighlightMenu = target;
      _highlightMenuAnchorRects = rects;
      _highlightColorDropdownOpen = false;
    });
  }

  Future<void> _copyHighlightMenuText(TextHighlight highlight) async {
    _closeHighlightMenu();
    final text = highlight.selectedText;
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showAppToast(context, '已复制');
  }

  Future<void> _editHighlightMenuNote(TextHighlight highlight) async {
    final repo = widget.annotationRepository;
    _closeHighlightMenu();
    if (repo == null) return;
    final result = await Navigator.of(context).push<WordNoteEditResult>(
      MaterialPageRoute<WordNoteEditResult>(
        builder: (_) => WordNotePage(
          word: highlight.selectedText,
          initialNote: highlight.note,
          initialTimestamp: highlight.updatedAt,
          initialColor: highlight.color,
          returnDetailedResult: true,
        ),
      ),
    );
    if (!mounted || result == null) return;
    await repo.updateHighlightNote(
      highlight.id,
      result.text,
      timestamp: result.timestamp,
      color: result.color,
    );
    if (!mounted) return;
    showAppToast(context, '阅读笔记已更新');
  }

  Future<void> _changeHighlightMenuColor(
    TextHighlight highlight,
    HighlightColor color,
  ) async {
    final repo = widget.annotationRepository;
    _closeHighlightMenu();
    if (repo == null) return;
    await repo.updateHighlightColor(highlight.id, color);
  }

  Future<bool> _confirmDelete({
    required String title,
    required String content,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _deleteHighlightFromMenu(TextHighlight highlight) async {
    final repo = widget.annotationRepository;
    _closeHighlightMenu();
    if (repo == null) return;
    final confirmed = await _confirmDelete(
      title: '删除阅读笔记',
      content: '确认删除该高亮与阅读笔记吗？此操作无法撤销。',
    );
    if (!confirmed || !mounted) return;
    await repo.deleteHighlight(highlight.id);
    if (!mounted) return;
    showAppToast(context, '已删除高亮笔记');
  }

  Future<String> _openNoteForText(String rawText) async {
    final key = rawText.trim();
    if (key.isEmpty) return '';
    final term = await widget.glossaryRepository.findMatchingTermForBook(
      widget.book.id,
      key,
      includeInactive: false,
    );
    final currentNote = term != null
        ? term.note
        : await widget.favoritesRepository.getNote(key, bookId: widget.book.id);
    if (!mounted) return currentNote;
    return _editWordNote(
      DictionaryEntry(
        word: key,
        phonetic: '',
        translation: '',
        definition: '',
        exchange: '',
      ),
      currentNote,
    );
  }

  void _handleBlankTap(Offset globalPosition) {
    if (_searchBarFocusNode.hasFocus) {
      _searchBarFocusNode.unfocus();
      return;
    }
    if (_activeLookupSnapshot != null) {
      _closeLookupPopup();
      return;
    }
    if (_activeHighlightMenu != null) {
      _closeHighlightMenu();
      return;
    }
    if (_hasVisibleBodySelection) {
      _clearHighlights();
      return;
    }
    if (_dragSelection != null) {
      _clearHighlights();
    }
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
      _dismissToolbar();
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
    ReaderTextSelection? highlight,
    Offset? tapPosition,
    int? cellIndex,
  }) {
    _resetToolbarTimer();
    if (_doubleTapAction != 'translate' && (!_quickLookup || word == null)) {
      _cancelPendingParagraphTap();
      unawaited(_toggleTranslation(locator, text, cellIndex: cellIndex));
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final key = cellIndex == null
        ? locator.encode()
        : '${locator.encode()}:c$cellIndex';
    if (_lastParagraphKey == key && now - _lastParagraphTapMs < 350) {
      _cancelPendingParagraphTap();
      if (_doubleTapAction == 'translate') {
        unawaited(_toggleTranslation(locator, text, cellIndex: cellIndex));
      } else if (_quickLookup && word != null) {
        unawaited(_lookupWord(
          word,
          selectionHighlight: highlight,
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
        if (_quickLookup && word != null) {
          unawaited(_lookupWord(
            word,
            selectionHighlight: highlight,
            tapPosition: tapPosition,
          ));
        } else if (tapPosition != null) {
          _handleBlankTap(tapPosition);
        }
      } else {
        unawaited(_toggleTranslation(locator, text, cellIndex: cellIndex));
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
    int cellIndex = 0,
    int leadingIndentChars = 0,
  }) {
    if (_hasVisibleBodySelection) {
      _cancelPendingParagraphTap();
      _clearHighlights();
      return;
    }
    if (_dragSelection != null) {
      _clearHighlights();
    }
    final hit = _inspectParagraphTap(
      tapContext,
      globalPosition,
      sourceText,
      sliceStart,
      leadingIndentChars: leadingIndentChars,
    );
    final hitWord = hit.inTextLine ? hit.word : null;
    ReaderTextSelection? selectionHighlight;
    if (hitWord != null && hit.wordRange != null) {
      final endpoint = ReaderSelectionEndpoint(
        blockId: 'ch${locator.chapter}_b${locator.paragraph}_c$cellIndex',
        order: _globalBlockIndex(locator.chapter, locator.paragraph) * 256 +
            cellIndex,
        start: hit.wordRange!.start,
        end: hit.wordRange!.end,
      );
      selectionHighlight =
          ReaderTextSelection(anchor: endpoint, focus: endpoint);
    }
    if (_activeLookupSnapshot != null) {
      if (_doubleTapAction == 'translate') {
        _cancelPendingParagraphTap();
        if (_quickLookup && hitWord != null) {
          unawaited(_lookupWord(
            hitWord,
            selectionHighlight: selectionHighlight,
            tapPosition: globalPosition,
          ));
        } else {
          _closeLookupPopup();
        }
        return;
      }
      if (!_quickLookup || hitWord == null) {
        _cancelPendingParagraphTap();
        _closeLookupPopup();
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final tapKey = 'popup:${locator.encode()}:$hitWord';
      if (_lastParagraphKey == tapKey && now - _lastParagraphTapMs < 350) {
        _cancelPendingParagraphTap();
        unawaited(_lookupWord(
          hitWord,
          selectionHighlight: selectionHighlight,
          tapPosition: globalPosition,
        ));
      } else {
        _lastParagraphKey = tapKey;
        _lastParagraphTapMs = now;
        _tapTimer?.cancel();
        _tapTimer = Timer(const Duration(milliseconds: 300), () {
          if (mounted) _closeLookupPopup();
        });
      }
      return;
    }
    final mode = blockTapModeFor(blockType);
    if (mode == BlockTapMode.lookupOnlyNonParagraph) {
      _cancelPendingParagraphTap();
      if (_quickLookup && hitWord != null) {
        unawaited(_lookupWord(
          hitWord,
          selectionHighlight: selectionHighlight,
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
      word: hitWord,
      highlight: selectionHighlight,
      tapPosition: globalPosition,
      cellIndex: blockType == EpubBlockType.tableRow ? cellIndex : null,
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

  ({bool inTextLine, String? word, ({int start, int end})? wordRange})
      _inspectParagraphTap(
    BuildContext tapContext,
    Offset globalPosition,
    String fullText,
    int sliceStart, {
    int leadingIndentChars = 0,
  }) {
    final paragraph =
        _findParagraphAt(tapContext.findRenderObject(), globalPosition);
    if (paragraph == null) {
      return (inTextLine: false, word: null, wordRange: null);
    }
    final local = paragraph.globalToLocal(globalPosition);
    final renderedPlain = paragraph.text.toPlainText();
    final safeIndent = leadingIndentChars.clamp(0, renderedPlain.length);
    if (safeIndent >= renderedPlain.length) {
      return (inTextLine: false, word: null, wordRange: null);
    }
    final contentBoxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: safeIndent, extentOffset: renderedPlain.length),
    );
    if (!pointHitsRenderedText(localPoint: local, lineBoxes: contentBoxes)) {
      return (inTextLine: false, word: null, wordRange: null);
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
      allowPreviousFallback: position.affinity == TextAffinity.upstream,
    );
    if (resolved == null) {
      return (inTextLine: true, word: null, wordRange: null);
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
      return (inTextLine: true, word: null, wordRange: null);
    }
    return (
      inTextLine: true,
      word: resolved.word,
      wordRange: (start: resolved.start, end: resolved.end),
    );
  }

  Future<_LookupSnapshot> _buildSnapshot(String raw) async {
    final sanitized = sanitizeLookupText(raw, _tokenRules);
    final word = sanitized.isNotEmpty ? sanitized : raw.trim();
    final found = await widget.dictionaryService.lookup(word);
    final entry = found ??
        DictionaryEntry(
          word: word,
          phonetic: '',
          translation: '',
          definition: '',
          exchange: '',
        );
    final glossaryTerm = await widget.glossaryRepository.findMatchingTermForBook(
      widget.book.id,
      word,
      includeInactive: false,
    );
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
    var note = glossaryTerm != null
        ? await widget.glossaryRepository.getStudyNoteForTerm(glossaryTerm.id)
        : '';
    if (note.trim().isEmpty) {
      note = await widget.favoritesRepository.getNote(
        headerWord,
        bookId: widget.book.id,
      );
    }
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
    ReaderTextSelection? selectionHighlight,
    Offset? tapPosition,
  }) async {
    final word = sanitizeLookupText(raw, _tokenRules);
    if (word.isEmpty) {
      if (selectionHighlight != null && mounted) {
        setState(() => _lookupHighlightSelection = null);
        _syncBodyHighlight();
      }
      return;
    }
    if (selectionHighlight != null && mounted) {
      setState(() => _lookupHighlightSelection = selectionHighlight);
      _syncBodyHighlight();
    }
    try {
      await widget.tokenRulesStore?.load();
      final snapshot = await _buildSnapshot(word);
      if (!mounted) return;
      setState(() {
        _activeLookupSnapshot = snapshot;
        _activeLookupTapPosition =
            tapPosition ?? MediaQuery.sizeOf(context).center(Offset.zero);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _activeLookupSnapshot = null;
        _lookupHighlightSelection = null;
      });
      _syncBodyHighlight();
      showAppToast(context, '查词失败：$error');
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

  Future<_LookupSnapshot?> _addGlossaryEntry(
    String word,
    GlossaryTerm? existing,
    String? fallbackTarget,
  ) async {
    final cleanWord = word.trim();
    if (cleanWord.isEmpty) return null;
    final matched =
        existing ??
        await widget.glossaryRepository.findMatchingTermForBook(
          widget.book.id,
          cleanWord,
          includeInactive: true,
        );
    if (!mounted) return null;

    final result = await _withToolbarPinned(
      () => showGlossaryTermEditorDialog(
        context,
        term: matched,
        initialSource: matched == null ? cleanWord : null,
        initialTarget: matched == null ? fallbackTarget : null,
        bookId: widget.book.id,
        collectionId: widget.book.collectionId,
        collectionName: widget.book.collectionName,
        repository: widget.glossaryRepository,
        allowDelete: matched != null,
      ),
    );
    if (!mounted || result == null) return null;

    try {
      if (result.deleted && matched != null) {
        await widget.glossaryRepository.delete(matched.id);
        if (mounted) {
          showAppToast(context, '已删除术语：${matched.source}');
        }
        return await _buildSnapshot(cleanWord);
      }
      final draft = result.draft;
      if (draft == null) return null;
      final saved = await widget.glossaryRepository.upsert(
        id: matched?.id,
        bookId: widget.book.id,
        collectionId: widget.book.collectionId,
        draft: draft,
      );
      await widget.favoritesRepository.updateTranslation(
        saved.source,
        saved.target,
      );
      if (mounted) {
        showAppToast(
          context,
          matched == null
              ? '已加入术语库：${saved.source}'
              : '已更新术语：${saved.source}，后续翻译立即生效',
        );
      }
      return await _buildSnapshot(cleanWord);
    } catch (error) {
      if (mounted) {
        showAppToast(context, '保存术语失败：$error');
      }
      return null;
    }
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
    final term = await widget.glossaryRepository.findMatchingTermForBook(
      widget.book.id,
      entry.word,
      includeInactive: false,
    );
    if (term != null) {
      await widget.glossaryRepository.updateNoteForWord(
        widget.book.id,
        term.source,
        result,
      );
    } else {
      await widget.favoritesRepository.setNote(
        entry.word,
        result,
        bookId: widget.book.id,
      );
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
      await widget.favoritesRepository.onFavoriteRemoved(displayWord);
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

  bool _isTranslatableBlock(EpubBlock block) => isAutoTranslatableBlock(block);

  List<ContextSentenceEntry> _collectPrecedingContext(
    int chapterIndex,
    int blockIndex,
  ) {
    final ctxMode = _translationOptions.slidingContextMode;
    if (ctxMode == SlidingContextMode.off) {
      return const <ContextSentenceEntry>[];
    }
    final doc = _doc;
    if (doc == null ||
        chapterIndex < 0 ||
        chapterIndex >= doc.chapters.length) {
      return const <ContextSentenceEntry>[];
    }
    final maxSentences = _translationOptions.slidingContextSentences.clamp(
      TranslationOptionsConfig.minSlidingContextSentences,
      TranslationOptionsConfig.maxSlidingContextSentences,
    );
    final chapter = doc.chapters[chapterIndex];
    final collectedReversed = <ContextSentenceEntry>[];
    var scannedBlocks = 0;
    final maxScanBlocks = math.max(6, maxSentences * 2);

    for (var idx = blockIndex - 1;
        idx >= 0 &&
            collectedReversed.length < maxSentences &&
            scannedBlocks < maxScanBlocks;
        idx--) {
      final prevBlock = chapter.blocks[idx];
      if (!isAutoTranslatableBlock(prevBlock)) continue;
      final sourceText = prevBlock.text.trim();
      if (sourceText.isEmpty) continue;
      scannedBlocks++;

      final slices = SentenceSplitter.splitFineSentences(sourceText);

      if (slices.isNotEmpty) {
        for (var s = slices.length - 1;
            s >= 0 && collectedReversed.length < maxSentences;
            s--) {
          final sentence = slices[s].text.trim();
          if (sentence.isEmpty) continue;
          collectedReversed.add(
            ContextSentenceEntry(source: sentence),
          );
        }
      } else {
        collectedReversed.add(
          ContextSentenceEntry(source: sourceText),
        );
      }
    }

    return collectedReversed.reversed.toList(growable: false);
  }

  ({int chapter, int block})? _parseCanvasTargetKey(String key) {
    final loc = EpubLocator.parse(key);
    if (loc != null) return (chapter: loc.chapter, block: loc.paragraph);
    final cell = parseTableCellTranslationKey(key);
    if (cell != null) return (chapter: cell.chapter, block: cell.paragraph);
    return null;
  }

  List<EpubInline>? _inlinesForTarget(
    EpubDocument? doc,
    int chapter,
    int block, {
    int? cellIndex,
  }) {
    if (doc == null ||
        chapter < 0 ||
        chapter >= doc.chapters.length ||
        block < 0 ||
        block >= doc.chapters[chapter].blocks.length) {
      return null;
    }
    final b = doc.chapters[chapter].blocks[block];
    if (cellIndex != null) {
      if (cellIndex < 0 || cellIndex >= b.cells.length) return null;
      return b.cells[cellIndex];
    }
    return b.inlines;
  }

  bool _isKeyVisibleForStreaming(int chapterIndex, int blockIndex) {
    if (_verticalScroll) {
      if (!_itemScrollController.isAttached) return true;
      final visible = _itemPositionsListener.itemPositions.value.map(
        (pos) => (
          index: pos.index,
          leadingEdge: pos.itemLeadingEdge,
          trailingEdge: pos.itemTrailingEdge,
        ),
      );
      return !shouldDeferScrollTranslation(
        visibleItems: visible,
        translatedGlobalIndex: _globalBlockIndex(chapterIndex, blockIndex),
      );
    }
    return !shouldDeferPagedTranslation(
      currentChapter: _chapterIndex,
      currentPageFirstBlock: _currentPageFirstBlock(),
      translatedChapter: chapterIndex,
      translatedBlock: blockIndex,
    );
  }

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
      if (_isTranslatableBlock(entry.block)) return entry.index;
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
    final throttleMs = error is ThermalThrottledException ? 15000 : 4000;
    if (now - _lastTranslationErrorAt < throttleMs) return;
    _lastTranslationErrorAt = now;
    if (!mounted) return;
    if (error is ThermalThrottledException) {
      showAppToast(context, '设备温度较高，已暂停自动预译，仍可手动点击翻译');
      return;
    }
    if (error is ModelNotLoadedException) {
      showAppToast(context, '当前为手动加载模式，请先在设置中加载模型');
      return;
    }
    showAppToast(context, '翻译失败：${error.toString()}');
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
    if (!_translationMode ||
        _isAutoTranslationSuppressed ||
        _refillScheduled ||
        !mounted) {
      return;
    }
    _refillScheduled = true;
    Future<void>.delayed(const Duration(milliseconds: 20), () {
      _refillScheduled = false;
      if (mounted && _translationMode && !_isAutoTranslationSuppressed) {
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

  String _blockBaseKey(String translationKey) {
    final cell = parseTableCellTranslationKey(translationKey);
    if (cell != null) {
      return 'canvas:${cell.chapter}:${cell.paragraph}';
    }
    return translationKey;
  }

  ValueNotifier<int> _blockNotifierFor(String blockKey) =>
      _blockVersionNotifiers.putIfAbsent(blockKey, () => ValueNotifier<int>(0));

  void _notifyBlockState(String translationKey) {
    final baseKey = _blockBaseKey(translationKey);
    final notifier = _blockVersionNotifiers[baseKey];
    if (notifier != null) {
      notifier.value++;
    }
  }

  void _refreshTranslationTargetUi(String translationKey) {
    if (!mounted) return;
    if (_verticalScroll) {
      _notifyBlockState(translationKey);
    } else {
      setState(() {});
    }
  }

  ({List<String> targets, String joined, bool allExpanded})?
      _buildPartiallyExpandedSentenceTargets({
    required String key,
    required int chapterIndex,
    required int blockIndex,
    required String fullTranslation,
    required List<String> fullSentenceTargets,
  }) {
    if (!_verticalScroll || !_translationOptions.sentenceInterleaveDisplay) {
      return null;
    }
    final doc = _doc;
    if (doc == null ||
        chapterIndex < 0 ||
        chapterIndex >= doc.chapters.length) {
      return null;
    }
    final chapter = doc.chapters[chapterIndex];
    if (blockIndex < 0 || blockIndex >= chapter.blocks.length) return null;
    final blockText = chapter.blocks[blockIndex].text;
    if (blockText.trim().isEmpty) return null;

    final safeTermCap = SentenceSplitter.effectiveSafeTermLimit(
      _translationOptions.maxTermsPerSentence,
    );
    final blockObj = chapter.blocks[blockIndex];
    final fixedOccs = _bookGlossaryTerms.isEmpty
        ? const <({int start, int end, String termId})>[]
        : fixedTermOccurrencesForText(blockText, _bookGlossaryTerms);
    final styleSpans = (_translationOptions.preserveInlineFormatTags &&
            blockObj.inlines.isNotEmpty &&
            blockObj.inlines.map((r) => r.text).join() == blockText)
        ? buildStyleSpansFromInlines(blockObj.inlines)
        : const <({int start, int end, bool italic, bool bold})>[];
    final enSents = SentenceSplitter.split(
      blockText,
      mergeMode: _translationOptions.sentenceMergeMode,
      fixedTermOccurrences: fixedOccs,
      maxTermsPerChunk: safeTermCap,
      styleSpans: styleSpans,
    );
    if (enSents.length < 2) return null;

    List<String> resolvedFull;
    if (fullSentenceTargets.length == enSents.length) {
      resolvedFull = fullSentenceTargets;
    } else {
      final items = _translationRenderCache.resolveInterleave(
        blockKey: key,
        sourceText: blockText,
        fullTranslation: fullTranslation,
        sentenceTargets: fullSentenceTargets.isEmpty ? null : fullSentenceTargets,
        mergeMode: _translationOptions.sentenceMergeMode,
        activeTerms: _bookGlossaryTerms,
        maxTermsPerChunk: safeTermCap,
        sourceInlines:
            _translationOptions.preserveInlineFormatTags ? blockObj.inlines : null,
        glossaryVersion: _glossaryVersion,
      );
      if (items == null || items.length != enSents.length) return null;
      resolvedFull = [for (final item in items) item.translation];
    }

    final viewportTop = _readerLocalClipRect()?.top ?? 0.0;
    final existing = _sentenceTranslations[key];
    final nextTargets = List<String>.filled(enSents.length, '');
    var expandedCount = 0;
    var anyChanged = false;
    final blockId = 'ch${chapterIndex}_b${blockIndex}_c0';

    for (var i = 0; i < enSents.length; i++) {
      final prev =
          (existing != null && i < existing.length) ? existing[i] : '';
      if (prev.trim().isNotEmpty) {
        nextTargets[i] = prev;
        expandedCount++;
        continue;
      }
      final candidate = resolvedFull[i];
      if (candidate.trim().isEmpty) continue;
      final rect = _bodyRegistry.computeBlockSpanRect(
        blockId,
        enSents[i].start,
        enSents[i].end,
        _stackKey.currentContext,
      );
      if (rect != null && rect.top >= viewportTop - 1.0) {
        nextTargets[i] = candidate;
        expandedCount++;
        anyChanged = true;
      }
    }

    if (!anyChanged && expandedCount == 0) return null;
    if (!anyChanged && expandedCount < enSents.length) return null;
    return (
      targets: nextTargets,
      joined: nextTargets.where((t) => t.trim().isNotEmpty).join(' '),
      allExpanded: expandedCount >= enSents.length,
    );
  }

  bool _applyTranslation(
    int chapterIndex,
    int blockIndex,
    String targetText, {
    List<String> sentenceTargets = const <String>[],
    bool allowDefer = true,
    int? cellIndex,
  }) {
    final key = cellIndex == null
        ? 'canvas:$chapterIndex:$blockIndex'
        : tableCellTranslationKey(chapterIndex, blockIndex, cellIndex);
    if (allowDefer && !_isKeyVisibleForStreaming(chapterIndex, blockIndex)) {
      if (cellIndex == null) {
        final partial = _buildPartiallyExpandedSentenceTargets(
          key: key,
          chapterIndex: chapterIndex,
          blockIndex: blockIndex,
          fullTranslation: targetText,
          fullSentenceTargets: sentenceTargets,
        );
        if (partial != null) {
          _translations[key] = partial.allExpanded ? targetText : partial.joined;
          _sentenceTranslations[key] =
              partial.allExpanded && sentenceTargets.isNotEmpty
                  ? sentenceTargets
                  : partial.targets;
          if (partial.allExpanded) {
            _deferredTranslations.remove(key);
            _deferredSentenceTranslations.remove(key);
          } else {
            _deferredTranslations[key] = targetText;
            if (sentenceTargets.isNotEmpty) {
              _deferredSentenceTranslations[key] = sentenceTargets;
            }
          }
          _refreshTranslationTargetUi(key);
          _scheduleSelectionBarRefresh();
          return true;
        }
      }
      _deferredTranslations[key] = targetText;
      if (sentenceTargets.isNotEmpty) {
        _deferredSentenceTranslations[key] = sentenceTargets;
      } else {
        _deferredSentenceTranslations.remove(key);
      }
      return false;
    }
    _deferredTranslations.remove(key);
    _deferredSentenceTranslations.remove(key);
    _translations[key] = targetText;
    if (sentenceTargets.isNotEmpty) {
      _sentenceTranslations[key] = sentenceTargets;
    } else {
      _sentenceTranslations.remove(key);
    }
    _refreshTranslationTargetUi(key);
    _scheduleSelectionBarRefresh();
    return true;
  }

  void _flushVisibleDeferredTranslations() {
    if (_deferredTranslations.isEmpty || !mounted) return;
    if (_verticalScroll) {
      if (!_itemScrollController.isAttached) return;
      final positions = _itemPositionsListener.itemPositions.value;
      final visible = positions.map(
        (pos) => (
          index: pos.index,
          leadingEdge: pos.itemLeadingEdge,
          trailingEdge: pos.itemTrailingEdge,
        ),
      );
      final anchorIndex = firstUnclippedScrollIndex(visible);
      if (anchorIndex == null) return;
      final toPromote = <String, String>{};
      final toPromoteSent = <String, List<String>>{};
      final partialUpdated = <String>{};
      final partialDone = <String>{};
      for (final entry in _deferredTranslations.entries) {
        final loc = _parseCanvasTargetKey(entry.key);
        if (loc == null) continue;
        final gIdx = _globalBlockIndex(loc.chapter, loc.block);
        if (gIdx >= anchorIndex) {
          toPromote[entry.key] = entry.value;
          final sent = _deferredSentenceTranslations[entry.key];
          if (sent != null) toPromoteSent[entry.key] = sent;
        } else if (_translationOptions.sentenceInterleaveDisplay &&
            !entry.key.contains(':cell:')) {
          final isStraddling = positions.any(
            (p) => p.index == gIdx && p.itemTrailingEdge > 0.0,
          );
          if (!isStraddling) continue;
          final partial = _buildPartiallyExpandedSentenceTargets(
            key: entry.key,
            chapterIndex: loc.chapter,
            blockIndex: loc.block,
            fullTranslation: entry.value,
            fullSentenceTargets:
                _deferredSentenceTranslations[entry.key] ?? const <String>[],
          );
          if (partial == null) continue;
          _translations[entry.key] =
              partial.allExpanded ? entry.value : partial.joined;
          _sentenceTranslations[entry.key] = partial.targets;
          partialUpdated.add(entry.key);
          if (partial.allExpanded) {
            partialDone.add(entry.key);
          }
        }
      }
      if (toPromote.isEmpty && partialUpdated.isEmpty) return;
      for (final key in toPromote.keys) {
        _deferredTranslations.remove(key);
        _deferredSentenceTranslations.remove(key);
      }
      for (final key in partialDone) {
        _deferredTranslations.remove(key);
        _deferredSentenceTranslations.remove(key);
      }
      _translations.addAll(toPromote);
      _sentenceTranslations.addAll(toPromoteSent);
      for (final key in {...toPromote.keys, ...partialUpdated}) {
        _notifyBlockState(key);
      }
      _scheduleSelectionBarRefresh();
      return;
    }

    final firstBlock = _currentPageFirstBlock();
    final toPromote = <String, String>{};
    final toPromoteSent = <String, List<String>>{};
    for (final entry in _deferredTranslations.entries) {
      final loc = _parseCanvasTargetKey(entry.key);
      if (loc == null) continue;
      if (loc.chapter == _chapterIndex && loc.block >= firstBlock) {
        toPromote[entry.key] = entry.value;
        final sent = _deferredSentenceTranslations[entry.key];
        if (sent != null) toPromoteSent[entry.key] = sent;
      }
    }
    if (toPromote.isEmpty) return;
    for (final key in toPromote.keys) {
      _deferredTranslations.remove(key);
      _deferredSentenceTranslations.remove(key);
    }
    _translations.addAll(toPromote);
    _sentenceTranslations.addAll(toPromoteSent);
    final doc = _doc;
    if (doc != null) {
      unawaited(_repaginateCurrentChapter(doc, Theme.of(context)));
    } else {
      setState(() {});
      _scheduleSelectionBarRefresh();
    }
  }

  Future<void> _autoTranslateAhead() async {
    if (!_translationMode || _isAutoTranslationSuppressed || !mounted) return;
    if (_modelRuntimeConfig.loadPolicy == ModelLoadPolicy.manual &&
        !widget.translationService.isModelLoaded) {
      return;
    }
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return;

    _pruneDistantTranslationTasks();

    final slots = _translationQueueSize - _autoInFlight.length;
    if (slots <= 0) return;

    bool isKeyIdle(String key) =>
        !_translations.containsKey(key) &&
        !_deferredTranslations.containsKey(key) &&
        !_busy.contains(key) &&
        !_retranslateBusy.contains(key) &&
        !_autoInFlight.contains(key);

    List<
        ({
          int chapter,
          int block,
          int? cellIndex,
          String text,
          List<EpubInline> inlines,
        })> collectTargetsForBlock(int chapterIdx, int blockIdx) {
      final block = doc.chapters[chapterIdx].blocks[blockIdx];
      if (!_isTranslatableBlock(block)) return const [];
      if (block.type == EpubBlockType.tableRow) {
        final out = <({
          int chapter,
          int block,
          int? cellIndex,
          String text,
          List<EpubInline> inlines,
        })>[];
        for (var c = 0; c < block.cells.length; c++) {
          final cellText = block.cells[c].map((r) => r.text).join();
          if (!isAutoTranslatableTableCell(cellText)) continue;
          final key = tableCellTranslationKey(chapterIdx, blockIdx, c);
          if (isKeyIdle(key)) {
            out.add((
              chapter: chapterIdx,
              block: blockIdx,
              cellIndex: c,
              text: cellText,
              inlines: block.cells[c],
            ));
          }
        }
        return out;
      }
      final key = 'canvas:$chapterIdx:$blockIdx';
      if (!isKeyIdle(key) || block.text.trim().isEmpty) return const [];
      return [
        (
          chapter: chapterIdx,
          block: blockIdx,
          cellIndex: null,
          text: block.text,
          inlines: block.inlines,
        ),
      ];
    }

    Future<void> translateOne(
      ({
        int chapter,
        int block,
        int? cellIndex,
        String text,
        List<EpubInline> inlines,
      }) target,
    ) async {
      if (!_translationMode || !mounted) return;
      final key = target.cellIndex == null
          ? 'canvas:${target.chapter}:${target.block}'
          : tableCellTranslationKey(
              target.chapter,
              target.block,
              target.cellIndex!,
            );
      if (!isKeyIdle(key) || target.text.trim().isEmpty) return;
      _autoInFlight.add(key);
      await _executeBlockTranslation(
        chapter: target.chapter,
        block: target.block,
        text: target.text,
        cellIndex: target.cellIndex,
        blockInlines: target.inlines,
        manual: false,
        force: false,
        allowDefer: true,
        autoInFlightGuard: true,
      );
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

    final blockCandidates = _verticalScroll
        ? collectScrollAutoTranslateTargets(
            chapterBlockCounts: [
              for (final c in doc.chapters) c.blocks.length,
            ],
            isTranslatable: (c, b) => collectTargetsForBlock(c, b).isNotEmpty,
            startChapter: startChapter,
            startBlock: startBlock,
            maxTargets: slots,
          )
        : [
            for (var i = startBlock;
                i < doc.chapters[startChapter].blocks.length && i < startBlock + 48;
                i++)
              if (collectTargetsForBlock(startChapter, i).isNotEmpty)
                (chapter: startChapter, block: i),
          ].take(slots).toList();

    final targets = <({
      int chapter,
      int block,
      int? cellIndex,
      String text,
      List<EpubInline> inlines,
    })>[];
    for (final b in blockCandidates) {
      for (final item in collectTargetsForBlock(b.chapter, b.block)) {
        targets.add(item);
        if (targets.length >= slots) break;
      }
      if (targets.length >= slots) break;
    }

    for (final target in targets) {
      unawaited(translateOne(target));
    }
  }

  Future<TranslationBlockResult?> _executeBlockTranslation({
    required int chapter,
    required int block,
    required String text,
    int? cellIndex,
    List<EpubInline>? blockInlines,
    required bool manual,
    required bool force,
    required bool allowDefer,
    bool autoInFlightGuard = false,
  }) async {
    final key = cellIndex == null
        ? 'canvas:$chapter:$block'
        : tableCellTranslationKey(chapter, block, cellIndex);
    final inlines = blockInlines ??
        _inlinesForTarget(_doc, chapter, block, cellIndex: cellIndex);
    final prevText = force ? _translations[key] : null;
    final prevSentences = force ? _sentenceTranslations[key] : null;

    if (force) {
      _busyDelayTimers.remove(key)?.cancel();
      _retranslateBusy.add(key);
      _refreshTranslationTargetUi(key);
    } else {
      _busyDelayTimers.remove(key)?.cancel();
      _pending.add(key);
      _busyDelayTimers[key] = Timer(const Duration(milliseconds: 240), () {
        _busyDelayTimers.remove(key);
        if (!mounted || !_pending.contains(key)) return;
        if (!manual &&
            (_isAutoTranslationSuppressed ||
                !_translationMode ||
                !_isKeyVisibleForStreaming(chapter, block))) {
          return;
        }
        _busy.add(key);
        _refreshTranslationTargetUi(key);
      });
    }

    try {
      final results = await widget.translationService.translateBlocks(
        bookId: widget.book.id,
        blocks: [text],
        blockInlines: inlines == null ? null : [inlines],
        precedingContextProvider: () =>
            _collectPrecedingContext(chapter, block),
        cfiStart: key,
        force: force,
        style: _translationOptions.translationStyle,
        taskKey: key,
        manual: manual,
        onSentenceProgress: (
          _,
          partialText,
          sentenceTargets,
          completedSentences,
          totalSentences,
        ) {
          if (!mounted || totalSentences <= 1) return;
          if (!manual &&
              (!_translationMode || _isAutoTranslationSuppressed)) {
            return;
          }
          final fullyVisible = _isKeyVisibleForStreaming(chapter, block);
          if (!manual && !fullyVisible) {
            if (_verticalScroll &&
                _translationOptions.sentenceInterleaveDisplay &&
                cellIndex == null) {
              final partial = _buildPartiallyExpandedSentenceTargets(
                key: key,
                chapterIndex: chapter,
                blockIndex: block,
                fullTranslation: partialText,
                fullSentenceTargets: sentenceTargets,
              );
              if (partial == null) return;
              _pending.remove(key);
              _busyDelayTimers.remove(key)?.cancel();
              _busy.add(key);
              _translations[key] = partial.joined;
              _sentenceTranslations[key] = partial.targets;
              _streamingKeys.add(key);
              _streamingProgress[key] = (
                done: completedSentences,
                total: totalSentences,
              );
              _refreshTranslationTargetUi(key);
            }
            return;
          }
          _busyDelayTimers.remove(key)?.cancel();
          if (!force) {
            _pending.remove(key);
            _busy.add(key);
          }
          if (_verticalScroll) {
            _translations[key] = partialText;
            _sentenceTranslations[key] = sentenceTargets;
          }
          _streamingKeys.add(key);
          _streamingProgress[key] = (
            done: completedSentences,
            total: totalSentences,
          );
          _refreshTranslationTargetUi(key);
        },
      );
      final result = results.isEmpty ? null : results.first;
      _busyDelayTimers.remove(key)?.cancel();
      if (!force) _pending.remove(key);
      _streamingKeys.remove(key);
      _streamingProgress.remove(key);
      if (!mounted) return result;
      if (force) {
        _retranslateBusy.remove(key);
      } else {
        _busy.remove(key);
      }
      if (result != null && result.targetText.isNotEmpty) {
        final expanded = _applyTranslation(
          chapter,
          block,
          result.targetText,
          sentenceTargets: result.sentenceTargets,
          allowDefer: allowDefer,
          cellIndex: cellIndex,
        );
        if (!manual && expanded) {
          _scheduleAutoRepaginate();
        }
      } else {
        _refreshTranslationTargetUi(key);
      }
      if (manual && !_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          await _repaginateCurrentChapter(
            doc,
            Theme.of(context),
            focusLocator: ReadingLocator(
              chapter: chapter,
              block: block,
              offset: 0,
            ),
            focusCellIndex: cellIndex,
          );
        }
      }
      return result;
    } catch (error) {
      _busyDelayTimers.remove(key)?.cancel();
      if (!force) _pending.remove(key);
      if (_streamingKeys.remove(key)) {
        _streamingProgress.remove(key);
        if (force) {
          if (prevText != null) {
            _translations[key] = prevText;
          } else {
            _translations.remove(key);
          }
          if (prevSentences != null) {
            _sentenceTranslations[key] = prevSentences;
          } else {
            _sentenceTranslations.remove(key);
          }
        } else {
          _translations.remove(key);
          _sentenceTranslations.remove(key);
        }
      }
      if (force) {
        _retranslateBusy.remove(key);
      } else {
        _busy.remove(key);
      }
      _refreshTranslationTargetUi(key);
      _reportTranslationError(error);
      return null;
    } finally {
      if (autoInFlightGuard) {
        _autoInFlight.remove(key);
      }
      if (force) {
        if (_retranslateBusy.remove(key)) {
          _refreshTranslationTargetUi(key);
        }
      } else if (!manual) {
        if (_busy.remove(key)) {
          _refreshTranslationTargetUi(key);
        }
        if (mounted && _translationMode) {
          _scheduleQueueRefill();
        }
      }
    }
  }

  Future<void> _retranslate(
    EpubLocator locator,
    String text, {
    int? cellIndex,
  }) async {
    final key = cellIndex == null
        ? locator.encode()
        : tableCellTranslationKey(locator.chapter, locator.paragraph, cellIndex);
    if (text.trim().isEmpty) return;
    if (_retranslateBusy.contains(key) ||
        _busy.contains(key) ||
        _autoInFlight.contains(key)) {
      return;
    }
    await _executeBlockTranslation(
      chapter: locator.chapter,
      block: locator.paragraph,
      text: text,
      cellIndex: cellIndex,
      manual: true,
      force: true,
      allowDefer: false,
    );
  }

  Future<void> _retranslateSentence(
    EpubLocator locator,
    String blockText,
    int sentenceIndex,
  ) async {
    final key = locator.encode();
    final sentenceBusyKey = '$key#$sentenceIndex';
    if (blockText.trim().isEmpty) return;
    if (_retranslateBusy.contains(key) ||
        _retranslateSentenceBusy.contains(sentenceBusyKey) ||
        _busy.contains(key) ||
        _autoInFlight.contains(key)) {
      return;
    }
    _retranslateSentenceBusy.add(sentenceBusyKey);
    _refreshTranslationTargetUi(key);
    try {
      final result = await widget.translationService.retranslateSingleSentence(
        bookId: widget.book.id,
        blockText: blockText,
        sentenceIndex: sentenceIndex,
        existingSentenceTargets:
            _sentenceTranslations[key] ?? const <String>[],
        blockInlines: _inlinesForTarget(
          _doc,
          locator.chapter,
          locator.paragraph,
        ),
        precedingContextProvider: () =>
            _collectPrecedingContext(locator.chapter, locator.paragraph),
        cfiStart: key,
        style: _translationOptions.translationStyle,
        taskKey: sentenceBusyKey,
      );
      if (!mounted || result == null || result.targetText.isEmpty) return;
      _retranslateSentenceBusy.remove(sentenceBusyKey);
      _applyTranslation(
        locator.chapter,
        locator.paragraph,
        result.targetText,
        sentenceTargets: result.sentenceTargets,
        allowDefer: false,
      );
      if (!_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          await _repaginateCurrentChapter(
            doc,
            Theme.of(context),
            focusLocator: ReadingLocator(
              chapter: locator.chapter,
              block: locator.paragraph,
              offset: 0,
            ),
          );
        }
      }
    } catch (error) {
      _reportTranslationError(error);
    } finally {
      if (_retranslateSentenceBusy.remove(sentenceBusyKey)) {
        _refreshTranslationTargetUi(key);
      }
    }
  }

  Future<void> _toggleTranslation(
    EpubLocator locator,
    String text, {
    int? cellIndex,
  }) async {
    final key = cellIndex == null
        ? locator.encode()
        : tableCellTranslationKey(locator.chapter, locator.paragraph, cellIndex);
    _resetToolbarTimer();
    var revealedHidden = false;
    if (_hideTranslations) {
      revealedHidden = true;
      setState(() => _hideTranslations = false);
      unawaited(widget.repository.setHideTranslations(false));
      showAppToast(context, '已自动显示译文');
    }
    final deferred = _deferredTranslations.remove(key);
    final deferredSent = _deferredSentenceTranslations.remove(key);
    if (deferred != null) {
      _applyTranslation(
        locator.chapter,
        locator.paragraph,
        deferred,
        sentenceTargets: deferredSent ?? const <String>[],
        allowDefer: false,
        cellIndex: cellIndex,
      );
      if (mounted && !_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          unawaited(
            _repaginateCurrentChapter(
              doc,
              Theme.of(context),
              focusLocator: ReadingLocator(
                chapter: locator.chapter,
                block: locator.paragraph,
                offset: 0,
              ),
              focusCellIndex: cellIndex,
            ),
          );
        }
      }
      return;
    }
    if (_translations.containsKey(key)) {
      if (revealedHidden && mounted && !_verticalScroll) {
        final doc = _doc;
        if (doc != null) {
          unawaited(
            _repaginateCurrentChapter(
              doc,
              Theme.of(context),
              focusLocator: ReadingLocator(
                chapter: locator.chapter,
                block: locator.paragraph,
                offset: 0,
              ),
              focusCellIndex: cellIndex,
            ),
          );
        }
      }
      return;
    }
    if (_busy.contains(key) ||
        _retranslateBusy.contains(key) ||
        _autoInFlight.contains(key)) {
      return;
    }
    await _executeBlockTranslation(
      chapter: locator.chapter,
      block: locator.paragraph,
      text: text,
      cellIndex: cellIndex,
      manual: true,
      force: false,
      allowDefer: false,
    );
  }



  Future<void> _toggleFlow() async {
    _switchingViewMode = true;
    _pinnedTocIndex = null;
    _cancelAutoBusyIndicators();
    _streamingKeys.clear();
    _streamingProgress.clear();
    widget.translationService.cancelPending(abortActive: false);
    final locator = _settingsAnchorLocator ?? _captureLocator();
    _settingsAnchorLocator = null;
    _pendingLocator = locator;
    _pendingScrollOriginFraction = 0.0;
    final doc = _doc;
    _chapterIndex = (doc != null && doc.chapters.isNotEmpty)
        ? locator.chapter.clamp(0, doc.chapters.length - 1)
        : locator.chapter;
    _activeScrollBookmarkTarget.value = null;
    setState(() {
      _closeHighlightMenu(notify: false);
      _clearHighlights(notify: false);
      _verticalScroll = !_verticalScroll;
      _pageIndex = 0;
      _pagingRevision = -1;
    });
    _pruneDistantTranslationTasks();
    await widget.repository.setVerticalScroll(_verticalScroll);
    await _saveLocator(locator);
    _syncVolumeKeys();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _switchingViewMode = false;
      if (_translationMode && !_isAutoTranslationSuppressed) {
        _scheduleQueueRefill();
      }
    });
  }



  ThemeData _resolveReaderTheme(AnchorColors colors) {
    final uiFontFamily = AppFontCatalog.resolveUiFontFamily(
      _uiFontId,
      _customFonts,
    );
    final cachedColors = _cachedReaderColors;
    final cachedTheme = _cachedReaderTheme;
    if (cachedColors == colors &&
        _cachedReaderUiFontFamily == uiFontFamily &&
        cachedTheme != null) {
      return cachedTheme;
    }
    final built = buildAnchorTheme(colors: colors, fontFamily: uiFontFamily);
    _cachedReaderColors = colors;
    _cachedReaderUiFontFamily = uiFontFamily;
    _cachedReaderTheme = built;
    return built;
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final colors = _effectiveAnchorColors(context);
    final theme = _resolveReaderTheme(colors);
    final screenSize = MediaQuery.sizeOf(context);
    final outerContext = context;
    final viewportClipTop = _viewportTopClip(outerContext);
    final viewportClipBottom = _viewportBottomClip(outerContext);
    final builtInStatusHeight = _effectiveTopSystemInset(outerContext);
    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemOverlayStyleForSurface(colors.paper, colors.paper),
        child: PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_scaffoldKey.currentState?.isEndDrawerOpen ?? false) {
          _scaffoldKey.currentState?.closeEndDrawer();
          return;
        }
        if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
          _scaffoldKey.currentState?.closeDrawer();
          return;
        }
        if (_activeLookupSnapshot != null) {
          _closeLookupPopup();
          return;
        }
        if (!_toolbarVisible) {
          _showToolbar();
          return;
        }
        await _exitReader();
      },
      child: Listener(
        onPointerDown: (_) => _activePointerCount++,
        onPointerUp: _onGlobalPointerUpOrCancel,
        onPointerCancel: _onGlobalPointerUpOrCancel,
        child: Stack(
          children: [
          Scaffold(
      key: _scaffoldKey,
      resizeToAvoidBottomInset: false,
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
          if (_advancedMode)
            IconButton(
              tooltip: '段落编辑模式',
              onPressed: doc == null
                  ? null
                  : () => unawaited(_openParagraphEditor()),
              icon: const Icon(Icons.edit_note_rounded),
            ),
          IconButton(
            tooltip: '术语与译风',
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
          ValueListenableBuilder<({int chapter, int block})?>(
            valueListenable: _activeScrollBookmarkTarget,
            builder: (context, _, _) {
              final activeBookmark = _currentMatchingBookmark();
              final bookmarked = activeBookmark != null;
              return IconButton(
                tooltip: bookmarked ? '移除书签' : '添加书签',
                onPressed: doc == null
                    ? null
                    : () => unawaited(_toggleCurrentBookmark()),
                icon: Icon(
                  bookmarked ? Icons.bookmark : Icons.bookmark_border,
                  color: bookmarked ? theme.colorScheme.primary : null,
                ),
              );
            },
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
        if (mounted) {
          setState(() => _tocOpen = open);
        }
        _syncAutoTranslationPause();
        if (!open) {
          _modalOpen = false;
          _syncVolumeKeys();
          _resetToolbarTimer();
        }
      },
      endDrawer: doc == null
          ? null
          : RepaintBoundary(child: _buildSearchDrawer()),
      endDrawerEnableOpenDragGesture: false,
      onEndDrawerChanged: (open) {
        if (mounted) {
          setState(() {
            _searchDrawerOpen = open;
            if (!open) {
              if (_searchMatches.isNotEmpty) {
                _searchSessionActive = true;
                if (_searchActiveIndex < 0 ||
                    _searchActiveIndex >= _searchMatches.length) {
                  _searchActiveIndex = 0;
                }
              } else if (_searchQuery.trim().isEmpty) {
                _searchSessionActive = false;
                _searchActiveIndex = -1;
              }
            }
          });
        }
        _syncAutoTranslationPause();
        if (!open) {
          _modalOpen = false;
          _syncVolumeKeys();
          _resetToolbarTimer();
        }
      },
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTapUp: (details) => _handleBlankTap(details.globalPosition),
        onLongPressStart: _onBodyLongPressStart,
        onLongPressMoveUpdate: _onBodyLongPressMoveUpdate,
        onLongPressEnd: _onBodyLongPressEnd,
        onLongPressCancel: _onBodyLongPressCancel,
        child: Stack(
          key: _stackKey,
          children: [
            Positioned.fill(
              child: RepaintBoundary(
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
            ),
            if (!_verticalScroll &&
                _topInfoPlacement == TopInfoPlacement.pageTop)
              Positioned(
                top: _effectiveTopSystemInset(outerContext) + 12,
                left: 32,
                right: 32,
                child: IgnorePointer(
                  child: Text(
                    '$_bookTitle · $_chapterTitle',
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
            if (!_verticalScroll &&
                _bottomInfoLayout != BottomInfoLayout.hidden &&
                _bottomInfoLayout != BottomInfoLayout.builtInBar)
              Positioned(
                bottom: MediaQuery.paddingOf(context).bottom + 8,
                left: 24,
                right: 24,
                child: IgnorePointer(
                  child: _buildPagedBottomInfo(theme),
                ),
              ),
            if (_verticalScroll &&
                (_scrollInfoMode == ScrollInfoMode.floatingRight ||
                    _scrollInfoMode == ScrollInfoMode.floatingLeft))
              Positioned(
                bottom: MediaQuery.paddingOf(context).bottom + 10,
                right: _scrollInfoMode == ScrollInfoMode.floatingRight
                    ? 12
                    : null,
                left: _scrollInfoMode == ScrollInfoMode.floatingLeft
                    ? 12
                    : null,
                child: IgnorePointer(
                  child: ValueListenableBuilder<
                      ({double chapterRemainPct, double totalPct})>(
                    valueListenable: _scrollProgress,
                    builder: (context, prog, _) {
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceElevated.withValues(alpha: 0.86),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: theme.colorScheme.outlineVariant,
                            width: 0.8,
                          ),
                        ),
                        child: _FixedSeparatorProgressRow(
                          leftText:
                              '本章剩余 ${prog.chapterRemainPct.toStringAsFixed(1)}%',
                          leftTemplate: '本章剩余 100.0%',
                          rightText: '总 ${prog.totalPct.toStringAsFixed(1)}%',
                          rightTemplate: '总 100.0%',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            if (_dragSelection != null)
              Positioned.fill(
                child: ClipRect(
                  clipper: _MarginClipper(
                    top: viewportClipTop,
                    bottom: viewportClipBottom,
                  ),
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      _pageScrollOffset,
                      _scrollVisualShiftY,
                    ]),
                    builder: (selectionCtx, child) {
                      final currentPage = _pageScrollOffset.value;
                      final dx = (!_verticalScroll &&
                              !_draggingHandle &&
                              _selectionOverlayPageIndex != null)
                          ? (_selectionOverlayPageIndex! - currentPage) *
                              screenSize.width
                          : 0.0;
                      final dy = _verticalScroll && !_draggingHandle
                          ? _scrollVisualShiftY.value
                          : 0.0;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (_activeDragAnchor == null) ...[
                            _buildBodySelectionHandle(
                              selectionCtx,
                              isStart: true,
                              dx: dx,
                              dy: dy,
                            ),
                            _buildBodySelectionHandle(
                              selectionCtx,
                              isStart: false,
                              dx: dx,
                              dy: dy,
                            ),
                          ],
                          if (_selectionBarVisible &&
                              _barAnchorRects.isNotEmpty)
                            Builder(
                              builder: (_) {
                                final selection = _dragSelection!;
                                final blocks =
                                    _documentBlocksForSelection(selection);
                                final selectedText =
                                    selection.extractSelectedText(blocks);
                                final canExpand =
                                    canExpandSelection(selection, blocks);
                                final canLookup = isSelectionLookupEligible(
                                  selectedText,
                                );
                                final pos = computeFloatingBarPosition(
                                  highlightRects: _barAnchorRects,
                                  containerSize: screenSize,
                                  barSize: SelectionActionBar.estimateSize(
                                    showExpand: canExpand,
                                    showLookup: canLookup,
                                  ),
                                  safePadding: EdgeInsets.fromLTRB(
                                    0,
                                    viewportClipTop,
                                    0,
                                    viewportClipBottom,
                                  ),
                                  startHandleAnchorRect: _startHandleRect,
                                  endHandleAnchorRect: _endHandleRect,
                                );
                                return Positioned(
                                  left: pos.dx + dx,
                                  top: pos.dy + dy,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {},
                                    child: SelectionActionBar(
                                      onCopy: _copySelectedBodyText,
                                      onExpand: canExpand
                                          ? _expandSelectedBodyText
                                          : null,
                                      onLookup: canLookup
                                          ? () => unawaited(
                                              _lookupSelectedBodyText())
                                          : null,
                                      onNote: () =>
                                          unawaited(_noteSelectedBodyText()),
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            if (_activeHighlightMenu != null &&
                _highlightMenuAnchorRects.isNotEmpty)
              Positioned.fill(
                child: ClipRect(
                  clipper: _MarginClipper(
                    top: viewportClipTop,
                    bottom: viewportClipBottom,
                  ),
                  child: ListenableBuilder(
                    listenable: _scrollVisualShiftY,
                    builder: (_, _) {
                      final activeHighlight = _activeHighlightMenu!;
                      final dy =
                          _verticalScroll ? _scrollVisualShiftY.value : 0.0;
                      final barSize = HighlightActionBar.estimateSize();
                      final barPos = computeFloatingBarPosition(
                        highlightRects: _highlightMenuAnchorRects,
                        containerSize: screenSize,
                        barSize: barSize,
                        safePadding: EdgeInsets.fromLTRB(
                          0,
                          viewportClipTop,
                          0,
                          viewportClipBottom,
                        ),
                      );
                      final barTop = barPos.dy + dy;
                      final dropdownW = HighlightColorDropdown.width;
                      final dropdownH =
                          HighlightColorDropdown.estimatedHeight();
                      final dropdownLeft = (barPos.dx +
                              (barSize.width - dropdownW) / 2)
                          .clamp(
                            8.0,
                            math.max(8.0, screenSize.width - dropdownW - 8.0),
                          )
                          .toDouble();
                      final maxDropdownBottom =
                          screenSize.height - viewportClipBottom - 8.0;
                      final belowTop = barTop + barSize.height + 6.0;
                      final aboveTop = math.max(
                        viewportClipTop + 8.0,
                        barTop - dropdownH - 6.0,
                      );
                      final dropdownTop =
                          belowTop + dropdownH <= maxDropdownBottom
                              ? belowTop
                              : aboveTop;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: barPos.dx,
                            top: barTop,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {},
                              child: HighlightActionBar(
                                activeColor: activeHighlight.color,
                                colorDropdownOpen:
                                    _highlightColorDropdownOpen,
                                onCopy: () => unawaited(
                                  _copyHighlightMenuText(activeHighlight),
                                ),
                                onEdit: () => unawaited(
                                  _editHighlightMenuNote(activeHighlight),
                                ),
                                onToggleColors: () => setState(() {
                                  _highlightColorDropdownOpen =
                                      !_highlightColorDropdownOpen;
                                }),
                                onDelete: () => unawaited(
                                  _deleteHighlightFromMenu(activeHighlight),
                                ),
                              ),
                            ),
                          ),
                          if (_highlightColorDropdownOpen)
                            Positioned(
                              left: dropdownLeft,
                              top: dropdownTop,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () {},
                                child: HighlightColorDropdown(
                                  activeColor: activeHighlight.color,
                                  onSelect: (color) => unawaited(
                                    _changeHighlightMenuColor(
                                      activeHighlight,
                                      color,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            if (_statusBarMode == StatusBarMode.builtIn)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _BuiltInStatusBar(
                  backgroundColor: _themeBackground,
                  height: builtInStatusHeight,
                  leftBuilder: _buildBuiltInStatusLeftWidget,
                  scrollProgress: _scrollProgress,
                  status: _systemStatus,
                ),
              ),
            if (_searchSessionActive && !_searchDrawerOpen)
              Positioned(
                top: _effectiveTopSystemInset(outerContext) +
                    (_toolbarVisible ? _topToolbarHeight + 8 : 8),
                left: 12,
                right: 12,
                child: RepaintBoundary(child: _buildSearchSessionBar(theme)),
              ),
            if (!_showEntryOverlay && _effectiveEdgePaging) ...[
              Positioned(
                left: 0,
                top: _effectiveTopSystemInset(outerContext) + kToolbarHeight,
                bottom:
                    _bottomBarHeight + MediaQuery.paddingOf(outerContext).bottom,
                width: _typography.marginLeft,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    if (_activeLookupSnapshot != null) {
                      _closeLookupPopup();
                      return;
                    }
                    if (_activeHighlightMenu != null) {
                      _closeHighlightMenu();
                      return;
                    }
                    if (_hasVisibleBodySelection) {
                      _clearHighlights();
                      return;
                    }
                    if (_dragSelection != null) {
                      _clearHighlights();
                    }
                    _performAction(
                      _edgeLeftNext
                          ? ReaderAction.nextPage
                          : ReaderAction.prevPage,
                    );
                  },
                ),
              ),
              Positioned(
                right: 0,
                top: _effectiveTopSystemInset(outerContext) + kToolbarHeight,
                bottom:
                    _bottomBarHeight + MediaQuery.paddingOf(outerContext).bottom,
                width: _typography.marginRight,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () {
                    if (_activeLookupSnapshot != null) {
                      _closeLookupPopup();
                      return;
                    }
                    if (_activeHighlightMenu != null) {
                      _closeHighlightMenu();
                      return;
                    }
                    if (_hasVisibleBodySelection) {
                      _clearHighlights();
                      return;
                    }
                    if (_dragSelection != null) {
                      _clearHighlights();
                    }
                    _performAction(ReaderAction.nextPage);
                  },
                ),
              ),
            ],
            if (_activeLookupSnapshot != null)
              Positioned.fill(
                child: _WordPopup(
                  key: const ValueKey('active_lookup_popup'),
                  initial: _activeLookupSnapshot!,
                  tapPosition: _activeLookupTapPosition,
                  safePadding: MediaQuery.paddingOf(outerContext),
                  pinnedOffset: _lookupPinnedOffset,
                  onPositionChanged: (offset) => _lookupPinnedOffset = offset,
                  config: _lookupMenus,
                  tokenRules: _tokenRules,
                  fontSize: _fontSize,
                  initialSize: Size(
                    _lookupSize.width
                        .clamp(
                          math.min(
                            240.0,
                            MediaQuery.sizeOf(outerContext).width - 16,
                          ),
                          math.max(
                            240.0,
                            MediaQuery.sizeOf(outerContext).width - 16,
                          ),
                        )
                        .toDouble(),
                    _lookupSize.height
                        .clamp(
                          math.min(
                            140.0,
                            MediaQuery.sizeOf(outerContext).height - 48,
                          ),
                          math.max(
                            140.0,
                            MediaQuery.sizeOf(outerContext).height - 48,
                          ),
                        )
                        .toDouble(),
                  ),
                  onSizeChanged: (size) {
                    _lookupSize = size;
                    unawaited(
                      widget.repository.setLookupSizeRaw(
                        '${size.width.toStringAsFixed(1)},${size.height.toStringAsFixed(1)}',
                      ),
                    );
                  },
                  onLookup: (next, {bool allowFallbackTranslate = false}) async {
                    final result = await _buildSnapshot(next);
                    if (!allowFallbackTranslate &&
                        !result.dictionaryFound &&
                        result.glossaryTerm == null) {
                      return null;
                    }
                    return result;
                  },
                  onToggleFavorite: (entry, displayWord, currentlyFavorite) =>
                      _toggleFavorite(entry, displayWord, currentlyFavorite),
                  onEditNote: (entry, currentNote) =>
                      _editWordNote(entry, currentNote),
                  onEditNoteForText: (text) => _openNoteForText(text),
                  onTranslateWord: (next) => _translateWord(next),
                  onAddGlossary: (next, existing, fallbackTarget) =>
                      _addGlossaryEntry(next, existing, fallbackTarget),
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
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_quickJumpVisible && _quickJumpDragging && doc != null)
                IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: theme.colorScheme.inverseSurface,
                          borderRadius: BorderRadius.circular(18),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.18),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 6,
                          ),
                          child: Text(
                            '${((_quickJumpDraftProgress ?? _currentBookFraction()).clamp(0.0, 1.0) * 100).toStringAsFixed(1)}%',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: theme.colorScheme.onInverseSurface,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              Listener(
                onPointerDown: (_) => _resetToolbarTimer(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {},
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_quickJumpVisible && doc != null)
                        _buildQuickJumpPanel(theme, doc),
                      Material(
                        color: theme.appBarTheme.backgroundColor ??
                            theme.colorScheme.surface,
                        child: SizedBox(
                          height: _bottomBarHeight +
                              MediaQuery.paddingOf(context).bottom,
                          child: _buildBottomBar(theme, doc),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
          ),
          if (!_overlayRemoved)
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: _showEntryOverlay ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(
                ignoring: !_showEntryOverlay,
                child: _EntryOverlay(title: widget.book.title),
              ),
            ),
          ),
        ],
      ),
      ),
    ),
    ),
    );
  }

  Widget _buildBodySelectionHandle(
    BuildContext context, {
    required bool isStart,
    required double dx,
    required double dy,
  }) {
    final liveRect = isStart ? _startHandleRect : _endHandleRect;
    final holdingThisSlot =
        _draggingHandle && _draggingHandleSlotIsStart == isStart;
    final effectiveRect = liveRect ??
        (holdingThisSlot
            ? (isStart ? _lastStartHandleRect : _lastEndHandleRect)
            : null);
    if (effectiveRect == null) return const SizedBox.shrink();

    final viewportWidth =
        (_stackKey.currentContext?.findRenderObject() as RenderBox?)?.size.width ??
            MediaQuery.sizeOf(context).width;
    final handleDx = holdingThisSlot ? 0.0 : dx;
    final handleDy = holdingThisSlot ? 0.0 : dy;
    final layout = SelectionDragHandle.layoutForAnchor(
      anchorRect: effectiveRect.shift(Offset(handleDx, handleDy)),
      isStart: isStart,
      maxViewportWidth: viewportWidth,
    );
    return Positioned(
      key: ValueKey(isStart ? 'body_handle_start' : 'body_handle_end'),
      left: layout.offset.dx,
      top: layout.offset.dy,
      child: Visibility(
        visible: liveRect != null,
        maintainState: true,
        maintainAnimation: true,
        maintainSize: true,
        child: SelectionDragHandle(
          isStart: isStart,
          leanLeft: layout.leanLeft,
          tipOffsetX: layout.tipOffsetX,
          color: Theme.of(context).colorScheme.primary,
          onPanStart: (d) => _onHandleDragStart(isStart, d),
          onPanUpdate: _onHandleDragUpdate,
          onPanEnd: (_) => _onHandleDragEnd(),
          onPanCancel: _onHandleDragEnd,
        ),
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
      final bundle = await widget.repository.loadReaderInteractionBundle(
        widget.book.id,
      );
      if (!mounted) return;
      final prefs = bundle.preferences;
      final loadedRuntime = prefs.modelRuntimeConfig;
      final loadedOptions = prefs.translationOptions;
      widget.translationService.updateRuntimeConfig(loadedRuntime);
      widget.translationService.updateOptionsConfig(loadedOptions);
      widget.translationService.updateInheritSourceFormat(
        prefs.translationTypography.inheritSourceFormat,
      );
      setState(() {
        _toolbarHideSeconds = prefs.toolbarHideSeconds;
        _volumePaging = prefs.volumePaging;
        _gestures = ReaderGestures.parse(bundle.gesturesRaw);
        _themeId = normalizeThemeId(prefs.themeId);
        _brightness = prefs.brightness;
        _doubleTapAction = prefs.doubleTapAction;
        _edgePaging = prefs.edgePaging;
        _edgeLeftNext = prefs.edgeLeftNext;
        _keepTogether = prefs.keepTranslationTogether;
        _translationMode = bundle.bookTranslationMode;
        _lookupMenus = LookupMenuConfig.parse(bundle.lookupMenusRaw);
        _lookupSize = _parseLookupSize(bundle.lookupSizeRaw);
        _typography = prefs.typography;
        _hideTranslations = prefs.hideTranslations;
        _translationQueueSize = prefs.translationQueueSize;
        _quickLookup = prefs.quickLookup;
        _customTheme = prefs.customTheme;
        _uiFontId = prefs.uiFontId;
        _uiFontScale = prefs.uiFontScale;
        _customFonts = prefs.customFonts;
        _translationBlockStyle = prefs.translationBlockStyle;
        _statusBarMode = prefs.statusBarMode;
        _topInfoPlacement = prefs.topInfoPlacement;
        _bottomInfoLayout = prefs.bottomInfoLayout;
        _scrollInfoMode = prefs.scrollInfoMode;
        _suppressShortLinks = prefs.suppressShortLinks;
        _translationTypography = prefs.translationTypography;
        _advancedMode = prefs.advancedMode;
        _translationDebugButton = prefs.translationDebugButton;
        _defaultHighlightColor = prefs.defaultHighlightColor;
        _modelRuntimeConfig = loadedRuntime;
        _translationOptions = loadedOptions;
        _interactionLoaded = true;
      });
      if (_entryFinished &&
          loadedRuntime.loadPolicy == ModelLoadPolicy.onReaderEnter &&
          !widget.translationService.isModelLoaded) {
        unawaited(
          widget.translationService.loadModelNow().then<Object?>(
            (f) => f,
            onError: (_) => null,
          ),
        );
      }
      _applySystemUiMode();
      _syncPersistentHighlights();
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

  void _dismissToolbar() {
    _toolbarTimer?.cancel();
    if (!_toolbarVisible && !_quickJumpVisible) return;
    _quickJumpHistory.reset();
    setState(() {
      _toolbarVisible = false;
      _quickJumpVisible = false;
      _quickJumpDragging = false;
      _quickJumpDraftProgress = null;
      _quickJumpSettlingFraction = null;
      _quickJumpSettlingToken = null;
    });
  }

  void _resetToolbarTimer() {
    _toolbarTimer?.cancel();
    if (_modalOpen || _quickJumpVisible) return;
    if (_toolbarHideSeconds <= 0) return;
    _toolbarTimer = Timer(
      Duration(milliseconds: (_toolbarHideSeconds * 1000).round()),
      () {
        if (mounted && _toolbarVisible) {
          _dismissToolbar();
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
          _dismissToolbar();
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

  void _applySystemUiMode() {
    _systemStatusTimer?.cancel();
    _systemStatusTimer = null;
    if (_statusBarMode == StatusBarMode.native) {
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).catchError(
          (_) {},
        ),
      );
      return;
    }
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.immersiveSticky,
      ).catchError((_) {}),
    );
    if (_statusBarMode == StatusBarMode.builtIn) {
      unawaited(_refreshSystemStatus());
      _systemStatusTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => unawaited(_refreshSystemStatus()),
      );
    }
  }

  Future<void> _refreshSystemStatus() async {
    final snapshot = await _systemStatusService.read();
    if (!mounted) return;
    _systemStatus.value = snapshot;
  }

  double _effectiveTopSystemInset(BuildContext context) {
    if (_statusBarMode == StatusBarMode.builtIn) {
      return math.max(26.0, MediaQuery.viewPaddingOf(context).top);
    }
    if (_statusBarMode == StatusBarMode.hidden) {
      return 0.0;
    }
    return MediaQuery.paddingOf(context).top;
  }

  double _viewportTopClip(BuildContext outerContext) {
    if (_verticalScroll) {
      return _effectiveTopSystemInset(outerContext) + _extraTopPadding;
    }
    return _pagedTopInset(outerContext);
  }

  double _viewportBottomClip(BuildContext outerContext) {
    if (_verticalScroll) {
      return MediaQuery.paddingOf(outerContext).bottom + _extraBottomPadding;
    }
    return _pagedBottomInset(outerContext);
  }

  double _pagedTopInset(BuildContext context) {
    final topInfoReserve = !_verticalScroll &&
            _topInfoPlacement == TopInfoPlacement.pageTop
        ? 30.0
        : 0.0;
    return _effectiveTopSystemInset(context) +
        topInfoReserve +
        (_verticalScroll ? 0.0 : _typography.marginTop) +
        _extraTopPadding;
  }

  double _pagedBottomInset(BuildContext context) {
    final bottomInfoReserve = !_verticalScroll &&
            _bottomInfoLayout != BottomInfoLayout.hidden &&
            _bottomInfoLayout != BottomInfoLayout.builtInBar
        ? 26.0
        : 0.0;
    return MediaQuery.paddingOf(context).bottom +
        bottomInfoReserve +
        (_verticalScroll ? 0.0 : _typography.marginBottom) +
        _extraBottomPadding;
  }

  void _updateScrollProgress() {
    final doc = _doc;
    if (doc == null || _totalBlocks <= 0) return;
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    final index = _scrollProgressIndex;
    final ({double chapterRemainPct, double totalPct}) next;
    if (index != null && index.totalBlocks == _totalBlocks) {
      next = index.compute(
        positions.map(
          (p) => ScrollVisibleItem(
            index: p.index,
            leadingEdge: p.itemLeadingEdge,
            trailingEdge: p.itemTrailingEdge,
          ),
        ),
      );
    } else {
      ItemPosition? topPos;
      for (final p in positions) {
        if (p.itemTrailingEdge > 0) {
          if (topPos == null || p.index < topPos.index) {
            topPos = p;
          }
        }
      }
      topPos ??= positions.first;
      final g = topPos.index.clamp(0, _totalBlocks - 1);
      final (chIdx, blkIdx) = _factorizeIndex(g);
      final chLen = doc.chapters[chIdx].blocks.length.clamp(1, 1 << 30);
      next = (
        chapterRemainPct:
            (((chLen - blkIdx) / chLen) * 100.0).clamp(0.0, 100.0).toDouble(),
        totalPct: (((g + 1) / _totalBlocks) * 100.0).clamp(0.0, 100.0).toDouble(),
      );
    }
    if ((_scrollProgress.value.chapterRemainPct - next.chapterRemainPct).abs() >
            0.05 ||
        (_scrollProgress.value.totalPct - next.totalPct).abs() > 0.05) {
      _scrollProgress.value = next;
    }
  }

  void _updateScrollBookmarkTarget() {
    final doc = _doc;
    if (doc == null || _totalBlocks <= 0) return;
    final positions = _itemPositionsListener.itemPositions.value;
    if (positions.isEmpty) return;
    final pickedGlobal = pickScrollBookmarkItemIndex(
      positions.map(
        (p) => ScrollVisibleItem(
          index: p.index,
          leadingEdge: p.itemLeadingEdge,
          trailingEdge: p.itemTrailingEdge,
        ),
      ),
      totalBlocks: _totalBlocks,
    );
    if (pickedGlobal == null) return;
    final (chIdx, blkIdx) = _factorizeIndex(pickedGlobal);
    final next = (chapter: chIdx, block: blkIdx);
    if (_activeScrollBookmarkTarget.value != next) {
      _activeScrollBookmarkTarget.value = next;
    }
  }

  Widget _buildBuiltInStatusLeftWidget(
    BuildContext context,
    TextStyle? style,
    ({double chapterRemainPct, double totalPct}) scrollProg,
  ) {
    if (!_verticalScroll && _bottomInfoLayout == BottomInfoLayout.builtInBar) {
      final parts = _pagedProgressParts();
      return _FixedSeparatorProgressRow(
        leftText: parts.percentText,
        leftTemplate: '100.0%',
        rightText: parts.remainingText,
        rightTemplate: '本章剩余 999 页',
        style: style,
      );
    }
    if (_verticalScroll && _scrollInfoMode == ScrollInfoMode.builtInBar) {
      return _FixedSeparatorProgressRow(
        leftText: '本章剩余 ${scrollProg.chapterRemainPct.toStringAsFixed(1)}%',
        leftTemplate: '本章剩余 100.0%',
        rightText: '总 ${scrollProg.totalPct.toStringAsFixed(1)}%',
        rightTemplate: '总 100.0%',
        style: style,
      );
    }
    return const SizedBox.shrink();
  }

  ({int chapter, int block, int offset, String excerpt})?
      _resolveCurrentBookmarkTarget() {
    final doc = _doc;
    if (doc == null || doc.chapters.isEmpty) return null;
    if (!_verticalScroll) {
      final pages = _pageCache[_chapterIndex];
      if (pages != null && _pageIndex >= 0 && _pageIndex < pages.length) {
        final page = pages[_pageIndex];
        final nextPage =
            _pageIndex + 1 < pages.length ? pages[_pageIndex + 1] : null;
        final picked = pickPagedBookmarkEntry(page, nextPage: nextPage);
        if (picked != null) {
          final chBlocks = doc.chapters[_chapterIndex].blocks;
          final rawExcerpt = picked.block.text.trim().isNotEmpty
              ? picked.block.text.trim()
              : (picked.index >= 0 && picked.index < chBlocks.length
                    ? chBlocks[picked.index].text.trim()
                    : picked.text.trim());
          return (
            chapter: _chapterIndex,
            block: picked.index,
            offset: picked.startOffset,
            excerpt: rawExcerpt,
          );
        }
      }
      final loc = _captureLocator();
      final chapter = loc.chapter.clamp(0, doc.chapters.length - 1);
      final blocks = doc.chapters[chapter].blocks;
      final blk = blocks.isEmpty ? 0 : loc.block.clamp(0, blocks.length - 1);
      return (
        chapter: chapter,
        block: blk,
        offset: loc.offset,
        excerpt: blocks.isEmpty ? '' : blocks[blk].text.trim(),
      );
    }

    if (_totalBlocks > 0) {
      final positions = _itemPositionsListener.itemPositions.value;
      final pickedGlobal = pickScrollBookmarkItemIndex(
        positions.map(
          (p) => ScrollVisibleItem(
            index: p.index,
            leadingEdge: p.itemLeadingEdge,
            trailingEdge: p.itemTrailingEdge,
          ),
        ),
        totalBlocks: _totalBlocks,
      );
      if (pickedGlobal != null) {
        final (chIdx, blkIdx) = _factorizeIndex(pickedGlobal);
        final blocks = doc.chapters[chIdx].blocks;
        final safeBlk =
            blocks.isEmpty ? 0 : blkIdx.clamp(0, blocks.length - 1);
        return (
          chapter: chIdx,
          block: safeBlk,
          offset: 0,
          excerpt: blocks.isEmpty ? '' : blocks[safeBlk].text.trim(),
        );
      }
    }

    final cached = _activeScrollBookmarkTarget.value;
    if (cached != null) {
      final ch = cached.chapter.clamp(0, doc.chapters.length - 1);
      final blocks = doc.chapters[ch].blocks;
      final blk = blocks.isEmpty ? 0 : cached.block.clamp(0, blocks.length - 1);
      return (
        chapter: ch,
        block: blk,
        offset: 0,
        excerpt: blocks.isEmpty ? '' : blocks[blk].text.trim(),
      );
    }

    final loc = _captureLocator();
    final chapter = loc.chapter.clamp(0, doc.chapters.length - 1);
    final blocks = doc.chapters[chapter].blocks;
    final blk = blocks.isEmpty ? 0 : loc.block.clamp(0, blocks.length - 1);
    return (
      chapter: chapter,
      block: blk,
      offset: loc.offset,
      excerpt: blocks.isEmpty ? '' : blocks[blk].text.trim(),
    );
  }

  ReaderBookmark? _currentMatchingBookmark() {
    final target = _resolveCurrentBookmarkTarget();
    if (target == null) return null;
    return ReaderAnnotationRepository.findMatchingBookmark(
      _bookmarks,
      chapter: target.chapter,
      minBlock: target.block,
      maxBlock: target.block,
    );
  }

  Future<void> _toggleCurrentBookmark() async {
    final repo = widget.annotationRepository;
    final doc = _doc;
    if (repo == null || doc == null) return;
    final existing = _currentMatchingBookmark();
    if (existing != null) {
      await repo.deleteBookmark(existing.id);
      if (!mounted) return;
      showAppToast(context, '已移除书签');
      return;
    }
    final target = _resolveCurrentBookmarkTarget();
    if (target == null) return;
    final progress = _progress(
      EpubLocator(chapter: target.chapter, paragraph: target.block),
    );
    await repo.addBookmark(
      bookId: widget.book.id,
      chapter: target.chapter,
      block: target.block,
      offset: target.offset,
      chapterTitle: _resolveChapterTitle(doc, target.chapter, target.block),
      excerpt: target.excerpt,
      progress: progress,
    );
    if (!mounted) return;
    showAppToast(context, '已添加书签');
  }

  AnchorColors _effectiveAnchorColors([BuildContext? context]) {
    if (!_interactionLoaded && context != null) {
      final inherited = Theme.of(context).extension<AnchorColors>();
      if (inherited != null) return inherited;
    }
    return AnchorColors.fromPreset(
      resolveActiveThemePreset(_themeId, _customTheme),
    );
  }

  Color get _themeBackground => _effectiveAnchorColors().paper;

  Color get _originalColor => _effectiveAnchorColors().ink;

  Future<void> _openCustomThemeEditor([StateSetter? setSheetState]) async {
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => CustomThemeEditorPage(
          initialConfig: _customTheme,
          translationBlockStyle: _translationBlockStyle,
          onSave: (config) async {
            await widget.repository.setCustomTheme(config);
            await widget.repository.setThemeId(customThemeId);
            if (!mounted) return;
            setState(() {
              _customTheme = config;
              _themeId = customThemeId;
            });
            setSheetState?.call(() {});
          },
          onReset: widget.repository.resetCustomTheme,
        ),
      ),
    );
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
    _scheduleSelectionBarRefresh();
    await widget.repository.setTypography(settings);
  }

  Future<void> _showReaderSettings() async {
    var settingsSection = 0;
    var activeModelKey = TranslationOptionsConfig.defaultModelKey;
    unawaited(
      widget.translationService.activeModelKey().then((resolved) {
        activeModelKey = resolved;
      }),
    );
    if (_verticalScroll) {
      _settingsAnchorLocator = _captureSettingsAnchor();
    } else {
      _settingsAnchorLocator ??= _captureSettingsAnchor();
    }
    _settingsSheetOpen = true;
    _syncAutoTranslationPause();
    try {
      await _withToolbarPinned(() => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        isDismissible: true,
        showDragHandle: true,
        builder: (context) => StatefulBuilder(
          builder: (context, setSheetState) {
            _settingsSheetSetState = () => setSheetState(() {});
            return SizedBox(
              height: MediaQuery.sizeOf(context).height * _settingsSheetHeightRatio,
              child: SafeArea(
                child: Column(
                  children: [
                    ReaderSettingsSegmentedBar(
                      selected: settingsSection,
                      onChanged: (section) =>
                          setSheetState(() => settingsSection = section),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                        children: [
                          if (settingsSection == 0) ...[
                            ReaderReadingSettingsSection(
                              themeId: _themeId,
                              onThemeChanged: (id) async {
                                final normalized = normalizeThemeId(id);
                                setState(() => _themeId = normalized);
                                setSheetState(() {});
                                await widget.repository.setThemeId(normalized);
                              },
                              customTheme: _customTheme,
                              onEditCustomTheme: () =>
                                  _openCustomThemeEditor(setSheetState),
                              uiFontId: _uiFontId,
                              onUiFontChanged: (fontId) async {
                                setState(() {
                                  _uiFontId = fontId;
                                  if (!_verticalScroll) _pagingRevision = -1;
                                });
                                setSheetState(() {});
                                await widget.repository.setUiFontId(fontId);
                              },
                              uiFontScale: _uiFontScale,
                              onUiFontScaleChanged: (scale) async {
                                setState(() => _uiFontScale = scale);
                                setSheetState(() {});
                                await widget.repository.setUiFontScale(scale);
                              },
                              translationFontId: _translationTypography.fontId,
                              onTranslationFontIdChanged: (fontId) async {
                                final next = _translationTypography.copyWith(
                                  fontId: fontId,
                                );
                                setState(() {
                                  _translationTypography = next;
                                  if (!_verticalScroll) _pagingRevision = -1;
                                });
                                setSheetState(() {});
                                await widget.repository
                                    .setTranslationTypography(next);
                              },
                              customFonts: _customFonts,
                              onManageCustomFonts: widget.customFontService == null
                                  ? null
                                  : () async {
                                      await showCustomFontManagerDialog(
                                        this.context,
                                        customFontService:
                                            widget.customFontService!,
                                        onUpdated: () => setSheetState(() {}),
                                      );
                                      setSheetState(() {});
                                    },
                              typography: _typography,
                              onTypographyChanged: (next) async {
                                final future = _updateTypography(next);
                                setSheetState(() {});
                                await future;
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
                                _scheduleSelectionBarRefresh();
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
                              statusBarMode: _statusBarMode,
                              onStatusBarModeChanged: (mode) async {
                                setState(() => _statusBarMode = mode);
                                setSheetState(() {});
                                _applySystemUiMode();
                                await widget.repository.setStatusBarMode(mode);
                              },
                              topInfoPlacement: _topInfoPlacement,
                              onTopInfoPlacementChanged: (placement) async {
                                setState(() {
                                  _topInfoPlacement = placement;
                                });
                                setSheetState(() {});
                                await widget.repository.setTopInfoPlacement(
                                  placement,
                                );
                              },
                              bottomInfoLayout: _bottomInfoLayout,
                              onBottomInfoLayoutChanged: (layout) async {
                                setState(() {
                                  _bottomInfoLayout = layout;
                                });
                                setSheetState(() {});
                                await widget.repository.setBottomInfoLayout(
                                  layout,
                                );
                              },
                              scrollInfoMode: _scrollInfoMode,
                              onScrollInfoModeChanged: (mode) async {
                                setState(() => _scrollInfoMode = mode);
                                setSheetState(() {});
                                await widget.repository.setScrollInfoMode(mode);
                              },
                              verticalScroll: _verticalScroll,
                              onVerticalScrollChanged: (nextScroll) async {
                                if (nextScroll != _verticalScroll) {
                                  await _toggleFlow();
                                }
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
                              quickLookup: _quickLookup,
                              onQuickLookupChanged: (value) async {
                                setState(() => _quickLookup = value);
                                setSheetState(() {});
                                await widget.repository.setQuickLookup(value);
                              },
                              suppressShortLinks: _suppressShortLinks,
                              onSuppressShortLinksChanged: (value) async {
                                setState(() => _suppressShortLinks = value);
                                setSheetState(() {});
                                await widget.repository
                                    .setSuppressShortLinks(value);
                              },
                              defaultHighlightColor: _defaultHighlightColor,
                              onDefaultHighlightColorChanged: (color) async {
                                setState(() => _defaultHighlightColor = color);
                                setSheetState(() {});
                                await widget.repository
                                    .setDefaultHighlightColor(color);
                              },
                            ),
                            SettingsResetFooterButton(
                              sectionTitle: '阅读',
                              description:
                                  '将主题、字体与字号、界面字体大小、亮度、信息栏、高亮默认色及翻页操作恢复默认；保留已导入字体与自定义主题配色。',
                              onResetConfirmed: () async {
                                await widget.repository.resetReadingSettings();
                                setSheetState(() {});
                              },
                            ),
                          ],
                          if (settingsSection == 1) ...[
                            TypographyControls(
                              settings: _typography,
                              verticalScroll: _verticalScroll,
                              keepTranslationTogether: _keepTogether,
                              onChanged: (settings) {
                                unawaited(_updateTypography(settings));
                                setSheetState(() {});
                              },
                              onKeepTranslationTogetherChanged: (value) async {
                                setState(() => _keepTogether = value);
                                setSheetState(() {});
                                await widget.repository
                                    .setKeepTranslationTogether(value);
                              },
                            ),
                            const SizedBox(height: 8),
                            ReaderTranslationStyleSection(
                              translationBlockStyle: _translationBlockStyle,
                              onTranslationBlockStyleChanged: (style) async {
                                setState(() => _translationBlockStyle = style);
                                setSheetState(() {});
                                await widget.repository
                                    .setTranslationBlockStyle(style);
                              },
                              translationTypography: _translationTypography,
                              onTranslationTypographyChanged: (config) async {
                                final layoutChanged =
                                    config.fontId !=
                                            _translationTypography.fontId ||
                                        config.italicMode !=
                                            _translationTypography.italicMode;
                                setState(() {
                                  _translationTypography = config;
                                  if (layoutChanged && !_verticalScroll) {
                                    _pagingRevision = -1;
                                  }
                                });
                                setSheetState(() {});
                                widget.translationService
                                    .updateInheritSourceFormat(
                                      config.inheritSourceFormat,
                                    );
                                await widget.repository
                                    .setTranslationTypography(config);
                              },
                              translationOptions: _translationOptions,
                              onTranslationOptionsChanged: (options) async {
                                final interleaveChanged =
                                    options.sentenceInterleaveDisplay !=
                                            _translationOptions
                                                .sentenceInterleaveDisplay ||
                                        (options.sentenceInterleaveDisplay &&
                                            options.sentenceMergeMode !=
                                                _translationOptions
                                                    .sentenceMergeMode);
                                setState(() => _translationOptions = options);
                                setSheetState(() {});
                                widget.translationService
                                    .updateOptionsConfig(options);
                                await widget.repository
                                    .setTranslationOptions(options);
                                if (interleaveChanged && !_verticalScroll) {
                                  final doc = _doc;
                                  if (doc != null && mounted) {
                                    await _repaginateCurrentChapter(
                                      doc,
                                      Theme.of(this.context),
                                    );
                                  }
                                }
                              },
                              bodyFontSize: _fontSize,
                              bodyFontFamily: _readerFontFamily,
                              bodyFontId: _typography.fontId,
                              uiFontId: _uiFontId,
                              customFonts: _customFonts,
                              bodyIndentEm: _typography.firstLineIndentMode ==
                                      FirstLineIndentMode.custom
                                  ? _typography.firstLineIndentEm
                                  : _typography.firstLineIndentFallbackEm,
                              advancedMode: _advancedMode,
                            ),
                            if (_advancedMode) ...[
                              const SettingsSectionHeader('高级排版修复（仅本书）'),
                              SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: const Text('智能修复断段'),
                                subtitle: Text(
                                  _paragraphRepairEnabled
                                      ? '已智能合并 $_paragraphRepairMergedCount 处断段（关闭可立即恢复对比）'
                                      : '自动修复 PDF 转换等句中非终结断段与未闭合引号，默认关闭',
                                ),
                                value: _paragraphRepairEnabled,
                                onChanged: (value) async {
                                  final raw = _rawDoc;
                                  final currentLoc = _captureLocator();
                                  setState(
                                    () => _paragraphRepairEnabled = value,
                                  );
                                  setSheetState(() {});
                                  await widget.repository
                                      .setBookParagraphRepair(
                                    widget.book.id,
                                    value,
                                  );
                                  if (raw != null && mounted) {
                                    _rebuildEffectiveDocument(
                                      raw,
                                      preserveLocator: currentLoc,
                                    );
                                    setSheetState(() {});
                                    showAppToast(
                                      this.context,
                                      value
                                          ? '已智能合并 $_paragraphRepairMergedCount 处断段'
                                          : '已关闭智能断段修复',
                                    );
                                  }
                                },
                              ),
                              if (_activeOverlay != null)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: const Text('恢复原书排版'),
                                  subtitle: Text(
                                    '当前有 ${_activeOverlay!.chapterBlocks.length} 章书内修订，点击清除并还原',
                                  ),
                                  trailing: const Icon(Icons.restore),
                                  onTap: () async {
                                    await _overlayStore.delete(widget.book.id);
                                    final raw = _rawDoc;
                                    final currentLoc = _captureLocator();
                                    if (!mounted) return;
                                    setState(() => _activeOverlay = null);
                                    setSheetState(() {});
                                    if (raw != null) {
                                      _rebuildEffectiveDocument(
                                        raw,
                                        preserveLocator: currentLoc,
                                      );
                                    }
                                    if (mounted) {
                                      showAppToast(this.context, '已恢复原书排版');
                                    }
                                  },
                                ),
                            ],
                            SettingsResetFooterButton(
                              sectionTitle: '排版',
                              description:
                                  '将段落与页面布局、译文样式与斜体设置、按句展开及句内格式保留恢复默认；保留字体选择（位于「阅读」）。',
                              onResetConfirmed: () async {
                                await widget.repository
                                    .resetTypographySettings();
                                setSheetState(() {});
                              },
                            ),
                          ],
                          if (settingsSection == 2) ...[
                            ReaderTranslationSettingsSection(
                              showDisplayAndFormat: false,
                              advancedMode: _advancedMode,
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
                              performancePreset: _modelRuntimeConfig.preset,
                              onPerformancePresetChanged: (preset) async {
                                final next =
                                    _modelRuntimeConfig.applyPreset(preset);
                                setState(() {
                                  _modelRuntimeConfig = next;
                                  _translationQueueSize =
                                      next.recommendedQueueSize;
                                });
                                setSheetState(() {});
                                widget.translationService
                                    .updateRuntimeConfig(next);
                                await widget.repository
                                    .applyModelPerformancePreset(preset);
                                _pruneDistantTranslationTasks();
                                if (_translationMode) _scheduleQueueRefill();
                              },
                              modelRuntimeConfig: _modelRuntimeConfig,
                              onModelRuntimeConfigChanged: (next) async {
                                setState(() => _modelRuntimeConfig = next);
                                setSheetState(() {});
                                widget.translationService
                                    .updateRuntimeConfig(next);
                                await widget.repository
                                    .setModelRuntimeConfig(next);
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
                              translationBlockStyle: _translationBlockStyle,
                              onTranslationBlockStyleChanged: (style) async {
                                setState(() => _translationBlockStyle = style);
                                setSheetState(() {});
                                await widget.repository
                                    .setTranslationBlockStyle(style);
                              },
                              translationTypography: _translationTypography,
                              onTranslationTypographyChanged: (config) async {
                                final layoutChanged =
                                    config.fontId !=
                                            _translationTypography.fontId ||
                                        config.italicMode !=
                                            _translationTypography.italicMode;
                                setState(() {
                                  _translationTypography = config;
                                  if (layoutChanged && !_verticalScroll) {
                                    _pagingRevision = -1;
                                  }
                                });
                                setSheetState(() {});
                                widget.translationService
                                    .updateInheritSourceFormat(
                                      config.inheritSourceFormat,
                                    );
                                await widget.repository
                                    .setTranslationTypography(config);
                              },
                              translationOptions: _translationOptions,
                              activeModelKey: activeModelKey,
                              onTranslationOptionsChanged: (options) async {
                                final interleaveChanged =
                                    options.sentenceInterleaveDisplay !=
                                            _translationOptions
                                                .sentenceInterleaveDisplay ||
                                        (options.sentenceInterleaveDisplay &&
                                            options.sentenceMergeMode !=
                                                _translationOptions
                                                    .sentenceMergeMode);
                                setState(() => _translationOptions = options);
                                setSheetState(() {});
                                widget.translationService
                                    .updateOptionsConfig(options);
                                await widget.repository
                                    .setTranslationOptions(options);
                                if (interleaveChanged && !_verticalScroll) {
                                  final doc = _doc;
                                  if (doc != null && mounted) {
                                    await _repaginateCurrentChapter(
                                      doc,
                                      Theme.of(this.context),
                                    );
                                  }
                                }
                              },
                              bodyFontSize: _fontSize,
                              bodyFontFamily: _readerFontFamily,
                              bodyFontId: _typography.fontId,
                              uiFontId: _uiFontId,
                              customFonts: _customFonts,
                              onManageCustomFonts: widget.customFontService == null
                                  ? null
                                  : () async {
                                      await showCustomFontManagerDialog(
                                        this.context,
                                        customFontService:
                                            widget.customFontService!,
                                        onUpdated: () => setSheetState(() {}),
                                      );
                                      setSheetState(() {});
                                    },
                              bodyIndentEm: _typography.firstLineIndentMode ==
                                      FirstLineIndentMode.custom
                                  ? _typography.firstLineIndentEm
                                  : _typography.firstLineIndentFallbackEm,
                              lookupMenuConfig: _lookupMenus,
                              onLookupMenuConfigChanged: (config) async {
                                setState(() => _lookupMenus = config);
                                setSheetState(() {});
                                await widget.repository
                                    .setLookupMenuConfig(config);
                              },
                              onOpenWorldbook: () async {
                                if (!context.mounted) return;
                                await _openGlossary(initialTab: 1);
                              },
                              onOpenCustomPreferences: () async {
                                if (!context.mounted) return;
                                await _withToolbarPinned(
                                  () => Navigator.of(this.context).push<void>(
                                    MaterialPageRoute<void>(
                                      builder: (routeCtx) => Scaffold(
                                        appBar: AppBar(
                                          title: const Text('自定义附加要求'),
                                        ),
                                        body: TranslationPreferencesTabPanel(
                                          bookId: widget.book.id,
                                          bookTitle: widget.book.title,
                                          collectionId:
                                              widget.book.collectionId,
                                          collectionName:
                                              widget.book.collectionName,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                              onClearBookCache: () async {
                                await widget.translationService
                                    .clearBookCache(widget.book.id);
                                if (!mounted) return;
                                setState(() {
                                  _translations.clear();
                                  _sentenceTranslations.clear();
                                  _deferredTranslations.clear();
                                  _deferredSentenceTranslations.clear();
                                  _streamingKeys.clear();
                                  _streamingProgress.clear();
                                });
                                if (context.mounted) {
                                  showAppToast(context, '已清理本书译文缓存');
                                }
                              },
                            ),
                            SettingsResetFooterButton(
                              sectionTitle: '翻译',
                              description:
                                  '将翻译队列、段落合并策略、译风、采样温度、上下文与模型温控参数恢复默认；保留本地模型、术语库、世界书、自定义模板及排版选项。',
                              onResetConfirmed: () async {
                                await widget.repository
                                    .resetTranslationSettings();
                                setSheetState(() {});
                              },
                            ),
                          ],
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
      _settingsSheetSetState = null;
      _settingsSheetOpen = false;
      _syncAutoTranslationPause();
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

  Future<void> _openGlossary({int initialTab = 0}) async {
    await _withToolbarPinned(() => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FixedViewport(
          child: GlossaryPage(
            bookId: widget.book.id,
            bookTitle: widget.book.title,
            collectionId: widget.book.collectionId,
            collectionName: widget.book.collectionName,
            initialTab: initialTab,
          ),
        ),
      ),
    ));
    final snapshot = _activeLookupSnapshot;
    if (!mounted || snapshot == null) return;
    final refreshed = await _buildSnapshot(snapshot.headerWord);
    if (!mounted) return;
    setState(() => _activeLookupSnapshot = refreshed);
  }

  Widget _buildToc(EpubDocument doc, ThemeData theme) {
    final activeIndex = _currentTocIndexForReader(doc);
    final curLoc = _captureLocator();
    return _TocDrawer(
      doc: doc,
      bookTitle: _bookTitle,
      bookAuthor: _bookAuthor,
      activeIndex: activeIndex,
      currentChapter: curLoc.chapter,
      currentBlock: curLoc.block,
      lastClickedHighlightId: _lastClickedHighlightId,
      isOpen: _tocOpen,
      selectedTab: _drawerTab,
      onTabChanged: (tab) => setState(() => _drawerTab = tab),
      bookmarks: _bookmarks,
      highlights: _highlights,
      onSelect: (tocIndex, entry) {
        Navigator.of(context).maybePop();
        setState(() => _tocOpen = false);
        final block = entry.chapter >= 0 && entry.chapter < doc.chapters.length
            ? resolveTocBlockIndex(doc.chapters[entry.chapter], entry.anchor)
            : 0;
        _lastClickedHighlightId = null;
        _lastClickedHighlightAnchor = null;
        _jumpToBlock(
          entry.chapter,
          block,
          tocIndex: tocIndex,
          tocTitleOverride: entry.title,
        );
      },
      onSelectBookmark: (bookmark) {
        Navigator.of(context).maybePop();
        setState(() => _tocOpen = false);
        final resolved = resolveBookmarkLocation(doc, bookmark);
        if (resolved.relocated) {
          final nextTitle = resolveLogicalChapterTitleForLocation(
            doc,
            resolved.chapter,
            resolved.block,
            fallbackTitle: bookmark.chapterTitle,
          );
          unawaited(
            widget.annotationRepository?.batchUpdateBookmarkAnchors([
              BookmarkAnchorUpdate(
                id: bookmark.id,
                chapter: resolved.chapter,
                block: resolved.block,
                offset: resolved.offset,
                chapterTitle: nextTitle,
              ),
            ]),
          );
        }
        _lastClickedHighlightId = null;
        _lastClickedHighlightAnchor = null;
        _jumpToLocator(
          ReadingLocator(
            chapter: resolved.chapter,
            block: resolved.block,
            offset: resolved.offset,
          ),
        );
      },
      onDeleteBookmark: (bookmark) async {
        final confirmed = await _confirmDelete(
          title: '删除书签',
          content: '确认删除这条书签吗？',
        );
        if (!confirmed || !mounted) return;
        await widget.annotationRepository?.deleteBookmark(bookmark.id);
        if (!mounted) return;
        showAppToast(context, '已删除书签');
      },
      onSelectHighlight: (highlight) {
        Navigator.of(context).maybePop();
        setState(() => _tocOpen = false);
        if (highlight.isUnlocated) {
          _openBookSearchDrawer();
          _onSearchQueryChanged(doc, highlight.selectedText);
          showAppToast(context, '未定位笔记，已填入全书查找');
          return;
        }
        final resolved = resolveHighlightRange(doc, highlight);
        if (resolved != null) {
          if (resolved.relocated) {
            final nextTitle = resolveLogicalChapterTitleForLocation(
              doc,
              resolved.chapter,
              resolved.startBlock,
              fallbackTitle: highlight.chapterTitle,
            );
            unawaited(
              widget.annotationRepository?.batchUpdateHighlightAnchors([
                HighlightAnchorUpdate(
                  id: highlight.id,
                  chapter: resolved.chapter,
                  startBlock: resolved.startBlock,
                  startOffset: resolved.startOffset,
                  endBlock: resolved.endBlock,
                  endOffset: resolved.endOffset,
                  chapterTitle: nextTitle,
                ),
              ]),
            );
          }
          _lastClickedHighlightId = highlight.id;
          _lastClickedHighlightAnchor = (
            chapter: resolved.chapter,
            block: resolved.startBlock,
          );
          _jumpToLocator(
            ReadingLocator(
              chapter: resolved.chapter,
              block: resolved.startBlock,
              offset: resolved.startOffset,
            ),
          );
        } else {
          showAppToast(context, '未找到对应原文位置，已跳转至原记录处');
          _lastClickedHighlightId = highlight.id;
          _lastClickedHighlightAnchor = (
            chapter: highlight.chapter,
            block: highlight.startBlock,
          );
          _jumpToLocator(
            ReadingLocator(
              chapter: highlight.chapter,
              block: highlight.startBlock,
              offset: highlight.startOffset,
            ),
          );
        }
      },
      onEditHighlightNote: (highlight) async {
        final result = await Navigator.of(context).push<WordNoteEditResult>(
          MaterialPageRoute<WordNoteEditResult>(
            builder: (_) => WordNotePage(
              word: highlight.selectedText,
              initialNote: highlight.note,
              initialTimestamp: highlight.updatedAt,
              initialColor: highlight.color,
              returnDetailedResult: true,
            ),
          ),
        );
        if (!mounted || result == null) return;
        await widget.annotationRepository?.updateHighlightNote(
          highlight.id,
          result.text,
          timestamp: result.timestamp,
          color: result.color,
        );
        if (!mounted) return;
        showAppToast(context, '阅读笔记已更新');
      },
      onDeleteHighlight: (highlight) async {
        final confirmed = await _confirmDelete(
          title: '删除阅读笔记',
          content: '确认删除该高亮与阅读笔记吗？此操作无法撤销。',
        );
        if (!confirmed || !mounted) return;
        await widget.annotationRepository?.deleteHighlight(highlight.id);
        if (!mounted) return;
        showAppToast(context, '已删除高亮与笔记');
      },
      onExportHighlights: _exportReadingNotesToClipboard,
      onImportHighlights: _showImportReadingNotesDialog,
      onBatchChangeHighlightColor: (ids, color) async {
        final repo = widget.annotationRepository;
        if (repo == null || ids.isEmpty) return;
        await repo.batchUpdateHighlightColor(ids, color);
        if (!mounted) return;
        showAppToast(context, '已修改 ${ids.length} 条笔记颜色为${color.label}');
      },
      onBatchDeleteHighlights: (ids) async {
        final repo = widget.annotationRepository;
        if (repo == null || ids.isEmpty) return false;
        final confirmed = await _confirmDelete(
          title: '批量删除阅读笔记',
          content: '确认删除选中的 ${ids.length} 条高亮与阅读笔记吗？此操作无法撤销。',
        );
        if (!confirmed || !mounted) return false;
        await repo.batchDeleteHighlights(ids);
        if (!mounted) return true;
        showAppToast(context, '已删除 ${ids.length} 条阅读笔记');
        return true;
      },
    );
  }

  Future<void> _exportReadingNotesToClipboard(
    List<TextHighlight> visibleHighlights,
  ) async {
    if (visibleHighlights.isEmpty) {
      showAppToast(context, '暂无可导出的阅读笔记');
      return;
    }
    final content = ReadingNotesCodec.encode([
      for (final h in visibleHighlights)
        ReadingNotePlainRecord(
          timestamp: h.updatedAt,
          colorId: h.color.id,
          selectedText: h.selectedText,
          note: h.note,
        ),
    ]);
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    showAppToast(context, '已复制 ${visibleHighlights.length} 条阅读笔记到剪贴板');
  }

  Future<void> _showImportReadingNotesDialog() async {
    final doc = _doc;
    final repo = widget.annotationRepository;
    if (doc == null || repo == null) return;

    final raw = await showDialog<String>(
      context: context,
      builder: (_) => const _ImportReadingNotesDialog(),
    );
    if (!mounted || raw == null || raw.trim().isEmpty) return;

    final records = ReadingNotesCodec.decode(raw);
    if (records.isEmpty) {
      showAppToast(context, '未识别到可导入的笔记内容');
      return;
    }

    final existingKeys = <(String, String)>{
      for (final h in _highlights)
        (normalizeNoteMatchText(h.selectedText), normalizeNoteMatchText(h.note)),
    };

    var skippedDuplicates = 0;
    final pendingImports = <({
      ReadingNotePlainRecord record,
      HighlightColor color,
      DateTime timestamp,
      ImportedHighlightMatch? resolved,
      List<ImportedHighlightMatch> candidates,
      bool tooManyMatches,
    })>[];

    for (final rec in records) {
      final key = (
        normalizeNoteMatchText(rec.selectedText),
        normalizeNoteMatchText(rec.note),
      );
      if (!existingKeys.add(key)) {
        skippedDuplicates++;
        continue;
      }
      final color = rec.colorId != null
          ? HighlightColor.fromId(rec.colorId)
          : _defaultHighlightColor;
      final timestamp = rec.timestamp ?? DateTime.now();
      final found = findImportedHighlightCandidates(
        doc,
        rec.selectedText,
        maxResults: importedNotePickerMaxCandidates + 1,
      );
      if (found.matches.length == 1 && !found.truncated) {
        pendingImports.add((
          record: rec,
          color: color,
          timestamp: timestamp,
          resolved: found.matches.single,
          candidates: const <ImportedHighlightMatch>[],
          tooManyMatches: false,
        ));
      } else if (found.matches.length >= 2 &&
          found.matches.length <= importedNotePickerMaxCandidates &&
          !found.truncated) {
        pendingImports.add((
          record: rec,
          color: color,
          timestamp: timestamp,
          resolved: null,
          candidates: found.matches,
          tooManyMatches: false,
        ));
      } else {
        pendingImports.add((
          record: rec,
          color: color,
          timestamp: timestamp,
          resolved: null,
          candidates: const <ImportedHighlightMatch>[],
          tooManyMatches: found.matches.length > importedNotePickerMaxCandidates ||
              found.truncated,
        ));
      }
    }

    final ambiguousIndices = <int>[
      for (var i = 0; i < pendingImports.length; i++)
        if (pendingImports[i].candidates.isNotEmpty) i,
    ];
    final userSelections = <int, int?>{};
    if (ambiguousIndices.isNotEmpty && mounted) {
      final picked = await showDialog<Map<int, int?>>(
        context: context,
        builder: (_) => _AmbiguousNoteLocationDialog(
          items: [
            for (final idx in ambiguousIndices)
              _AmbiguousNoteItem(
                keyIndex: idx,
                selectedText: pendingImports[idx].record.selectedText,
                note: pendingImports[idx].record.note,
                candidates: pendingImports[idx].candidates,
              ),
          ],
        ),
      );
      if (picked != null) {
        userSelections.addAll(picked);
      }
    }
    if (!mounted) return;

    var locatedCount = 0;
    var unmatchedCount = 0;
    var multiUnlocatedCount = 0;

    for (var i = 0; i < pendingImports.length; i++) {
      final item = pendingImports[i];
      ImportedHighlightMatch? hit = item.resolved;
      if (hit == null && item.candidates.isNotEmpty) {
        final chosenIdx = userSelections[i];
        if (chosenIdx != null &&
            chosenIdx >= 0 &&
            chosenIdx < item.candidates.length) {
          hit = item.candidates[chosenIdx];
        } else {
          multiUnlocatedCount++;
        }
      } else if (hit == null) {
        if (item.tooManyMatches) {
          multiUnlocatedCount++;
        } else {
          unmatchedCount++;
        }
      }

      if (hit != null) {
        locatedCount++;
        await repo.createHighlight(
          bookId: widget.book.id,
          chapter: hit.chapter,
          startBlock: hit.startBlock,
          startOffset: hit.startOffset,
          endBlock: hit.endBlock,
          endOffset: hit.endOffset,
          selectedText: item.record.selectedText,
          note: item.record.note,
          color: item.color,
          chapterTitle: hit.chapterTitle,
          timestamp: item.timestamp,
        );
      } else {
        await repo.createHighlight(
          bookId: widget.book.id,
          chapter: TextHighlight.unlocatedChapter,
          startBlock: TextHighlight.unlocatedBlock,
          startOffset: 0,
          endBlock: TextHighlight.unlocatedBlock,
          endOffset: 0,
          selectedText: item.record.selectedText,
          note: item.record.note,
          color: item.color,
          chapterTitle: '未定位',
          timestamp: item.timestamp,
        );
      }
    }

    if (!mounted) return;
    final unlocatedCount = unmatchedCount + multiUnlocatedCount;
    final totalImported = locatedCount + unlocatedCount;
    showAppToast(
      context,
      '已导入 $totalImported 条（定位 $locatedCount 条，未定位 $unlocatedCount 条，跳过重复 $skippedDuplicates 条）',
    );

    if (unlocatedCount > 0) {
      final detail = <String>[
        if (unmatchedCount > 0) '未匹配 $unmatchedCount 条',
        if (multiUnlocatedCount > 0) '多处匹配 $multiUnlocatedCount 条',
      ].join('，');
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('部分笔记未定位'),
          content: Text(
            '已导入 $totalImported 条，其中 $unlocatedCount 条未定位（$detail），'
            '已标为「未定位」保存在列表中（点击可全书查找）。',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    }
  }

  double _currentBookFraction() {
    if (_verticalScroll) {
      return (_scrollProgress.value.totalPct / 100.0).clamp(0.0, 1.0);
    }
    if (_totalPages <= 1) return 0.0;
    return (_bookIndex / (_totalPages - 1)).clamp(0.0, 1.0);
  }

  void _toggleQuickJump(EpubDocument? doc) {
    if (doc == null) return;
    final nextVisible = !_quickJumpVisible;
    setState(() {
      _quickJumpVisible = nextVisible;
      _quickJumpDragging = false;
      _quickJumpDraftProgress = null;
      _quickJumpSettlingFraction = null;
      _quickJumpSettlingToken = null;
      if (nextVisible) {
        _toolbarTimer?.cancel();
        _quickJumpHistory.reset(_captureLocator());
      } else {
        _quickJumpHistory.reset();
      }
    });
    if (!nextVisible) {
      _resetToolbarTimer();
    }
  }

  void _commitQuickJumpDragFraction(EpubDocument doc, double fraction) {
    final clamped = fraction.clamp(0.0, 1.0).toDouble();
    if (!_verticalScroll && _totalPages > 1) {
      final targetGlobalPage =
          (clamped * (_totalPages - 1)).round().clamp(0, _totalPages - 1);
      final located = _locate(targetGlobalPage);
      if (located != null) {
        final prevEst = _estimatePages(doc.chapters[located.chapter]);
        final pages = _ensureChapter(doc, Theme.of(context), located.chapter);
        if (pages != null && pages.isNotEmpty) {
          final localPage = prevEst <= 1
              ? 0
              : ((located.page / (prevEst - 1)) * (pages.length - 1))
                  .round()
                  .clamp(0, pages.length - 1);
          final pageObj = pages[localPage];
          final loc = pageObj.entries.isNotEmpty
              ? ReadingLocator(
                  chapter:
                      pageObj.entries.first.sourceChapterIndex ?? located.chapter,
                  block: pageObj.entries.first.index,
                  offset: pageObj.entries.first.translation
                      ? 0
                      : pageObj.entries.first.startOffset,
                  translation: pageObj.entries.first.translation,
                )
              : ReadingLocator(
                  chapter: located.chapter,
                  block: pageObj.firstBlock,
                );
          _quickJumpHistory.push(loc);
          _jumpToLocator(loc);
          setState(() {
            _quickJumpDragging = false;
            _quickJumpDraftProgress = null;
            _quickJumpSettlingFraction = null;
            _quickJumpSettlingToken = null;
          });
          _readyToSave = true;
          unawaited(_savePosition());
          return;
        }
      }
    }
    final target = resolveBookProgressTarget(
      doc: doc,
      chapterStarts: _chapterStart,
      totalBlocks: _totalBlocks,
      fraction: clamped,
      index: _scrollProgressIndex,
    );
    final loc = ReadingLocator(chapter: target.chapter, block: target.block);
    _quickJumpHistory.push(loc);
    _jumpToLocator(
      loc,
      tocIndex: target.tocIndex,
      tocTitleOverride: target.chapterTitle,
    );
    final settlingToken = _verticalScroll ? _jumpToken : null;
    setState(() {
      _quickJumpDragging = false;
      _quickJumpDraftProgress = null;
      _quickJumpSettlingFraction = _verticalScroll ? clamped : null;
      _quickJumpSettlingToken = settlingToken;
    });
    if (settlingToken != null) {
      Future<void>.delayed(const Duration(milliseconds: 450), () {
        if (mounted && _quickJumpSettlingToken == settlingToken) {
          _updateScrollProgress();
          setState(() {
            _quickJumpSettlingFraction = null;
            _quickJumpSettlingToken = null;
          });
        }
      });
    }
    _readyToSave = true;
    unawaited(_savePosition());
  }

  void _stepQuickJumpHistory(int delta) {
    final target = delta < 0
        ? _quickJumpHistory.goBack()
        : _quickJumpHistory.goForward();
    if (target == null) return;
    _jumpToLocator(target);
    setState(() {
      _quickJumpDragging = false;
      _quickJumpDraftProgress = null;
      _quickJumpSettlingFraction = null;
      _quickJumpSettlingToken = null;
    });
    _readyToSave = true;
    unawaited(_savePosition());
  }

  void _stepQuickJumpChapter(EpubDocument doc, int direction) {
    final cur = _captureLocator();
    final curGlobal = _totalBlocks <= 0
        ? 0
        : _globalBlockIndex(cur.chapter, cur.block);
    final anchors = buildLogicalChapterAnchors(
      doc,
      _scrollProgressIndex,
      _chapterStart,
    );
    final next = direction < 0
        ? findPreviousChapterAnchor(anchors, curGlobal)
        : findNextChapterAnchor(anchors, curGlobal);
    if (next == null) {
      showAppToast(context, direction < 0 ? '已经是第一章' : '已经是最后一章');
      return;
    }
    _jumpToLocator(
      ReadingLocator(chapter: next.chapter, block: next.block),
      tocIndex: next.tocIndex,
      tocTitleOverride: next.title,
    );
    setState(() {
      _quickJumpDragging = false;
      _quickJumpDraftProgress = null;
      _quickJumpSettlingFraction = null;
      _quickJumpSettlingToken = null;
    });
    _readyToSave = true;
    unawaited(_savePosition());
  }

  void _openBookSearchDrawer() {
    _searchBarFocusNode.unfocus();
    _quickJumpHistory.reset();
    _modalOpen = true;
    _toolbarTimer?.cancel();
    if (!_searchSessionActive || _searchOriginLocator == null) {
      _searchOriginLocator = _captureLocator();
    }
    final wasTranslating = _translationMode;
    if (wasTranslating) {
      widget.translationService.cancelPending(abortActive: true);
      unawaited(widget.repository.setTranslationMode(widget.book.id, false));
    }
    unawaited(_keysChannel.invokeMethod('setVolumeEnabled', false));
    setState(() {
      if (wasTranslating) {
        _translationMode = false;
      }
      _quickJumpVisible = false;
      _quickJumpDragging = false;
      _quickJumpDraftProgress = null;
      _quickJumpSettlingFraction = null;
      _quickJumpSettlingToken = null;
      _searchDrawerOpen = true;
    });
    _scaffoldKey.currentState?.openEndDrawer();
  }

  void _onSearchQueryChanged(EpubDocument doc, String raw) {
    _searchDebounce?.cancel();
    setState(() => _searchQuery = raw);
    if (raw.trim().isEmpty) {
      _clearSearchResults();
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 140), () {
      if (mounted) _runDrawerSearch(doc, raw);
    });
  }

  void _runDrawerSearch(EpubDocument doc, String raw) {
    final q = raw.trim();
    if (q.isEmpty) {
      _clearSearchResults();
      return;
    }
    final res = searchEpubDocument(
      doc: doc,
      query: q,
      chapterStarts: _chapterStart,
      progressIndex: _scrollProgressIndex,
    );
    final origin = _searchOriginLocator ?? _captureLocator();
    final nearest = findNearestSearchMatchIndex(
      matches: res.matches,
      chapterStarts: _chapterStart,
      currentChapter: origin.chapter,
      currentBlock: origin.block,
      currentOffset: origin.offset,
    );
    setState(() {
      _searchMatches = res.matches;
      _searchGroups = res.groups;
      _searchTruncated = res.truncated;
      _searchActiveIndex = nearest;
    });
    if (nearest >= 0) {
      _applySearchMatchAt(nearest);
    } else {
      setState(() => _searchHighlightSelection = null);
      _syncBodyHighlight();
    }
  }

  void _clearSearchResults() {
    _searchDebounce?.cancel();
    setState(() {
      _searchQuery = '';
      _searchMatches = const <BookSearchMatch>[];
      _searchGroups = const <BookSearchChapterGroup>[];
      _searchTruncated = false;
      _searchActiveIndex = -1;
      _searchOriginLocator = null;
      _searchSessionActive = false;
      _searchHighlightSelection = null;
    });
    _syncBodyHighlight();
  }

  void _syncAutoTranslationPause() {
    final paused = _tocOpen || _searchDrawerOpen || _settingsSheetOpen;
    widget.translationService.setAutoTranslationPaused(paused);
    if (!paused && _translationMode && mounted) {
      _scheduleQueueRefill();
    }
  }

  Future<void> _openPromptTemplateEditorFromReader() async {
    final modelKey = await widget.translationService.activeModelKey();
    if (!mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PromptTemplateEditorPage(
          initialTemplate:
              _translationOptions.promptTemplateForModel(modelKey),
          modelName: modelKey,
          onSave: (template) async {
            final next = _translationOptions.withPromptTemplateForModel(
              modelKey,
              template,
            );
            setState(() => _translationOptions = next);
            widget.translationService.updateOptionsConfig(next);
            await widget.repository.setTranslationOptions(next);
          },
        ),
      ),
    );
  }

  void _applySearchMatchAt(int index) {
    if (index < 0 || index >= _searchMatches.length) return;
    final hit = _searchMatches[index];
    _lastClickedHighlightId = null;
    _lastClickedHighlightAnchor = null;
    _jumpToLocator(
      ReadingLocator(chapter: hit.chapter, block: hit.block, offset: hit.start),
      tocTitleOverride: hit.chapterTitle,
      scrollOriginFraction: 0.22,
    );
    final globalOrder =
        _globalBlockIndex(hit.chapter, hit.block) * 256 + hit.cellIndex;
    final blockId = 'ch${hit.chapter}_b${hit.block}_c${hit.cellIndex}';
    setState(() {
      _searchActiveIndex = index;
      _searchSessionActive = true;
      _searchHighlightSelection = ReaderTextSelection(
        anchor: ReaderSelectionEndpoint(
          blockId: blockId,
          order: globalOrder,
          start: hit.start,
          end: hit.end,
        ),
        focus: ReaderSelectionEndpoint(
          blockId: blockId,
          order: globalOrder,
          start: hit.start,
          end: hit.end,
        ),
      );
    });
    _syncBodyHighlight();
    _readyToSave = true;
    unawaited(_savePosition());
  }

  void _onSessionBarQueryChanged(EpubDocument doc, String raw) {
    _searchDebounce?.cancel();
    setState(() => _searchQuery = raw);
    if (raw.trim().isEmpty) {
      setState(() {
        _searchMatches = const <BookSearchMatch>[];
        _searchGroups = const <BookSearchChapterGroup>[];
        _searchTruncated = false;
        _searchActiveIndex = -1;
        _searchSessionActive = true;
        _searchHighlightSelection = null;
      });
      _syncBodyHighlight();
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      final res = searchEpubDocument(
        doc: doc,
        query: raw.trim(),
        chapterStarts: _chapterStart,
        progressIndex: _scrollProgressIndex,
      );
      final origin = _searchOriginLocator ??= _captureLocator();
      final nearest = findNearestSearchMatchIndex(
        matches: res.matches,
        chapterStarts: _chapterStart,
        currentChapter: origin.chapter,
        currentBlock: origin.block,
        currentOffset: origin.offset,
      );
      setState(() {
        _searchMatches = res.matches;
        _searchGroups = res.groups;
        _searchTruncated = res.truncated;
        _searchSessionActive = true;
        if (res.matches.isEmpty) {
          _searchActiveIndex = -1;
          _searchHighlightSelection = null;
        }
      });
      if (nearest >= 0) {
        _applySearchMatchAt(nearest);
      } else {
        _syncBodyHighlight();
      }
    });
  }

  void _selectSearchMatchFromDrawer(int index) {
    FocusManager.instance.primaryFocus?.unfocus();
    _applySearchMatchAt(index);
    _scaffoldKey.currentState?.closeEndDrawer();
    _dismissToolbar();
  }

  void _stepSearchMatch(int delta) {
    if (_searchMatches.isEmpty) return;
    final len = _searchMatches.length;
    final cur = _searchActiveIndex < 0 ? 0 : _searchActiveIndex;
    final next = ((cur + delta) % len + len) % len;
    _applySearchMatchAt(next);
  }

  void _closeSearchMode() {
    setState(() {
      _searchSessionActive = false;
      _searchHighlightSelection = null;
      _searchOriginLocator = null;
    });
    _syncBodyHighlight();
  }

  Widget _buildSearchDrawer() {
    final doc = _doc;
    if (doc == null) return const Drawer(child: SizedBox.shrink());
    return BookSearchDrawer(
      query: _searchQuery,
      matches: _searchMatches,
      groups: _searchGroups,
      truncated: _searchTruncated,
      activeMatchIndex: _searchActiveIndex,
      isOpen: _searchDrawerOpen,
      onQueryChanged: (raw) => _onSearchQueryChanged(doc, raw),
      onSelectMatch: _selectSearchMatchFromDrawer,
      onClearSearch: _clearSearchResults,
    );
  }

  Widget _buildSearchSessionBar(ThemeData theme) {
    final doc = _doc;
    return BookSearchSessionBar(
      query: _searchQuery,
      activeMatchIndex: _searchActiveIndex,
      totalMatches: _searchMatches.length,
      focusNode: _searchBarFocusNode,
      onQueryChanged: (raw) {
        if (doc != null) _onSessionBarQueryChanged(doc, raw);
      },
      onPrevious: () => _stepSearchMatch(-1),
      onNext: () => _stepSearchMatch(1),
      onOpenDrawer: _openBookSearchDrawer,
      onClose: _closeSearchMode,
    );
  }

  Widget _buildQuickJumpPanel(ThemeData theme, EpubDocument doc) {
    final anchors = buildLogicalChapterAnchors(
      doc,
      _scrollProgressIndex,
      _chapterStart,
    );
    final barBg = theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface;

    return ValueListenableBuilder<({double chapterRemainPct, double totalPct})>(
      valueListenable: _scrollProgress,
      builder: (context, scrollProg, _) {
        final cur = _captureLocator();
        final curGlobal = _totalBlocks <= 0
            ? 0
            : _globalBlockIndex(cur.chapter, cur.block);
        final prevAnchor = findPreviousChapterAnchor(anchors, curGlobal);
        final nextAnchor = findNextChapterAnchor(anchors, curGlobal);
        final currentFraction = _verticalScroll
            ? (scrollProg.totalPct / 100.0).clamp(0.0, 1.0)
            : _currentBookFraction();
        final displayFraction = (_quickJumpDragging &&
                _quickJumpDraftProgress != null)
            ? _quickJumpDraftProgress!.clamp(0.0, 1.0)
            : (_quickJumpSettlingFraction ?? currentFraction).clamp(0.0, 1.0);

        return Material(
          color: barBg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '上一章',
                      visualDensity: VisualDensity.compact,
                      onPressed: prevAnchor == null
                          ? null
                          : () => _stepQuickJumpChapter(doc, -1),
                      icon: const Icon(
                        Icons.keyboard_double_arrow_left_rounded,
                      ),
                    ),
                    IconButton(
                      tooltip: '上一步',
                      visualDensity: VisualDensity.compact,
                      onPressed: _quickJumpHistory.canGoBack
                          ? () => _stepQuickJumpHistory(-1)
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 16.0,
                          trackShape: const RoundedRectSliderTrackShape(),
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 8.0,
                            elevation: 1.0,
                            pressedElevation: 2.0,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 14.0,
                          ),
                        ),
                        child: Slider(
                          value: displayFraction,
                          onChangeStart: (value) => setState(() {
                            _quickJumpDragging = true;
                            _quickJumpDraftProgress = value;
                            _quickJumpSettlingFraction = null;
                            _quickJumpSettlingToken = null;
                          }),
                          onChanged: (value) =>
                              setState(() => _quickJumpDraftProgress = value),
                          onChangeEnd: (value) =>
                              _commitQuickJumpDragFraction(doc, value),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '下一步',
                      visualDensity: VisualDensity.compact,
                      onPressed: _quickJumpHistory.canGoForward
                          ? () => _stepQuickJumpHistory(1)
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                    IconButton(
                      tooltip: '下一章',
                      visualDensity: VisualDensity.compact,
                      onPressed: nextAnchor == null
                          ? null
                          : () => _stepQuickJumpChapter(doc, 1),
                      icon: const Icon(
                        Icons.keyboard_double_arrow_right_rounded,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBottomBar(ThemeData theme, EpubDocument? doc) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          IconButton(
            tooltip: '目录 / 书签 / 阅读笔记',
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
            tooltip: '阅读设置',
            onPressed: () => unawaited(_showReaderSettings()),
            icon: const Icon(Icons.settings_outlined),
          ),
          IconButton(
            tooltip: '快速翻页',
            onPressed: doc == null ? null : () => _toggleQuickJump(doc),
            icon: Icon(
              Icons.linear_scale_rounded,
              color: _quickJumpVisible ? theme.colorScheme.primary : null,
            ),
          ),
          IconButton(
            tooltip: '搜索',
            onPressed: doc == null ? null : _openBookSearchDrawer,
            icon: Icon(
              Icons.search,
              color: (_searchDrawerOpen || _searchSessionActive)
                  ? theme.colorScheme.primary
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  List<int> _pageFirstBlocks(List<ChapterPage> pages) => [
        for (final p in pages)
          p.entries.isNotEmpty ? p.entries.first.index : p.firstBlock,
      ];

  List<int> _pageFirstGlobalBlocks(int chapterIndex, List<ChapterPage> pages) {
    final fallbackBase =
        chapterIndex >= 0 && chapterIndex < _chapterStart.length
            ? _chapterStart[chapterIndex]
            : 0;
    return [
      for (final p in pages)
        if (p.entries.isNotEmpty)
          ((p.entries.first.sourceChapterIndex != null &&
                      p.entries.first.sourceChapterIndex! >= 0 &&
                      p.entries.first.sourceChapterIndex! <
                          _chapterStart.length)
                  ? _chapterStart[p.entries.first.sourceChapterIndex!]
                  : fallbackBase) +
              p.entries.first.index
        else
          fallbackBase + p.firstBlock,
    ];
  }

  ({String percentText, String remainingText}) _pagedProgressParts() {
    final total = _totalPages <= 0 ? 1 : _totalPages;
    final percent = (_bookIndex + 1) / total * 100;
    final chapterPages = _currentChapterCount;
    final doc = _doc;
    final progressIndex = _scrollProgressIndex;
    final currentPages = _pageCache[_chapterIndex];
    final int remaining;
    if (doc != null &&
        progressIndex != null &&
        currentPages != null &&
        currentPages.isNotEmpty) {
      remaining = progressIndex.computePagedRemainingPages(
        currentChapter: _chapterIndex,
        currentPage: _pageIndex,
        chapterStarts: _chapterStart,
        currentChapterPageBlocks: _pageFirstBlocks(currentPages),
        currentChapterPageGlobalBlocks:
            _pageFirstGlobalBlocks(_chapterIndex, currentPages),
        pageCountForChapter: (c) => _estimatePages(doc.chapters[c]),
        cachedPageBlocksForChapter: (c) {
          final p = _pageCache[c];
          return p == null ? null : _pageFirstBlocks(p);
        },
      );
    } else {
      remaining = chapterPages == 0
          ? 0
          : (chapterPages - _pageIndex - 1).clamp(0, chapterPages);
    }
    return (
      percentText: '${percent.toStringAsFixed(1)}%',
      remainingText: '本章剩余 $remaining 页',
    );
  }

  Widget _buildPagedBottomInfo(ThemeData theme) {
    final parts = _pagedProgressParts();
    final style = theme.textTheme.bodySmall?.copyWith(
      fontSize: 13,
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    switch (_bottomInfoLayout) {
      case BottomInfoLayout.splitEdges:
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(parts.percentText, style: style),
            Text(parts.remainingText, style: style),
          ],
        );
      case BottomInfoLayout.centered:
      case BottomInfoLayout.hidden:
      case BottomInfoLayout.builtInBar:
        return Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 56,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(parts.percentText, style: style),
                ),
              ),
              Text(' · ', style: style),
              SizedBox(
                width: 112,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(parts.remainingText, style: style),
                ),
              ),
            ],
          ),
        );
    }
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
    if (!mounted) return;
    setState(() => _showEntryOverlay = false);
    Future<void>.delayed(const Duration(milliseconds: 200), () {
      if (mounted) setState(() => _overlayRemoved = true);
    });
    if (_interactionLoaded &&
        _modelRuntimeConfig.loadPolicy == ModelLoadPolicy.onReaderEnter &&
        !widget.translationService.isModelLoaded) {
      unawaited(
        widget.translationService.loadModelNow().then<Object?>(
          (f) => f,
          onError: (_) => null,
        ),
      );
    }
  }



  double _scrollBlockTopPadding(int chapterIndex, int blockIndex, EpubBlock block) {
    final globalIdx = _globalBlockIndex(chapterIndex, blockIndex);
    final isChapterStart = (chapterIndex == 0 && blockIndex == 0) ||
        (_scrollProgressIndex?.isLogicalChapterStart(globalIdx) ??
            (blockIndex == 0));
    if (isChapterStart) {
      return 8.0 + block.marginTopEm * _fontSize;
    }
    return _paragraphSpacingForBlock(block);
  }

  double _scrollBlockBottomPadding(int globalIndex) {
    final idx = _scrollProgressIndex;
    if (idx == null || !idx.isLogicalChapterEnd(globalIndex)) {
      return 0.0;
    }
    return _typography.chapterSpacingLines * _fontSize * _typography.lineHeight;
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
                ChapterPaginator.imageDisplayHeight(
                  prev,
                  viewportWidth,
                  maxHeight: _scrollImageMaxHeight(context),
                ) +
                16;
          } else if (prev.text.trim().isNotEmpty) {
            precedingHeight += ChapterPaginator.measureTextHeight(
              prev.text,
              _styleForBlock(prev, theme),
              _scrollTextWidthForBlock(prev, viewportWidth),
            );
          }
          precedingHeight += _scrollBlockBottomPadding(_globalBlockIndex(0, i));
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
        top: _effectiveTopSystemInset(context) + _extraTopPadding,
        bottom: MediaQuery.paddingOf(context).bottom + _extraBottomPadding,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
        final nextSize = Size(constraints.maxWidth, constraints.maxHeight);
        final prevSize = _lastViewportSize;
        if (prevSize != null &&
            ((prevSize.width - nextSize.width).abs() > 2.0 ||
                (prevSize.height - nextSize.height).abs() > 2.0)) {
          _resizeDebounceTimer?.cancel();
          _resizeDebounceTimer = Timer(const Duration(milliseconds: 140), () {
            if (!mounted) return;
            _scheduleSelectionBarRefresh();
            if (_translationMode && !_isAutoTranslationSuppressed) {
              _scheduleQueueRefill();
            }
          });
        }
        _lastViewportSize = nextSize;
        final hMargins = _effectiveHorizontalMargins(constraints.maxWidth);
        _lastScrollViewportWidth = constraints.maxWidth;
        _lastScrollViewportHeight = constraints.maxHeight;
          double verifyAlignment = _pendingScrollVerifyAlignment;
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
            if (_pendingScrollVerifyToken == _jumpToken) {
              _pendingScrollVerifyAlignment = _jumpAlignment;
              verifyAlignment = _jumpAlignment;
            }
            _pendingLocator = null;
            _pendingScrollOriginFraction = 0.0;
          }
          final jump = _jumpIndex;
          final alignment = _jumpAlignment;
          final verifyToken = _pendingScrollVerifyToken;
          final verifyIdx = _pendingScrollVerifyIndex;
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
              if (verifyToken != null &&
                  verifyIdx != null &&
                  verifyToken == _jumpToken) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted ||
                      !_verticalScroll ||
                      verifyToken != _jumpToken ||
                      !_itemScrollController.isAttached) {
                    return;
                  }
                  if (_pendingScrollVerifyToken == verifyToken) {
                    _pendingScrollVerifyToken = null;
                    _pendingScrollVerifyIndex = null;
                  }
                  final positions = _itemPositionsListener.itemPositions.value;
                  ItemPosition? hit;
                  for (final p in positions) {
                    if (p.index == verifyIdx) {
                      hit = p;
                      break;
                    }
                  }
                  if (hit == null ||
                      (hit.itemLeadingEdge - verifyAlignment).abs() > 0.08) {
                    _itemScrollController.jumpTo(
                      index: verifyIdx.clamp(0, _totalBlocks),
                      alignment: verifyAlignment,
                    );
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted || !_verticalScroll) return;
                      _updateScrollProgress();
                      _updateScrollBookmarkTarget();
                      if (_quickJumpSettlingToken == verifyToken) {
                        setState(() {
                          _quickJumpSettlingFraction = null;
                          _quickJumpSettlingToken = null;
                        });
                      }
                    });
                    return;
                  }
                  _updateScrollProgress();
                  _updateScrollBookmarkTarget();
                  if (_quickJumpSettlingToken == verifyToken) {
                    setState(() {
                      _quickJumpSettlingFraction = null;
                      _quickJumpSettlingToken = null;
                    });
                  }
                });
              } else {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted || !_verticalScroll) return;
                  _updateScrollProgress();
                  _updateScrollBookmarkTarget();
                  if (_quickJumpSettlingToken != null) {
                    setState(() {
                      _quickJumpSettlingFraction = null;
                      _quickJumpSettlingToken = null;
                    });
                  }
                });
              }
            }
          });
          return NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification) {
                _scrollDragging = true;
                _scrollJitterFilter.reset();
              }
              _onScroll();
              if (notification is UserScrollNotification) {
                _pinnedTocIndex = null;
                _pendingScrollVerifyToken = null;
                if (_quickJumpSettlingFraction != null ||
                    _quickJumpSettlingToken != null) {
                  setState(() {
                    _quickJumpSettlingFraction = null;
                    _quickJumpSettlingToken = null;
                  });
                }
              }
              if (notification is ScrollUpdateNotification &&
                  _activeHighlightMenu != null) {
                final delta = notification.scrollDelta;
                if (delta != null && delta.abs() > 2.0) {
                  _closeHighlightMenu();
                }
              }
              if (notification is ScrollUpdateNotification &&
                  _verticalScroll &&
                  _dragSelection != null &&
                  !_isActivelySelecting) {
                final delta = notification.scrollDelta;
                if (delta != null && delta != 0.0) {
                  _scrollVisualShiftY.value -= delta;
                }
              } else if (notification is ScrollEndNotification) {
                _scrollDragging = false;
                _scrollJitterFilter.reset();
                _lastScrollMetricsMs = 0;
                _updateScrollProgress();
                _updateScrollBookmarkTarget();
                final locator = _captureLocator();
                _clearLastClickedHighlightIfFar(locator.chapter, locator.block);
                if (locator.chapter != _chapterIndex) {
                  final currentDoc = _doc;
                  _pinnedTocIndex = null;
                  setState(() {
                    _chapterIndex = locator.chapter;
                    if (currentDoc != null) {
                      _chapterTitle = _resolveChapterTitle(
                        currentDoc,
                        locator.chapter,
                        locator.block,
                      );
                    }
                  });
                }
                if (_dragSelection != null && !_isActivelySelecting) {
                  _scheduleSelectionBarRefresh();
                }
                _flushVisibleDeferredTranslations();
                _pruneDistantTranslationTasks();
                if (_translationMode) _scheduleQueueRefill();
              }
              return false;
            },
            child: ClipRect(
              clipper: _MarginClipper(
                left: hMargins.left,
                right: hMargins.right,
              ),
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.noScaling,
                ),
                child: ScrollablePositionedList.builder(
                itemCount: _totalBlocks + 1,
                addSemanticIndexes: false,
                initialScrollIndex: jump ?? 0,
                initialAlignment: alignment,
                itemScrollController: _itemScrollController,
                scrollOffsetController: _scrollOffsetController,
                itemPositionsListener: _itemPositionsListener,
                padding: EdgeInsets.only(
                  left: hMargins.left,
                  right: hMargins.right,
                ),
                physics: SmoothScrollPhysics(
                  jitterFilter: _scrollJitterFilter,
                  devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
                ),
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
                final bottomSpacing = _scrollBlockBottomPadding(globalIndex);
                final blockKey = 'canvas:$chapterIndex:$blockIndex';
                return RepaintBoundary(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _blockNotifierFor(blockKey),
                    builder: (context, _, _) => _blockView(
                      chapter,
                      block,
                      blockIndex,
                      theme,
                      scrollTopPadding: topSpacing,
                      scrollBottomPadding: bottomSpacing,
                    ),
                  ),
                );
              },
            ),
            ),
            ),
          );
        },
      ),
    );
  }

  double _rowWidthForLayout({required bool paged}) {
    if (paged && _lastPagingWidth > 40) return _lastPagingWidth;
    final vw = _lastScrollViewportWidth > 40
        ? _lastScrollViewportWidth
        : MediaQuery.sizeOf(context).width;
    final hMargins = _effectiveHorizontalMargins(vw);
    return (vw - hMargins.left - hMargins.right)
        .clamp(40.0, vw)
        .toDouble();
  }

  double _contentWidthForBlock(
    EpubBlock block,
    TextStyle style, {
    required bool paged,
  }) =>
      ChapterPaginator.effectiveWidthForBlock(
        block,
        style,
        _rowWidthForLayout(paged: paged),
      );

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
    double? scrollBottomPadding,
    List<({int start, int end})>? cellRanges,
    Map<int, String>? pagedCellTranslations,
    bool trailingHyphen = false,
    Map<int, bool>? cellTrailingHyphens,
    bool standaloneSlice = false,
  }) {
    final effectiveIndent = firstLineIndentEm > 0
        ? firstLineIndentEm
        : _indentEmForBlock(block);
    final locator = EpubLocator(chapter: chapter.index, paragraph: index);
    final translationKey = locator.encode();
    final translation = _translations[translationKey];
    final busy = _busy.contains(translationKey);
    final isStreaming = _streamingKeys.contains(translationKey);
    final streamProgress = _streamingProgress[translationKey];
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
          : adaptTextColorForBackground(
              Color(block.colorValue!),
              _themeBackground,
              _originalColor,
            ),
    );
    final align = _alignForBlock(block);
    final baseOrder = _globalBlockIndex(chapter.index, index) * 256;
    final sliceEnd = overrideText == null
        ? block.text.length
        : (sliceStart + overrideText.length).clamp(sliceStart, block.text.length);
    final paragraphIndentUnits = firstFragment && sliceStart == 0
        ? firstLineIndentCodeUnits(effectiveIndent)
        : 0;
    final rowWidth = _rowWidthForLayout(paged: paged);
    final contentWidth = _contentWidthForBlock(
      block,
      base ?? const TextStyle(),
      paged: paged,
    );
    Widget content;
    switch (block.type) {
      case EpubBlockType.heading:
        final headingStyle =
            _styleForBlock(block, theme).copyWith(color: _originalColor);
        final headingWidth = _contentWidthForBlock(
          block,
          headingStyle,
          paged: paged,
        );
        final headingHasLinks = block.inlines.any(
          (i) => _shouldTreatInlineAsLink(i, sourceChapterHref: chapter.href),
        );
        if (headingHasLinks) {
          content = SelectableTextRegion(
            registry: _bodyRegistry,
            blockRef: SelectableBlockRef(
              id: 'ch${chapter.index}_b${index}_c0',
              order: baseOrder,
              sourceText: block.text,
              sliceStart: sliceStart,
              sliceEnd: sliceEnd,
            ),
            child: _richText(
              block,
              headingStyle,
              theme,
              align,
              start: sliceStart,
              length: overrideText?.length,
              indent: false,
              maxWidth: headingWidth,
              trailingHyphen: trailingHyphen,
              sourceChapterHref: chapter.href,
            ),
          );
          break;
        }
        final headingDisplay = _displayTextForBlock(
          block,
          style: headingStyle,
          maxWidth: headingWidth,
        );
        var renderedHeading = overrideText == null
            ? headingDisplay
            : sliceDisplayByOriginalRange(
                headingDisplay,
                sliceStart.clamp(0, block.text.length),
                sliceEnd,
              );
        if (trailingHyphen) {
          renderedHeading = '$renderedHeading$syntheticHyphenMarker';
        }
        content = SelectableTextRegion(
          registry: _bodyRegistry,
          blockRef: SelectableBlockRef(
            id: 'ch${chapter.index}_b${index}_c0',
            order: baseOrder,
            sourceText: block.text,
            sliceStart: sliceStart,
            sliceEnd: sliceEnd,
          ),
          child: Text(
            renderedHeading,
            textAlign: align,
            style: headingStyle,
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
          child: SelectableTextRegion(
            registry: _bodyRegistry,
            blockRef: SelectableBlockRef(
              id: 'ch${chapter.index}_b${index}_c0',
              order: baseOrder,
              sourceText: block.text,
              sliceStart: sliceStart,
              sliceEnd: sliceEnd,
            ),
            child: _richText(
              block,
              base?.copyWith(fontStyle: FontStyle.italic),
              theme,
              align,
              start: sliceStart,
              length: overrideText?.length,
              indent: false,
              maxWidth: contentWidth,
              trailingHyphen: trailingHyphen,
              standaloneSlice: standaloneSlice,
              sourceChapterHref: chapter.href,
            ),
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
                  onTapUp: block.inlines.any(
                          (i) => _shouldTreatInlineAsLink(
                            i,
                            sourceChapterHref: chapter.href,
                          ),
                        )
                      ? null
                      : (details) => _handleBlockTextTap(
                            tapContext: itemContext,
                            globalPosition: details.globalPosition,
                            locator: locator,
                            blockType: block.type,
                            sourceText: block.text,
                            sliceStart: sliceStart,
                          ),
                  child: SelectableTextRegion(
                    registry: _bodyRegistry,
                    blockRef: SelectableBlockRef(
                      id: 'ch${chapter.index}_b${index}_c0',
                      order: baseOrder,
                      sourceText: block.text,
                      sliceStart: sliceStart,
                      sliceEnd: sliceEnd,
                    ),
                    child: _richText(
                      block,
                      base,
                      theme,
                      align,
                      start: sliceStart,
                      length: overrideText?.length,
                      indent: false,
                      maxWidth: contentWidth,
                      trailingHyphen: trailingHyphen,
                      standaloneSlice: standaloneSlice,
                      sourceChapterHref: chapter.href,
                    ),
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
          child: SelectableTextRegion(
            registry: _bodyRegistry,
            blockRef: SelectableBlockRef(
              id: 'ch${chapter.index}_b${index}_c0',
              order: baseOrder,
              sourceText: block.text,
              sliceStart: sliceStart,
              sliceEnd: sliceEnd,
            ),
            child: Text(
              overrideText ?? block.text,
              style: base?.copyWith(
                fontFamily: 'monospace',
                fontSize: _fontSize * 0.9,
              ),
            ),
          ),
        );
        break;
      case EpubBlockType.tableRow:
        final cellWidth = tableCellWidth(rowWidth, block.cells.length);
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
                      final cellEnd = cellRanges != null &&
                              c < cellRanges.length
                          ? cellRanges[c].end
                          : cellText.length;
                      final hasSliceText =
                          cellText.isNotEmpty && cellEnd > cellStart;
                      final cellHasLinks = block.cells[c].any(
                        (r) => _shouldTreatInlineAsLink(
                          r,
                          sourceChapterHref: chapter.href,
                        ),
                      );
                      final cellChild = hasSliceText
                          ? _tableCellText(
                              block.cells[c],
                              base,
                              cellWidth: cellWidth,
                              sourceChapterHref: chapter.href,
                              trailingHyphen: cellTrailingHyphens?[c] == true,
                              range: cellRanges != null &&
                                      c < cellRanges.length
                                  ? cellRanges[c]
                                  : null,
                            )
                          : const SizedBox.shrink();
                      final cellKey = tableCellTranslationKey(
                        chapter.index,
                        index,
                        c,
                      );
                      final cellTr = paged
                          ? (pagedCellTranslations != null
                              ? pagedCellTranslations[c]
                              : null)
                          : (showTranslation ? _translations[cellKey] : null);
                      final cellBusy = _busy.contains(cellKey);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (hasSliceText)
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: cellHasLinks
                                  ? null
                                  : (details) => _handleBlockTextTap(
                                        tapContext: cellContext,
                                        globalPosition: details.globalPosition,
                                        locator: locator,
                                        blockType: block.type,
                                        sourceText: cellText,
                                        sliceStart: cellStart,
                                        cellIndex: c,
                                      ),
                              child: SelectableTextRegion(
                                registry: _bodyRegistry,
                                blockRef: SelectableBlockRef(
                                  id: 'ch${chapter.index}_b${index}_c$c',
                                  order: baseOrder + c,
                                  sourceText: cellText,
                                  sliceStart: cellStart,
                                  sliceEnd: cellEnd,
                                ),
                                child: cellChild,
                              ),
                            )
                          else
                            cellChild,
                          if (cellTr != null && !_hideTranslations)
                            _cellTranslationBox(
                              theme: theme,
                              translation: cellTr,
                              translationKey: cellKey,
                              sourceBlock: block,
                              topMargin: hasSliceText ? 6.0 : 0.0,
                              isStreaming: !paged && _streamingKeys.contains(cellKey),
                              streamProgress: !paged ? _streamingProgress[cellKey] : null,
                              onRetranslate: () => unawaited(
                                _retranslate(
                                  locator,
                                  cellText,
                                  cellIndex: c,
                                ),
                              ),
                            ),
                          if (cellBusy && showBusy && cellTr == null)
                            Padding(
                              padding:
                                  EdgeInsets.only(top: hasSliceText ? 6 : 2),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  const LinearProgressIndicator(minHeight: 2),
                                  if (paged &&
                                      _streamingKeys.contains(cellKey) &&
                                      _streamingProgress[cellKey] != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Text(
                                        '翻译中 ${_streamingProgress[cellKey]!.done}/${_streamingProgress[cellKey]!.total}…',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                          color: theme
                                              .colorScheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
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
        final imageMaxHeight = paged
            ? (_lastPagingHeight > 32 ? _lastPagingHeight - 16.0 : 420.0)
            : _scrollImageMaxHeight(context);
        content = Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: _imageView(
            block,
            maxWidth: rowWidth,
            maxHeight: imageMaxHeight,
          ),
        );
        break;
      case EpubBlockType.paragraph:
        final rich = overrideText == null
            ? _richText(
                block,
                base,
                theme,
                align,
                indent: block.type == EpubBlockType.paragraph && firstFragment,
                firstLineIndentEm: effectiveIndent,
                maxWidth: contentWidth,
                trailingHyphen: trailingHyphen,
                standaloneSlice: standaloneSlice,
                sourceChapterHref: chapter.href,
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
                maxWidth: contentWidth,
                trailingHyphen: trailingHyphen,
                standaloneSlice: standaloneSlice,
                sourceChapterHref: chapter.href,
              );
        content = SelectableTextRegion(
          registry: _bodyRegistry,
          blockRef: SelectableBlockRef(
            id: 'ch${chapter.index}_b${index}_c0',
            order: baseOrder,
            sourceText: block.text,
            sliceStart: sliceStart,
            sliceEnd: sliceEnd,
            leadingIndentChars: paragraphIndentUnits,
          ),
          child: rich,
        );
        break;
    }

    final interleaveItems = (!paged &&
            _translationOptions.sentenceInterleaveDisplay &&
            translation != null &&
            showTranslation &&
            !_hideTranslations &&
            (block.type == EpubBlockType.paragraph ||
                block.type == EpubBlockType.quote ||
                block.type == EpubBlockType.listItem))
        ? _translationRenderCache.resolveInterleave(
            blockKey: translationKey,
            sourceText: block.text,
            fullTranslation: translation,
            sentenceTargets: _sentenceTranslations[translationKey],
            streaming: isStreaming,
            mergeMode: _translationOptions.sentenceMergeMode,
            activeTerms: _bookGlossaryTerms,
            maxTermsPerChunk: SentenceSplitter.effectiveSafeTermLimit(
              _translationOptions.maxTermsPerSentence,
            ),
            sourceInlines: _translationOptions.preserveInlineFormatTags
                ? block.inlines
                : null,
            glossaryVersion: _glossaryVersion,
          )
        : null;

    if (interleaveItems != null && interleaveItems.length >= 2) {
      final hasBlockLinks = block.inlines.any(
        (i) => _shouldTreatInlineAsLink(i, sourceChapterHref: chapter.href),
      );
      return Padding(
        padding: EdgeInsets.only(
          top: scrollTopPadding ?? _paragraphSpacingForBlock(block),
          bottom: scrollBottomPadding ?? 0.0,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in interleaveItems) ...[
              if (item.sentenceIndex > 0) const SizedBox(height: 4),
              Builder(
                builder: (tapContext) {
                  final sentFirst =
                      item.sentenceIndex == 0 && item.source.start == 0;
                  final sentIndentUnits = sentFirst ? paragraphIndentUnits : 0;
                  Widget buildSentRegion(double? effectiveMaxWidth) {
                    return SelectableTextRegion(
                      registry: _bodyRegistry,
                      blockRef: SelectableBlockRef(
                        id: 'ch${chapter.index}_b${index}_c0',
                        order: baseOrder,
                        sourceText: block.text,
                        sliceStart: item.source.start,
                        sliceEnd: item.source.end,
                        leadingIndentChars: sentIndentUnits,
                      ),
                      child: _richText(
                        block,
                        block.type == EpubBlockType.quote
                            ? base?.copyWith(fontStyle: FontStyle.italic)
                            : base,
                        theme,
                        align,
                        start: item.source.start,
                        length: item.source.text.length,
                        indent:
                            block.type == EpubBlockType.paragraph && sentFirst,
                        firstLineIndentEm: sentFirst ? effectiveIndent : 0.0,
                        maxWidth: effectiveMaxWidth,
                        standaloneSlice: true,
                        sourceChapterHref: chapter.href,
                      ),
                    );
                  }
                  if (block.type == EpubBlockType.quote) {
                    final quoteWidth = math.max(40.0, contentWidth - 15.0);
                    return GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: hasBlockLinks
                          ? null
                          : (details) => _handleBlockTextTap(
                                tapContext: tapContext,
                                globalPosition: details.globalPosition,
                                locator: locator,
                                blockType: block.type,
                                sourceText: block.text,
                                sliceStart: item.source.start,
                                leadingIndentChars: sentIndentUnits,
                              ),
                      child: Container(
                        padding: const EdgeInsets.only(left: 12),
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(width: 3, color: theme.dividerColor),
                          ),
                        ),
                        child: buildSentRegion(quoteWidth),
                      ),
                    );
                  }
                  if (block.type == EpubBlockType.listItem) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (sentFirst)
                          Text('• ', style: base)
                        else
                          SizedBox(width: _fontSize * 0.8),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, itemConstraints) =>
                                GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: hasBlockLinks
                                  ? null
                                  : (details) => _handleBlockTextTap(
                                        tapContext: tapContext,
                                        globalPosition: details.globalPosition,
                                        locator: locator,
                                        blockType: block.type,
                                        sourceText: block.text,
                                        sliceStart: item.source.start,
                                        leadingIndentChars: sentIndentUnits,
                                      ),
                              child: buildSentRegion(itemConstraints.maxWidth),
                            ),
                          ),
                        ),
                      ],
                    );
                  }
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: hasBlockLinks
                        ? null
                        : (details) => _handleBlockTextTap(
                              tapContext: tapContext,
                              globalPosition: details.globalPosition,
                              locator: locator,
                              blockType: block.type,
                              sourceText: block.text,
                              sliceStart: item.source.start,
                              leadingIndentChars: sentIndentUnits,
                            ),
                    child: buildSentRegion(contentWidth),
                  );
                },
              ),
              if (item.translation.trim().isNotEmpty)
                _buildTranslationContainer(
                  theme: theme,
                  text: item.translation,
                  translationKey: translationKey,
                  sourceBlock: block,
                  sourceSliceStart: item.source.start,
                  sourceSliceEnd: item.source.end,
                  margin: _translationTypography.scrollMargin,
                  padding: _translationTypography.boxPadding(),
                  sentenceBusyKey: '$translationKey#${item.sentenceIndex}',
                  isStreaming: isStreaming &&
                      streamProgress != null &&
                      item.sentenceIndex == streamProgress.done - 1,
                  streamProgress: isStreaming &&
                          streamProgress != null &&
                          item.sentenceIndex == streamProgress.done - 1
                      ? streamProgress
                      : null,
                  onRetranslate: () => unawaited(
                    _translationOptions.sentenceInterleaveDisplay &&
                            _translationOptions.retranslateSingleSentence
                        ? _retranslateSentence(
                            locator,
                            block.text,
                            item.sentenceIndex,
                          )
                        : _retranslate(locator, block.text),
                  ),
                )
              else if (isStreaming &&
                  busy &&
                  showBusy &&
                  streamProgress != null &&
                  item.sentenceIndex == streamProgress.done)
                const Padding(
                  padding: EdgeInsets.only(top: 4, bottom: 4),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
            ],
          ],
        ),
      );
    }

    return Padding(
      padding: paged
          ? EdgeInsets.zero
          : EdgeInsets.only(
              top: scrollTopPadding ?? _paragraphSpacingForBlock(block),
              bottom: scrollBottomPadding ?? 0.0,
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
                      block.inlines.any(
                        (i) => _shouldTreatInlineAsLink(
                          i,
                          sourceChapterHref: chapter.href,
                        ),
                      )
                  ? null
                  : (details) => _handleBlockTextTap(
                        tapContext: tapContext,
                        globalPosition: details.globalPosition,
                        locator: locator,
                        blockType: block.type,
                        sourceText: block.text,
                        sliceStart: sliceStart,
                        leadingIndentChars: paragraphIndentUnits,
                      ),
              child: content,
            ),
          ),
          if (translation != null && showTranslation && !_hideTranslations)
            _buildTranslationContainer(
              theme: theme,
              text: translation,
              translationKey: translationKey,
              sourceBlock: block,
              margin: _translationTypography.scrollMargin,
              padding: _translationTypography.boxPadding(),
              isStreaming: isStreaming,
              streamProgress: streamProgress,
              onRetranslate: () => unawaited(_retranslate(locator, block.text)),
            ),
          if (busy && showBusy && (paged || translation == null))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const LinearProgressIndicator(minHeight: 2),
                  if (paged && isStreaming && streamProgress != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '翻译中 ${streamProgress.done}/${streamProgress.total}…',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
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
    double? maxWidth,
    bool trailingHyphen = false,
    bool standaloneSlice = false,
    String? sourceChapterHref,
  }) {
    final effectiveStandalone =
        standaloneSlice && (start > 0 || length != null);
    final hyphenate = _shouldHyphenateBlock(block);
    final effectiveIndentEm = indent && start == 0 ? firstLineIndentEm : 0.0;
    final indentSpan = indent && start == 0
        ? buildFirstLineIndentSpan(
            firstLineIndentEm,
            base?.fontSize ?? _fontSize,
          )
        : null;
    final rawFullLen =
        block.inlines.fold<int>(0, (sum, i) => sum + i.text.length);
    final inlinesAligned =
        block.inlines.isNotEmpty && rawFullLen == block.text.length;
    if (block.inlines.isEmpty || (effectiveStandalone && !inlinesAligned)) {
      String text;
      if (effectiveStandalone) {
        final s = start.clamp(0, block.text.length);
        final e = length == null
            ? block.text.length
            : (s + length).clamp(s, block.text.length);
        final origSlice = block.text.substring(s, e);
        final auto =
            hyphenate ? _hyphenator!.hyphenateText(origSlice) : origSlice;
        if (base != null &&
            maxWidth != null &&
            block.type != EpubBlockType.pre) {
          final candidate = insertForcedWordHyphens(
            auto,
            style: base,
            maxWidth: maxWidth,
            hyphenator: _hyphenator ?? Hyphenator.shared,
          );
          text = materializeVisibleHyphens(
            origText: origSlice,
            candidateText: candidate,
            style: base,
            maxWidth: maxWidth,
            textAlign: align,
            textScaler: MediaQuery.textScalerOf(context),
            firstLineIndentEm: effectiveIndentEm,
            boldFontWeight: _typography.effectiveBoldFontWeight,
            boldFontVariations: _typography.effectiveBoldFontVariations,
            preserveFirstLetterStyle: _preserveFirstLetterStyle,
          );
        } else {
          text = auto;
        }
      } else {
        final displayFull = _displayTextForBlock(
          block,
          style: base,
          maxWidth: maxWidth,
        );
        text = length == null
            ? displayFull
            : sliceDisplayByOriginalRange(
                displayFull,
                start.clamp(0, block.text.length),
                (start + length).clamp(0, block.text.length),
              );
      }
      if (trailingHyphen) {
        text = '$text$syntheticHyphenMarker';
      }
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
    final sliceStart = effectiveStandalone ? start.clamp(0, rawFullLen) : start;
    final sliceEnd = effectiveStandalone
        ? (length == null
            ? rawFullLen
            : (sliceStart + length).clamp(sliceStart, rawFullLen))
        : null;
    final effectiveInlines = effectiveStandalone
        ? sliceEpubInlines(block.inlines, sliceStart, sliceEnd!)
        : block.inlines;
    final rawJoined = effectiveInlines.map((i) => i.text).join();
    final autoHyphenated =
        hyphenate ? _hyphenator!.hyphenateText(rawJoined) : rawJoined;
    final candidateJoined = (base != null && maxWidth != null)
        ? insertForcedWordHyphens(
            autoHyphenated,
            style: base,
            maxWidth: maxWidth,
            hyphenator: _hyphenator ?? Hyphenator.shared,
          )
        : autoHyphenated;
    final displayJoined = (base != null && maxWidth != null)
        ? materializeVisibleHyphens(
            origText: rawJoined,
            candidateText: candidateJoined,
            style: base,
            maxWidth: maxWidth,
            textAlign: align,
            textScaler: MediaQuery.textScalerOf(context),
            firstLineIndentEm: effectiveIndentEm,
            inlines: effectiveInlines,
            boldFontWeight: _typography.effectiveBoldFontWeight,
            boldFontVariations: _typography.effectiveBoldFontVariations,
            preserveFirstLetterStyle: _preserveFirstLetterStyle,
          )
        : candidateJoined;
    final hasHyphens = displayJoined != rawJoined;
    final visibleRuns = <({EpubInline inline, String text})>[];
    final runFilterStart = effectiveStandalone ? 0 : start;
    final runFilterEnd = effectiveStandalone
        ? null
        : (length == null ? null : start + length);
    var cursor = 0;
    for (final inline in effectiveInlines) {
      final runStart = cursor;
      cursor += inline.text.length;
      if (runFilterEnd != null && runStart >= runFilterEnd) break;
      if (runFilterEnd != null && cursor <= runFilterStart) continue;
      final localStart =
          runFilterStart <= runStart ? 0 : runFilterStart - runStart;
      final localEnd = runFilterEnd == null
          ? inline.text.length
          : (runFilterEnd - runStart).clamp(0, inline.text.length);
      if (localStart >= localEnd) continue;
      final runText = !hasHyphens
          ? inline.text.substring(localStart, localEnd)
          : sliceDisplayByOriginalRange(
              displayJoined,
              runStart + localStart,
              runStart + localEnd,
            );
      if (runText.isEmpty) continue;
      visibleRuns.add((inline: inline, text: runText));
    }
    if (trailingHyphen && visibleRuns.isNotEmpty) {
      final last = visibleRuns.last;
      visibleRuns[visibleRuns.length - 1] = (
        inline: last.inline,
        text: '${last.text}$syntheticHyphenMarker',
      );
    }
    final spans = <InlineSpan>[
      ?indentSpan,
    ];
    final isHeading = block.type == EpubBlockType.heading;
    for (final entry in visibleRuns) {
      final inline = entry.inline;
      final runText = entry.text;
      final href = _shouldTreatInlineAsLink(
        inline,
        sourceChapterHref: sourceChapterHref,
      )
          ? inline.href
          : null;
      final runBold = !isHeading &&
          inline.effectiveBold(
            preserveFirstLetter: _preserveFirstLetterStyle,
          );
      final runScale = isHeading
          ? 1.0
          : inline.effectiveFontScale(
              preserveFirstLetter: _preserveFirstLetterStyle,
            );
      if (href == null) {
        spans.add(
          TextSpan(
            text: runText,
            style: TextStyle(
              fontWeight:
                  runBold ? _typography.effectiveBoldFontWeight : null,
              fontVariations:
                  runBold ? _typography.effectiveBoldFontVariations : null,
              fontStyle: inline.italic ? FontStyle.italic : null,
              decoration:
                  inline.underline ? TextDecoration.underline : null,
              fontSize: isHeading
                  ? base?.fontSize
                  : (base?.fontSize ?? _fontSize) * runScale,
            ),
          ),
        );
        continue;
      }
      final recKey = '${sourceChapterHref ?? ''}|$href';
      final recognizer = _linkRecognizers.putIfAbsent(recKey, () {
        return TapGestureRecognizer()
          ..onTap = () {
            unawaited(
              _openHref(
                href,
                sourceChapterHref: sourceChapterHref,
                linkText: inline.text,
              ),
            );
          };
      });
      spans.add(
        TextSpan(
          text: runText,
          recognizer: recognizer,
          style: TextStyle(
            color: theme.colorScheme.primary,
            decoration: TextDecoration.underline,
            fontWeight:
                runBold ? _typography.effectiveBoldFontWeight : null,
            fontVariations:
                runBold ? _typography.effectiveBoldFontVariations : null,
            fontStyle: inline.italic ? FontStyle.italic : null,
            fontSize: isHeading
                ? base?.fontSize
                : (base?.fontSize ?? _fontSize) * runScale,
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
    required double cellWidth,
    ({int start, int end})? range,
    bool trailingHyphen = false,
    String? sourceChapterHref,
  }) {
    final plain = cell.map((r) => r.text).join();
    if (plain.isEmpty) return const SizedBox.shrink();
    final hasBold = cell.any((r) => r.bold);
    final measureStyle = (base ?? const TextStyle()).copyWith(
      fontWeight: hasBold ? _typography.effectiveBoldFontWeight : null,
      fontVariations: hasBold ? _typography.effectiveBoldFontVariations : null,
    );
    final candidateFull = insertForcedWordHyphens(
      plain,
      style: measureStyle,
      maxWidth: cellWidth,
      hyphenator: _hyphenator ?? Hyphenator.shared,
    );
    final displayFull = materializeVisibleHyphens(
      origText: plain,
      candidateText: candidateFull,
      style: measureStyle,
      maxWidth: cellWidth,
      textScaler: MediaQuery.textScalerOf(context),
    );
    final hasHyphens = displayFull != plain;
    if (range != null && range.end <= range.start) {
      return const SizedBox.shrink();
    }

    final visibleRuns = <({EpubInline inline, String text})>[];
    var cursor = 0;
    for (final run in cell) {
      final runStart = cursor;
      cursor += run.text.length;
      if (range == null) {
        final runText = !hasHyphens
            ? run.text
            : sliceDisplayByOriginalRange(displayFull, runStart, cursor);
        if (runText.isNotEmpty) {
          visibleRuns.add((inline: run, text: runText));
        }
        continue;
      }
      if (runStart >= range.end) break;
      if (cursor <= range.start) continue;
      final localStart = range.start <= runStart ? 0 : range.start - runStart;
      final localEnd = (range.end - runStart).clamp(0, run.text.length);
      if (localStart >= localEnd) continue;
      final runText = !hasHyphens
          ? run.text.substring(localStart, localEnd)
          : sliceDisplayByOriginalRange(
              displayFull,
              runStart + localStart,
              runStart + localEnd,
            );
      if (runText.isNotEmpty) {
        visibleRuns.add((inline: run, text: runText));
      }
    }
    if (visibleRuns.isEmpty) {
      return const SizedBox.shrink();
    }
    if (trailingHyphen) {
      final last = visibleRuns.last;
      visibleRuns[visibleRuns.length - 1] = (
        inline: last.inline,
        text: '${last.text}$syntheticHyphenMarker',
      );
    }

    final children = <InlineSpan>[];
    for (final entry in visibleRuns) {
      final run = entry.inline;
      final href = _shouldTreatInlineAsLink(
        run,
        sourceChapterHref: sourceChapterHref,
      )
          ? run.href
          : null;
      TapGestureRecognizer? recognizer;
      if (href != null) {
        final recKey = '${sourceChapterHref ?? ''}|$href';
        recognizer = _linkRecognizers.putIfAbsent(recKey, () {
          return TapGestureRecognizer()
            ..onTap = () {
              unawaited(
                _openHref(
                  href,
                  sourceChapterHref: sourceChapterHref,
                  linkText: run.text,
                ),
              );
            };
        });
      }
      children.add(
        TextSpan(
          text: entry.text,
          recognizer: recognizer,
          style: TextStyle(
            color: href != null ? _effectiveAnchorColors(context).brand : null,
            fontWeight:
                run.bold ? _typography.effectiveBoldFontWeight : null,
            fontVariations:
                run.bold ? _typography.effectiveBoldFontVariations : null,
            fontStyle: run.italic ? FontStyle.italic : null,
            decoration: href != null || run.underline
                ? TextDecoration.underline
                : null,
          ),
        ),
      );
    }
    return Text.rich(TextSpan(style: base, children: children));
  }

  PageController _createPageController(int initialPage) {
    _pageController?.dispose();
    final controller = PageController(initialPage: initialPage);
    controller.addListener(() {
      if (!controller.hasClients || controller.positions.length != 1) return;
      _pageScrollOffset.value = controller.page ?? initialPage.toDouble();
    });
    _pageController = controller;
    return controller;
  }

  Widget _buildPaged(EpubDocument doc, ThemeData theme) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final hMargins = _effectiveHorizontalMargins(constraints.maxWidth);
        final leftMargin = hMargins.left;
        final rightMargin = hMargins.right;
        final width = constraints.maxWidth - leftMargin - rightMargin;
        final topInset = _pagedTopInset(context);
        final bottomInset = _pagedBottomInset(context);
        final height = constraints.maxHeight - topInset - bottomInset;
        _lastPagingWidth = width;
        _lastPagingHeight = height;
        final revision = Object.hash(
          _fontSize,
          width.round(),
          height.round(),
          _keepTogether,
          _hideTranslations,
          _translationMode,
          _uiFontId,
          _customFonts.length,
          _glossaryVersion,
          _typography.hashCode,
          _translationTypography.hashCode,
          _translationOptions.sentenceInterleaveDisplay,
          _translationOptions.sentenceMergeMode,
          _translationOptions.maxTermsPerSentence,
          _translationOptions.preserveInlineFormatTags,
          _typography.hyphenation && _hyphenator != null,
          doc.chapters.length,
          identityHashCode(_scrollProgressIndex),
        );
        if (revision != _pagingRevision) {
          _pagingRevision = revision;
          _pagingEpoch++;
          _pageCache = {};
          _chapterPageCounts.clear();
          _chapterChars = {};
          _charsPerPage = 1200;
          _prefetching.clear();
          final pending = _pendingLocator;
          if (pending != null && doc.chapters.isNotEmpty) {
            final targetChapter =
                pending.chapter.clamp(0, doc.chapters.length - 1);
            _chapterIndex = targetChapter;
            final normalizedPending = pending.copyWith(chapter: targetChapter);
            final tailCut = _scrollProgressIndex?.trailingHeaderCarryoverStart(
              doc,
              _chapterIndex,
              _chapterStart,
            );
            if (tailCut != null &&
                normalizedPending.block >= tailCut &&
                _chapterIndex + 1 < doc.chapters.length) {
              _chapterIndex += 1;
              _ensureChapter(doc, theme, _chapterIndex);
              _pageIndex = 0;
            } else {
              final pages = _ensureChapter(doc, theme, _chapterIndex);
              final maxPage =
                  (pages == null || pages.isEmpty) ? 0 : pages.length - 1;
              _pageIndex =
                  _pageForLocator(normalizedPending).clamp(0, maxPage);
            }
            _pendingLocator = null;
          } else {
            final pages = _ensureChapter(doc, theme, _chapterIndex);
            final maxPage =
                (pages == null || pages.isEmpty) ? 0 : pages.length - 1;
            _pageIndex = _pageIndex.clamp(0, maxPage);
          }
          _bookIndex = _globalIndex(_chapterIndex, _pageIndex);
          _createPageController(_bookIndex.clamp(0, _totalPages - 1));
          unawaited(
            _prefetch(
              doc,
              theme,
              _chapterIndex + 1,
              delay: const Duration(milliseconds: 350),
            ),
          );
          unawaited(
            _prefetch(
              doc,
              theme,
              _chapterIndex - 1,
              delay: const Duration(milliseconds: 700),
            ),
          );
        } else {
          final pages = _ensureChapter(doc, theme, _chapterIndex);
          final maxPage =
              (pages == null || pages.isEmpty) ? 0 : pages.length - 1;
          _pageIndex = _pageIndex.clamp(0, maxPage);
        }
        _currentChapterCount = _pageCache[_chapterIndex]?.length ?? 0;
        if (_totalPages <= 0) {
          return const _LoadingIndicator();
        }
        _bookIndex = _bookIndex.clamp(0, _totalPages - 1);
        _pageController ?? _createPageController(_bookIndex);
        WidgetsBinding.instance.addPostFrameCallback((_) => _finishEntry());
        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is ScrollStartNotification) {
              _gestureActive = true;
            } else if (notification is ScrollEndNotification) {
              _gestureActive = false;
              if (_isActivelySelecting) {
                _refreshActiveDragAfterPageChange();
              } else if (_dragSelection != null) {
                _scheduleSelectionBarRefresh();
              }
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
      child: MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.noScaling,
        ),
        child: PageView.builder(
          key: ValueKey(_pagingEpoch),
          controller: _pageController,
          itemCount: _totalPages,
          onPageChanged: (index) {
            if (_suppressPageChange) return;
            _pinnedTocIndex = null;
            _settingsAnchorLocator = null;
            _readyToSave = true;
            final location = _locate(index);
            if (location == null) return;
            setState(() {
              _closeHighlightMenu(notify: false);
              _bookIndex = index;
              _chapterIndex = location.chapter;
              _pageIndex = location.page;
            });
            if (_isActivelySelecting) {
              _refreshActiveDragAfterPageChange();
            } else if (_dragSelection != null &&
                !(_pageController?.position.isScrollingNotifier.value ??
                    false)) {
              _scheduleSelectionBarRefresh();
            }
            final targetPageObj = _pageCache[location.chapter];
            final firstEntry = targetPageObj != null &&
                    location.page >= 0 &&
                    location.page < targetPageObj.length &&
                    targetPageObj[location.page].entries.isNotEmpty
                ? targetPageObj[location.page].entries.first
                : null;
            final titleChapter = firstEntry?.sourceChapterIndex ?? location.chapter;
            final titleBlock = firstEntry?.index ??
                (targetPageObj != null &&
                        location.page >= 0 &&
                        location.page < targetPageObj.length
                    ? targetPageObj[location.page].firstBlock
                    : 0);
            _chapterTitle = _resolveChapterTitle(doc, titleChapter, titleBlock);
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
              unawaited(
                _prefetch(
                  doc,
                  theme,
                  location.chapter,
                  delay: Duration.zero,
                ),
              );
              return const _LoadingIndicator();
            }
            final page = pages[location.page];
            final pageChapter = doc.chapters[location.chapter];
            return Padding(
              padding: EdgeInsets.fromLTRB(
                leftMargin,
                topInset,
                rightMargin,
                bottomInset,
              ),
              child: ClipRect(
                child: SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final entry in page.entries)
                        _pagedEntry(pageChapter, entry, theme),
                    ],
                  ),
                ),
              ),
            );
          },
          ),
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
    final recorded = _chapterPageCounts[chapter.index];
    if (recorded != null) return recorded;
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
      _sentenceTranslations.removeWhere(
        (key, _) => !_translations.containsKey(key),
      );
    }
    if (_deferredTranslations.length > 200) {
      _deferredTranslations.removeWhere(
        (key, _) => shouldEvictTranslationKey(
          key,
          currentChapter: _chapterIndex,
        ),
      );
      _deferredSentenceTranslations.removeWhere(
        (key, _) => !_deferredTranslations.containsKey(key),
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
    _chapterPageCounts[chapter] = pages.length;
    final chars = _chapterTextLength(doc.chapters[chapter]);
    if (_pageCache.length == 1 && pages.isNotEmpty && chars > 0) {
      _charsPerPage = (chars / pages.length).clamp(200, 4000).toDouble();
    }
    _recount(doc);
    return pages;
  }

  Future<void> _prefetch(
    EpubDocument doc,
    ThemeData theme,
    int chapter, {
    Duration delay = const Duration(milliseconds: 220),
  }) async {
    if (chapter < 0 || chapter >= doc.chapters.length) return;
    if (_gestureActive || _modalOpen) {
      _deferredPrefetch.add(chapter);
      return;
    }
    if (_pageCache.containsKey(chapter) || _prefetching.contains(chapter)) {
      return;
    }
    _prefetching.add(chapter);
    final revisionAtStart = _pagingRevision;
    final tokenAtStart = _jumpToken;
    await Future<void>.delayed(delay);
    if (!mounted ||
        revisionAtStart != _pagingRevision ||
        tokenAtStart != _jumpToken) {
      _prefetching.remove(chapter);
      return;
    }
    if (_gestureActive || _modalOpen) {
      _prefetching.remove(chapter);
      _deferredPrefetch.add(chapter);
      return;
    }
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

  bool _shouldTreatInlineAsLink(
    EpubInline inline, {
    String? sourceChapterHref,
  }) {
    final href = inline.href;
    if (href == null) return false;
    if (!_suppressShortLinks) return true;
    final isTocLike = sourceChapterHref != null &&
        (_tocLikeChapterByHref[sourceChapterHref] ?? false);
    return !isShortNoiseInlineLink(inline.text, isTocLike: isTocLike);
  }

  TextAlign _alignForBlock(EpubBlock block) => resolveBlockTextAlign(
        block,
        _typography.alignMode,
        headingAlignMode: _typography.headingAlignMode,
      );

  bool _shouldHyphenateBlock(EpubBlock block) {
    return _typography.hyphenation &&
        _hyphenator != null &&
        (block.type == EpubBlockType.paragraph ||
            block.type == EpubBlockType.quote ||
            block.type == EpubBlockType.listItem);
  }

  String _displayTextForBlock(
    EpubBlock block, {
    TextStyle? style,
    double? maxWidth,
  }) {
    final auto = _shouldHyphenateBlock(block)
        ? _hyphenator!.hyphenateText(block.text)
        : block.text;
    if (style == null || maxWidth == null || block.type == EpubBlockType.pre) {
      return auto;
    }
    final candidate = insertForcedWordHyphens(
      auto,
      style: style,
      maxWidth: maxWidth,
      hyphenator: _hyphenator ?? Hyphenator.shared,
    );
    return materializeVisibleHyphens(
      origText: block.text,
      candidateText: candidate,
      style: style,
      maxWidth: maxWidth,
      textAlign: _alignForBlock(block),
      textScaler: mounted
          ? MediaQuery.textScalerOf(context)
          : TextScaler.noScaling,
      firstLineIndentEm: _indentEmForBlock(block),
      inlines: block.inlines,
      boldFontWeight: _typography.effectiveBoldFontWeight,
      boldFontVariations: _typography.effectiveBoldFontVariations,
      preserveFirstLetterStyle: _preserveFirstLetterStyle,
    );
  }

  String? get _readerFontFamily => AppFontCatalog.resolveBodyFontFamily(
        _typography.fontId,
        _uiFontId,
        _customFonts,
      );

  String get _effectiveTranslationFontId =>
      _translationTypography.resolveEffectiveFontId(
        bodyFontId: _typography.fontId,
        uiFontId: _uiFontId,
      );

  bool get _preserveFirstLetterStyle =>
      _typography.firstLetterMode == FirstLetterMode.followBook;

  double _indentEmForBlock(EpubBlock block) =>
      resolveBlockIndentEm(block, _typography);

  double _paragraphSpacingForBlock(EpubBlock block) {
    if (block.type == EpubBlockType.paragraph) {
      return _typography.paragraphSpacingEm * _fontSize +
          block.marginTopEm * _fontSize;
    }
    return block.marginTopEm * _fontSize;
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
      color: block.colorValue == null
          ? null
          : adaptTextColorForBackground(
              Color(block.colorValue!),
              _themeBackground,
              _originalColor,
            ),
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

  TextStyle _translationBaseStyle(
    ThemeData theme, {
    EpubBlock? sourceBlock,
  }) {
    final base = (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
      fontSize: _translationTypography.resolveFontSize(_fontSize),
      height: _translationTypography.lineHeight,
      fontFamily: _translationTypography.resolveFontFamily(
        _readerFontFamily,
        bodyFontId: _typography.fontId,
        uiFontId: _uiFontId,
        customFonts: _customFonts,
      ),
      fontWeight: _typography.effectiveTextFontWeight,
      fontVariations: _typography.effectiveTextFontVariations,
    );
    if (!_translationTypography.inheritSourceFormat || sourceBlock == null) {
      return AppFontCatalog.applyTranslationUprightStyle(
        base,
        italicMode: _translationTypography.italicMode,
        effectiveTranslationFontId: _effectiveTranslationFontId,
        customFonts: _customFonts,
        serifUprightBold: _translationTypography.serifUprightBold,
      );
    }
    final inherited = detectWholeBlockStyle(sourceBlock);
    var styled = base.copyWith(
      fontWeight: inherited.bold ? _typography.effectiveBoldFontWeight : null,
      fontVariations:
          inherited.bold ? _typography.effectiveBoldFontVariations : null,
      decoration: inherited.underline ? TextDecoration.underline : null,
    );
    if (inherited.italic) {
      styled = AppFontCatalog.applyTranslationItalicStyle(
        styled,
        italicMode: _translationTypography.italicMode,
        effectiveTranslationFontId: _effectiveTranslationFontId,
        customFonts: _customFonts,
        preserveBoldWeight: inherited.bold,
      );
    } else {
      styled = AppFontCatalog.applyTranslationUprightStyle(
        styled,
        italicMode: _translationTypography.italicMode,
        effectiveTranslationFontId: _effectiveTranslationFontId,
        customFonts: _customFonts,
        serifUprightBold: _translationTypography.serifUprightBold,
      );
    }
    return styled;
  }

  double _translationIndentEm({EpubBlock? sourceBlock}) {
    final bodyIndent = sourceBlock != null
        ? _indentEmForBlock(sourceBlock)
        : (_typography.firstLineIndentMode == FirstLineIndentMode.custom
            ? _typography.firstLineIndentEm
            : _typography.firstLineIndentFallbackEm);
    return bodyIndent.clamp(0.0, 4.0).toDouble();
  }

  Future<void> _showTranslationTermCard(GlossaryTerm term) async {
    await _withToolbarPinned(
      () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) {
          final sheetTheme = Theme.of(sheetContext);
          final attrs = term.visibleAttributes;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          '${term.source} → ${term.target}',
                          style: sheetTheme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        onPressed: () {
                          Navigator.of(sheetContext).pop();
                          unawaited(
                            _addGlossaryEntry(term.source, term, term.target),
                          );
                        },
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('快捷编辑'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: sheetTheme.colorScheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          term.typeLabel,
                          style: sheetTheme.textTheme.labelSmall?.copyWith(
                            color: sheetTheme.colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                      Text(
                        '作用域：${term.scopeLabel}${term.caseSensitive ? ' · 区分大小写' : ''}',
                        style: sheetTheme.textTheme.bodySmall?.copyWith(
                          color: sheetTheme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  if (attrs.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final attr in attrs)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: sheetTheme
                                  .colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '${attributeLabelFor(attr.key)}：${attr.value}',
                              style: sheetTheme.textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ],
                  if (term.note.trim().isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      term.note.trim(),
                      style: sheetTheme.textTheme.bodyMedium,
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  List<ChapterPage> _paginateChapter(
    EpubChapter chapter,
    ThemeData theme,
    double width,
    double height,
  ) {
    final translations = <int, String>{};
    final cellTranslations = <int, Map<int, String>>{};
    final sentenceTranslations = <int, List<String>>{};
    if (!_hideTranslations) {
      for (final entry in _translations.entries) {
        final locator = EpubLocator.parse(entry.key);
        if (locator != null && locator.chapter == chapter.index) {
          translations[locator.paragraph] = entry.value;
          final sents = _sentenceTranslations[entry.key];
          if (sents != null && sents.isNotEmpty) {
            sentenceTranslations[locator.paragraph] = sents;
          }
          continue;
        }
        final cellLoc = parseTableCellTranslationKey(entry.key);
        if (cellLoc != null && cellLoc.chapter == chapter.index) {
          (cellTranslations[cellLoc.paragraph] ??=
              <int, String>{})[cellLoc.cellIndex] = entry.value;
        }
      }
    }
    final doc = _doc;
    final progressIdx = _scrollProgressIndex;
    final tailCut = (doc != null && progressIdx != null)
        ? progressIdx.trailingHeaderCarryoverStart(
            doc,
            chapter.index,
            _chapterStart,
          )
        : null;
    final effectiveBlocks =
        tailCut != null ? chapter.blocks.sublist(0, tailCut) : chapter.blocks;
    final prevTailCut = (doc != null && progressIdx != null && chapter.index > 0)
        ? progressIdx.trailingHeaderCarryoverStart(
            doc,
            chapter.index - 1,
            _chapterStart,
          )
        : null;
    final prevChapter =
        (prevTailCut != null && doc != null) ? doc.chapters[chapter.index - 1] : null;
    final leadingCarryoverBlocks = (prevTailCut != null && prevChapter != null)
        ? [
            for (var i = prevTailCut; i < prevChapter.blocks.length; i++)
              PagedCarryoverBlock(
                sourceChapterIndex: chapter.index - 1,
                blockIndex: i,
                block: prevChapter.blocks[i],
              ),
          ]
        : const <PagedCarryoverBlock>[];
    final carryoverTranslations = <int, String>{};
    if (!_hideTranslations && leadingCarryoverBlocks.isNotEmpty) {
      for (final carry in leadingCarryoverBlocks) {
        final key = 'canvas:${carry.sourceChapterIndex}:${carry.blockIndex}';
        final tr = _translations[key];
        if (tr != null && tr.trim().isNotEmpty) {
          carryoverTranslations[carry.blockIndex] = tr;
        }
      }
    }
    final translationStyle = _translationBaseStyle(theme);
    final pageBreakBlocks = _scrollProgressIndex
            ?.localPageBreakBlocksForChapter(chapter.index, _chapterStart) ??
        const <int>{};
    return _paginator.paginate(
      blocks: effectiveBlocks,
      translations: translations,
      tableCellTranslations: cellTranslations,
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
      pageBreakBeforeBlocks: pageBreakBlocks,
      preserveFirstLetterStyle: _preserveFirstLetterStyle,
      translationHorizontalOverhead:
          _translationTypography.pagedHorizontalOverhead,
      translationVerticalOverhead:
          _translationTypography.pagedVerticalOverhead,
      translationIndentEm: _translationIndentEm(),
      translationStyleForBlock: (b, _) =>
          _translationBaseStyle(theme, sourceBlock: b),
      leadingCarryoverBlocks: leadingCarryoverBlocks,
      interleaveSentences: _translationOptions.sentenceInterleaveDisplay,
      sentenceMergeMode: _translationOptions.sentenceMergeMode,
      sentenceTranslations: sentenceTranslations,
      carryoverTranslations: carryoverTranslations,
      activeTerms: _bookGlossaryTerms,
      maxTermsPerChunk: SentenceSplitter.effectiveSafeTermLimit(
        _translationOptions.maxTermsPerSentence,
      ),
      preserveInlineFormatTags: _translationOptions.preserveInlineFormatTags,
      textScaler: TextScaler.noScaling,
    );
  }

  bool _pageContainsTargetTranslation(
    ChapterPage page, {
    required int chapterIndex,
    required int targetChapter,
    required int targetBlock,
    int? cellIndex,
  }) {
    for (final entry in page.entries) {
      final entryChapter = entry.sourceChapterIndex ?? chapterIndex;
      if (entryChapter != targetChapter || entry.index != targetBlock) continue;
      if (cellIndex != null) {
        if (!entry.translation &&
            entry.cellTranslations?.containsKey(cellIndex) == true) {
          return true;
        }
      } else if (entry.translation) {
        return true;
      }
    }
    return false;
  }

  int? _pageIndexForTargetBlock(
    List<ChapterPage> pages, {
    required int chapterIndex,
    required int targetChapter,
    required int targetBlock,
    int? cellIndex,
  }) {
    for (var i = 0; i < pages.length; i++) {
      if (_pageContainsTargetTranslation(
        pages[i],
        chapterIndex: chapterIndex,
        targetChapter: targetChapter,
        targetBlock: targetBlock,
        cellIndex: cellIndex,
      )) {
        return i;
      }
    }
    for (var i = 0; i < pages.length; i++) {
      if (pages[i].entries.any(
            (e) =>
                (e.sourceChapterIndex ?? chapterIndex) == targetChapter &&
                e.index == targetBlock,
          )) {
        return i;
      }
    }
    return null;
  }

  Future<void> _repaginateCurrentChapter(
    EpubDocument doc,
    ThemeData theme, {
    ReadingLocator? focusLocator,
    int? focusCellIndex,
  }) async {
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
    _chapterPageCounts[chapter] = pages.length;
    _recount(doc);
    var local = anchor.chapter == chapter
        ? pageIndexForLocator(pages, anchor).clamp(0, pages.length - 1)
        : _pageIndex.clamp(0, pages.length - 1);
    if (focusLocator != null && pages.isNotEmpty) {
      final hasTranslationOnLocal = _pageContainsTargetTranslation(
        pages[local],
        chapterIndex: chapter,
        targetChapter: focusLocator.chapter,
        targetBlock: focusLocator.block,
        cellIndex: focusCellIndex,
      );
      if (!hasTranslationOnLocal) {
        final focusPage = _pageIndexForTargetBlock(
          pages,
          chapterIndex: chapter,
          targetChapter: focusLocator.chapter,
          targetBlock: focusLocator.block,
          cellIndex: focusCellIndex,
        );
        if (focusPage != null) {
          local = focusPage.clamp(0, pages.length - 1);
        }
      }
    }
    final target = _globalIndex(chapter, local);
    final samePage = local == _pageIndex;
    if (!samePage) {
      _createPageController(target);
      _pagingEpoch++;
    }
    setState(() {
      _bookIndex = target;
      _pageIndex = local;
      _currentChapterCount = pages.length;
    });
    _scheduleSelectionBarRefresh();
  }

  double _scrollImageMaxHeight(BuildContext context) {
    final screenH = MediaQuery.sizeOf(context).height;
    return (screenH * 0.85).clamp(320.0, 960.0);
  }

  void _handleImageTap(EpubBlock block, Uint8List bytes) {
    if (_dragSelection != null || _lookupHighlightSelection != null) {
      _clearHighlights();
      return;
    }
    if (_activeLookupSnapshot != null) {
      _closeLookupPopup();
      return;
    }
    _cancelPendingParagraphTap();
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 150),
        pageBuilder: (context, animation, secondaryAnimation) =>
            ImagePreviewPage(
          bytes: bytes,
          imageWidth: block.imageWidth,
          imageHeight: block.imageHeight,
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  Widget _imageView(
    EpubBlock block, {
    required double maxWidth,
    required double maxHeight,
  }) {
    final alignment = block.centered ? Alignment.center : Alignment.centerLeft;
    final bytes = block.image ?? _imageSource?.read(block.imageHref);
    if (bytes == null) return const SizedBox.shrink();
    final size = computeReaderImageSize(
      intrinsicWidth: block.imageWidth,
      intrinsicHeight: block.imageHeight,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    if (size.width <= 0 || size.height <= 0) {
      return const SizedBox.shrink();
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cacheWidth = (size.width * dpr).round().clamp(64, 2400);
    final imageWidget = Image.memory(
      bytes,
      fit: BoxFit.contain,
      cacheWidth: cacheWidth,
      errorBuilder: (context, error, stack) => const SizedBox.shrink(),
    );
    return Align(
      alignment: alignment,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _handleImageTap(block, bytes),
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: imageWidget,
        ),
      ),
    );
  }

  Widget _buildTranslationContainer({
    required ThemeData theme,
    required String text,
    required String translationKey,
    EpubBlock? sourceBlock,
    int? sourceSliceStart,
    int? sourceSliceEnd,
    required EdgeInsetsGeometry margin,
    required EdgeInsetsGeometry padding,
    required VoidCallback onRetranslate,
    bool compact = false,
    String? sentenceBusyKey,
    bool isStreaming = false,
    ({int done, int total})? streamProgress,
  }) {
    final sentenceBusy = sentenceBusyKey != null &&
        _retranslateSentenceBusy.contains(sentenceBusyKey);
    final colors =
        theme.extension<AnchorColors>() ?? _effectiveAnchorColors(context);
    final baseStyle = _translationBaseStyle(theme);
    final resolvedStyle = buildTranslationTextStyle(
      style: _translationBlockStyle,
      baseStyle: baseStyle,
      colors: colors,
    );
    final isNonFirstSentence =
        sourceSliceStart != null && sourceSliceStart > 0;
    final indentEm = (compact || isNonFirstSentence)
        ? 0.0
        : _translationIndentEm(sourceBlock: sourceBlock);
    final effectiveSourceText = sourceBlock == null
        ? ''
        : (sourceSliceStart != null && sourceSliceEnd != null)
            ? sourceBlock.text.substring(
                sourceSliceStart.clamp(0, sourceBlock.text.length),
                sourceSliceEnd.clamp(
                  sourceSliceStart.clamp(0, sourceBlock.text.length),
                  sourceBlock.text.length,
                ),
              )
            : sourceBlock.text;
    final displayText = _postReplaceBundle.isEmpty
        ? text
        : applyPostReplaceRules(
            translated: text,
            sourceText: effectiveSourceText,
            bundle: _postReplaceBundle,
          );
    final layout = _translationRenderCache.resolveRichLayout(
      blockKey: translationKey,
      rawTranslationText: displayText,
      sourceBlock: sourceBlock,
      activeTerms: _bookGlossaryTerms,
      glossaryVersion: _glossaryVersion,
      inheritSourceFormat: _translationTypography.inheritSourceFormat,
      highlightTerms:
          _translationTypography.glossaryHighlightStyle !=
              GlossaryHighlightStyle.off,
      sourceSliceStart: sourceSliceStart,
      sourceSliceEnd: sourceSliceEnd,
    );
    final showDebugButton = _advancedMode &&
        _translationDebugButton &&
        widget.translationService.debugLog.hasRecordsForBlock(translationKey);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TranslationText(
          text: layout.plainText,
          style: resolvedStyle,
          indentEm: indentEm,
          segments: layout.segments,
          highlightStyle: _translationTypography.glossaryHighlightStyle,
          brandColor: colors.brand,
          isDark: colors.isDark,
          boldFontWeight: _typography.effectiveBoldFontWeight,
          boldFontVariations: _typography.effectiveBoldFontVariations,
          italicMode: _translationTypography.italicMode,
          effectiveTranslationFontId: _effectiveTranslationFontId,
          customFonts: _customFonts,
          onTap: () {
            if (_activeLookupSnapshot != null) {
              _closeLookupPopup();
              return;
            }
            if (_hasVisibleBodySelection) {
              _clearHighlights();
              return;
            }
            if (_dragSelection != null) {
              _clearHighlights();
            }
            if (_retranslateBusy.contains(translationKey) ||
                sentenceBusy ||
                _busy.contains(translationKey) ||
                _autoInFlight.contains(translationKey)) {
              return;
            }
            onRetranslate();
          },
          onTermTap: (term) => unawaited(_showTranslationTermCard(term)),
        ),
        if (isStreaming && streamProgress != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '翻译中 ${streamProgress.done}/${streamProgress.total}…',
              style: resolvedStyle.copyWith(
                fontSize: (resolvedStyle.fontSize ?? 14) * 0.82,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (_retranslateBusy.contains(translationKey) || sentenceBusy)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: LinearProgressIndicator(minHeight: 2),
          ),
      ],
    );
    return Container(
      width: double.infinity,
      margin: margin,
      padding: padding,
      decoration: buildTranslationBlockDecoration(
        style: _translationBlockStyle,
        theme: theme,
        colors: colors,
        compact: compact,
      ),
      child: showDebugButton
          ? Stack(
              children: [
                content,
                Positioned(
                  right: 0,
                  top: 0,
                  child: Tooltip(
                    message: '查看本块翻译调试记录',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => TranslationDebugLogPage(
                            debugLog: widget.translationService.debugLog,
                            initialBlockKey: translationKey,
                            onOpenPromptTemplate: () =>
                                unawaited(_openPromptTemplateEditorFromReader()),
                          ),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(2),
                        child: Icon(
                          Icons.bug_report_outlined,
                          size: 14,
                          color: theme.colorScheme.onSurfaceVariant
                              .withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : content,
    );
  }

  Widget _cellTranslationBox({
    required ThemeData theme,
    required String translation,
    required String translationKey,
    EpubBlock? sourceBlock,
    required VoidCallback onRetranslate,
    double topMargin = 6.0,
    bool isStreaming = false,
    ({int done, int total})? streamProgress,
  }) {
    return _buildTranslationContainer(
      theme: theme,
      text: translation,
      translationKey: translationKey,
      sourceBlock: sourceBlock,
      margin: EdgeInsets.only(top: topMargin),
      padding: _translationTypography.boxPadding(compact: true),
      onRetranslate: onRetranslate,
      compact: true,
      isStreaming: isStreaming,
      streamProgress: streamProgress,
    );
  }

  Widget _pagedEntry(EpubChapter chapter, PagedEntry entry, ThemeData theme) {
    final entryChapter = (entry.sourceChapterIndex != null &&
            _doc != null &&
            entry.sourceChapterIndex! >= 0 &&
            entry.sourceChapterIndex! < _doc!.chapters.length)
        ? _doc!.chapters[entry.sourceChapterIndex!]
        : chapter;
    if (entry.translation) {
      if (_hideTranslations) return const SizedBox.shrink();
      final tKey = 'canvas:${entryChapter.index}:${entry.index}';
      final isStreaming = _streamingKeys.contains(tKey);
      final liveText = (entry.sentenceIndex == null && isStreaming)
          ? (_translations[tKey] ?? entry.text)
          : entry.text;
      return _buildTranslationContainer(
        theme: theme,
        text: liveText,
        translationKey: tKey,
        sourceBlock: entry.block,
        sourceSliceStart: entry.sourceSliceStart,
        sourceSliceEnd: entry.sourceSliceEnd,
        margin: _translationTypography.pagedMargin,
        padding: _translationTypography.boxPadding(),
        sentenceBusyKey: entry.sentenceIndex == null
            ? null
            : '$tKey#${entry.sentenceIndex}',
        isStreaming: isStreaming,
        streamProgress: _streamingProgress[tKey],
        onRetranslate: () => unawaited(
          _translationOptions.sentenceInterleaveDisplay &&
                  _translationOptions.retranslateSingleSentence &&
                  entry.sentenceIndex != null
              ? _retranslateSentence(
                  EpubLocator(chapter: entryChapter.index, paragraph: entry.index),
                  entry.block.text,
                  entry.sentenceIndex!,
                )
              : _retranslate(
                  EpubLocator(chapter: entryChapter.index, paragraph: entry.index),
                  entry.block.text,
                ),
        ),
      );
    }
    final full = entry.cellRanges == null &&
        entry.text.trim() == entry.block.text.trim();
    final isSentenceSlice = entry.sentenceIndex != null;
    return Padding(
      padding: EdgeInsets.only(top: entry.spacingBefore),
      child: _blockView(
        entryChapter,
        entry.block,
        entry.index,
        theme,
        overrideText: (isSentenceSlice || !full) ? entry.text : null,
        showTranslation: false,
        showBusy: true,
        firstFragment: entry.startsParagraph,
        sliceStart: entry.startOffset,
        paged: true,
        firstLineIndentEm: _indentEmForBlock(entry.block),
        cellRanges: entry.cellRanges,
        pagedCellTranslations: entry.cellTranslations,
        trailingHyphen: entry.trailingHyphen,
        cellTrailingHyphens: entry.cellTrailingHyphens,
        standaloneSlice: isSentenceSlice,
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
    this.indentEm = 0.0,
    this.segments = const <TranslationRenderSegment>[],
    this.highlightStyle = GlossaryHighlightStyle.off,
    this.brandColor = const Color(0xFF4F6D7A),
    this.isDark = false,
    this.boldFontWeight = FontWeight.bold,
    this.boldFontVariations,
    this.italicMode = TranslationItalicMode.normal,
    this.effectiveTranslationFontId = AppFontCatalog.systemId,
    this.customFonts = const <CustomFontEntry>[],
    this.onTermTap,
  });

  final String text;
  final TextStyle style;
  final double indentEm;
  final List<TranslationRenderSegment> segments;
  final GlossaryHighlightStyle highlightStyle;
  final Color brandColor;
  final bool isDark;
  final FontWeight boldFontWeight;
  final List<FontVariation>? boldFontVariations;
  final TranslationItalicMode italicMode;
  final String effectiveTranslationFontId;
  final List<CustomFontEntry> customFonts;
  final VoidCallback onTap;
  final ValueChanged<GlossaryTerm>? onTermTap;

  @override
  State<_TranslationText> createState() => _TranslationTextState();
}

class _TranslationTextState extends State<_TranslationText> {
  final Map<int, TapGestureRecognizer> _recognizers =
      <int, TapGestureRecognizer>{};

  @override
  void initState() {
    super.initState();
    _syncRecognizers();
  }

  @override
  void didUpdateWidget(_TranslationText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        (!identical(oldWidget.segments, widget.segments) &&
            !listEquals(oldWidget.segments, widget.segments)) ||
        oldWidget.highlightStyle != widget.highlightStyle ||
        (oldWidget.onTermTap == null) != (widget.onTermTap == null)) {
      _syncRecognizers();
    }
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers.values) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  void _syncRecognizers() {
    _disposeRecognizers();
    if (widget.onTermTap == null ||
        widget.highlightStyle == GlossaryHighlightStyle.off) {
      return;
    }
    for (var i = 0; i < widget.segments.length; i++) {
      final term = widget.segments[i].term;
      if (term == null) continue;
      _recognizers[i] = TapGestureRecognizer()
        ..onTap = () => widget.onTermTap?.call(term);
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fontSize = widget.style.fontSize ?? 14.0;
    final indentSpan = buildFirstLineIndentSpan(widget.indentEm, fontSize);
    final indentOffset = indentSpan != null ? 1 : 0;
    final hasRichSegments = widget.segments.any(
      (s) =>
          !s.flags.isEmpty ||
          (s.term != null &&
              widget.highlightStyle != GlossaryHighlightStyle.off),
    );
    final tintRanges = <({int start, int end})>[];

    Widget child;
    if (!hasRichSegments && indentSpan == null) {
      child = Text(widget.text, style: widget.style);
    } else if (!hasRichSegments) {
      child = Text.rich(
        TextSpan(
          style: widget.style,
          children: [indentSpan!, TextSpan(text: widget.text)],
        ),
      );
    } else {
      final spans = <InlineSpan>[?indentSpan];
      for (var i = 0; i < widget.segments.length; i++) {
        final seg = widget.segments[i];
        if (seg.start >= seg.end || seg.end > widget.text.length) continue;
        final segText = widget.text.substring(seg.start, seg.end);
        var segStyle = widget.style;
        if (!seg.flags.isEmpty) {
          segStyle = segStyle.copyWith(
            fontWeight: seg.flags.bold ? widget.boldFontWeight : null,
            fontVariations: seg.flags.bold ? widget.boldFontVariations : null,
            decoration: seg.flags.underline ? TextDecoration.underline : null,
          );
          if (seg.flags.italic) {
            segStyle = AppFontCatalog.applyTranslationItalicStyle(
              segStyle,
              italicMode: widget.italicMode,
              effectiveTranslationFontId: widget.effectiveTranslationFontId,
              customFonts: widget.customFonts,
              preserveBoldWeight: seg.flags.bold,
            );
          }
        }
        final hasTermHighlight = seg.term != null &&
            widget.highlightStyle != GlossaryHighlightStyle.off;
        if (hasTermHighlight) {
          if (widget.highlightStyle == GlossaryHighlightStyle.tint) {
            tintRanges.add((
              start: seg.start + indentOffset,
              end: seg.end + indentOffset,
            ));
          }
          segStyle = buildGlossaryHighlightTextStyle(
            highlightStyle: widget.highlightStyle,
            baseStyle: segStyle,
            brandColor: widget.brandColor,
            isDark: widget.isDark,
          );
        }
        final recognizer = hasTermHighlight ? _recognizers[i] : null;
        spans.add(
          TextSpan(
            text: segText,
            style: segStyle,
            recognizer: recognizer,
          ),
        );
      }
      child = Text.rich(TextSpan(style: widget.style, children: spans));
      if (tintRanges.isNotEmpty) {
        child = _TranslationTermTintLayer(
          ranges: tintRanges,
          color: widget.brandColor.withValues(
            alpha: widget.isDark ? 0.22 : 0.14,
          ),
          fontSize: fontSize,
          child: child,
        );
      }
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: () {
        if (widget.text.trim().isEmpty) return;
        unawaited(Clipboard.setData(ClipboardData(text: widget.text)));
        HapticFeedback.selectionClick();
        showAppToast(context, '译文已复制');
      },
      child: child,
    );
  }
}

class _TranslationTermTintLayer extends SingleChildRenderObjectWidget {
  const _TranslationTermTintLayer({
    required this.ranges,
    required this.color,
    required this.fontSize,
    required super.child,
  });

  final List<({int start, int end})> ranges;
  final Color color;
  final double fontSize;

  @override
  _RenderTranslationTermTintLayer createRenderObject(BuildContext context) {
    return _RenderTranslationTermTintLayer(ranges, color, fontSize);
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderTranslationTermTintLayer renderObject,
  ) {
    renderObject
      ..ranges = ranges
      ..color = color
      ..fontSize = fontSize;
  }
}

class _RenderTranslationTermTintLayer extends RenderProxyBox {
  _RenderTranslationTermTintLayer(
    this._ranges,
    this._color,
    this._fontSize,
  );

  List<({int start, int end})> _ranges;
  set ranges(List<({int start, int end})> value) {
    if (listEquals(_ranges, value)) return;
    _ranges = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (_color == value) return;
    _color = value;
    markNeedsPaint();
  }

  double _fontSize;
  set fontSize(double value) {
    if (_fontSize == value) return;
    _fontSize = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_ranges.isNotEmpty && child != null) {
      final paragraph = SelectableRegionRegistry.findRenderParagraph(child);
      if (paragraph != null && paragraph.hasSize) {
        final transform = paragraph.getTransformTo(this);
        final paint = Paint()..color = _color;
        final maxH = _fontSize * 1.10;
        for (final range in _ranges) {
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(baseOffset: range.start, extentOffset: range.end),
            boxHeightStyle: ui.BoxHeightStyle.tight,
          );
          for (final box in boxes) {
            final rawRect = MatrixUtils.transformRect(
              transform,
              box.toRect(),
            );
            final centerY = (rawRect.top + rawRect.bottom) * 0.5;
            final shrunkH = rawRect.height > _fontSize * 1.05
                ? math.max(1.0, rawRect.height - 2.0)
                : rawRect.height;
            final clampedH = math.min(shrunkH, maxH);
            final snappedRect = Rect.fromLTRB(
              rawRect.left,
              centerY - clampedH * 0.5,
              rawRect.right,
              centerY + clampedH * 0.5,
            );
            context.canvas.drawRRect(
              RRect.fromRectAndRadius(
                snappedRect.shift(offset),
                const Radius.circular(3.0),
              ),
              paint,
            );
          }
        }
      }
    }
    super.paint(context, offset);
  }
}


class _DictLine {
  const _DictLine(this.depth, this.text, this.number);

  final int depth;
  final String text;
  final int? number;
}

List<_DictLine> _parseDictText(String raw) {
  // ECDICT 只有几种换行：\n\n、\n\r/\r\n、以及 \n + 若干空格。
  // - 空行（\n\n / \n\r）视为新条目；
  // - 换行后跟空格/制表符视为自动换行，交给排版，合并回上一条。
  final source = DictionaryService.normalizeDictionaryText(raw)
      .replaceAll('\t', '');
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
    super.key,
    required this.initial,
    required this.tapPosition,
    this.safePadding,
    this.pinnedOffset,
    this.onPositionChanged,
    required this.config,
    required this.tokenRules,
    required this.fontSize,
    required this.onToggleFavorite,
    required this.onEditNote,
    required this.onEditNoteForText,
    required this.onTranslateWord,
    required this.onAddGlossary,
    required this.initialSize,
    required this.onSizeChanged,
    required this.onLookup,
  });

  final _LookupSnapshot initial;
  final Offset tapPosition;
  final EdgeInsets? safePadding;
  final Offset? pinnedOffset;
  final ValueChanged<Offset>? onPositionChanged;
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
  final Future<String> Function(String text) onEditNoteForText;
  final Future<String> Function(String word) onTranslateWord;
  final Future<_LookupSnapshot?> Function(
    String word,
    GlossaryTerm? existing,
    String? fallbackTarget,
  ) onAddGlossary;
  final Size initialSize;
  final ValueChanged<Size> onSizeChanged;
  final Future<_LookupSnapshot?> Function(
    String word, {
    bool allowFallbackTranslate,
  }) onLookup;

  @override
  State<_WordPopup> createState() => _WordPopupState();
}

class _WordPopupState extends State<_WordPopup> {
  late _LookupSnapshot _current = widget.initial;
  late bool _saved = _current.favorite;
  late String _note = _current.note;
  final List<_LookupSnapshot> _history = <_LookupSnapshot>[];
  late Offset? _offset = widget.pinnedOffset;
  Offset _dragStart = Offset.zero;
  Offset _offsetAtDragStart = Offset.zero;
  late Size _size = widget.initialSize;
  final Map<String, bool> _expanded = <String, bool>{};
  String _translation = '';
  bool _translating = false;
  final Map<String, TapGestureRecognizer> _wordRecognizers = {};
  final ScrollController _listScroll = ScrollController();
  final GlobalKey _popupBodyStackKey = GlobalKey();
  final SelectableRegionRegistry _popupRegistry = SelectableRegionRegistry();
  final ValueNotifier<double> _popupScrollShiftY = ValueNotifier<double>(0.0);
  ReaderSelectionEndpoint? _popupAnchor;
  ReaderSelectionEndpoint? _popupRawFocus;
  ReaderTextSelection? _popupSelection;
  List<SelectableBlockRef> _popupBlocksSnapshot = const <SelectableBlockRef>[];
  List<Rect> _popupBarRects = const <Rect>[];
  Rect? _popupStartHandleRect;
  Rect? _popupEndHandleRect;
  Rect? _popupLastStartHandleRect;
  Rect? _popupLastEndHandleRect;
  bool _popupDraggingHandle = false;
  bool? _popupDraggingSlotIsStart;
  ReaderSelectionEndpoint? _popupHandleFixedAnchor;
  bool _popupBarVisible = false;
  bool _popupBarRefreshScheduled = false;
  Offset? _lastPopupDragGlobal;
  Timer? _popupEdgeScrollTimer;

  bool get _isPopupActivelySelecting =>
      _popupAnchor != null ||
      (_popupDraggingHandle && _popupHandleFixedAnchor != null);

  List<SelectableBlockRef> _effectivePopupBlocks() {
    final live = _popupRegistry.orderedBlocks;
    if (_popupBlocksSnapshot.isEmpty) return live;
    final byId = <String, SelectableBlockRef>{
      for (final b in _popupBlocksSnapshot) b.id: b,
    };
    for (final b in live) {
      byId[b.id] = b;
    }
    final merged = byId.values.toList()
      ..sort((a, b) {
        final cmp = a.order.compareTo(b.order);
        if (cmp != 0) return cmp;
        return a.sliceStart.compareTo(b.sliceStart);
      });
    return merged;
  }

  @override
  void didUpdateWidget(covariant _WordPopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initial != widget.initial) {
      _stopPopupEdgeScrollTimer();
      _history.clear();
      _current = widget.initial;
      _saved = _current.favorite;
      _note = _current.note;
      _offset = widget.pinnedOffset;
      _clearPopupSelection(notify: false);
      _prepareForSnapshot();
      _scrollToTop();
    } else if (widget.pinnedOffset != null &&
        oldWidget.pinnedOffset != widget.pinnedOffset) {
      _offset = widget.pinnedOffset;
    }
  }

  @override
  void dispose() {
    _stopPopupEdgeScrollTimer();
    for (final recognizer in _wordRecognizers.values) {
      recognizer.dispose();
    }
    _popupScrollShiftY.dispose();
    _popupRegistry.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  TapGestureRecognizer _recognizerFor(String word) {
    return _wordRecognizers.putIfAbsent(word, () {
      return TapGestureRecognizer()
        ..onTap = () {
          if (_popupSelection != null) {
            _clearPopupSelection();
            return;
          }
          _drillWord(word);
        };
    });
  }

  Rect? _popupVisibleClipRect() {
    final box =
        _popupBodyStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) {
      return null;
    }
    return Offset.zero & box.size;
  }

  Rect? _popupGlobalClipRect() {
    final box =
        _popupBodyStackKey.currentContext?.findRenderObject() as RenderBox?;
    final local = _popupVisibleClipRect();
    if (box == null || local == null || !box.attached) return null;
    return Rect.fromPoints(
      box.localToGlobal(local.topLeft),
      box.localToGlobal(local.bottomRight),
    );
  }

  List<Rect> _computePopupBarRects(ReaderTextSelection selection) {
    return _popupRegistry.computeSelectionOverlayRects(
      selection,
      _popupBodyStackKey.currentContext,
      clipRect: _popupVisibleClipRect(),
    );
  }

  void _syncPopupSelectionVisuals(ReaderTextSelection? selection) {
    _popupScrollShiftY.value = 0.0;
    if (selection == null) {
      _popupBarRects = const <Rect>[];
      _popupStartHandleRect = null;
      _popupEndHandleRect = null;
      _popupLastStartHandleRect = null;
      _popupLastEndHandleRect = null;
      return;
    }
    _popupBarRects = _computePopupBarRects(selection);
    final handles = _popupRegistry.computeSelectionHandleAnchorRects(
      selection,
      _popupBodyStackKey.currentContext,
      clipRect: _popupVisibleClipRect(),
    );
    _popupStartHandleRect = handles.startRect;
    _popupEndHandleRect = handles.endRect;
    if (handles.startRect != null) _popupLastStartHandleRect = handles.startRect;
    if (handles.endRect != null) _popupLastEndHandleRect = handles.endRect;
  }

  void _schedulePopupBarRefresh() {
    if (_popupBarRefreshScheduled || _popupSelection == null) {
      return;
    }
    _popupBarRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _popupBarRefreshScheduled = false;
      final selection = _popupSelection;
      if (!mounted || selection == null) return;
      setState(() {
        _syncPopupSelectionVisuals(selection);
      });
    });
  }

  void _stopPopupEdgeScrollTimer() {
    _popupEdgeScrollTimer?.cancel();
    _popupEdgeScrollTimer = null;
  }

  void _clearPopupSelection({bool notify = true}) {
    _stopPopupEdgeScrollTimer();
    if (_popupAnchor == null &&
        _popupSelection == null &&
        _popupBarRects.isEmpty &&
        _popupStartHandleRect == null &&
        _popupEndHandleRect == null &&
        !_popupBarVisible) {
      return;
    }
    void reset() {
      _popupAnchor = null;
      _popupRawFocus = null;
      _popupDraggingHandle = false;
      _popupDraggingSlotIsStart = null;
      _popupHandleFixedAnchor = null;
      _popupSelection = null;
      _popupBlocksSnapshot = const <SelectableBlockRef>[];
      _popupBarRects = const <Rect>[];
      _popupStartHandleRect = null;
      _popupEndHandleRect = null;
      _popupLastStartHandleRect = null;
      _popupLastEndHandleRect = null;
      _popupScrollShiftY.value = 0.0;
      _popupBarVisible = false;
      _lastPopupDragGlobal = null;
    }

    if (notify && mounted) {
      setState(reset);
    } else {
      reset();
    }
    _popupRegistry.setHighlight(null);
  }

  void _updatePopupActiveFocus(Offset globalPosition, {bool force = false}) {
    final anchor = _popupDraggingHandle ? _popupHandleFixedAnchor : _popupAnchor;
    if (anchor == null) return;
    final endpoint = _popupRegistry.hitEndpointAt(
      globalPosition,
      widget.tokenRules,
      allowNearest: true,
      globalClipRect: _popupGlobalClipRect(),
    );
    if (endpoint == null) return;
    if (!force && endpoint == _popupRawFocus) return;
    _popupRawFocus = endpoint;

    final blocks = _effectivePopupBlocks();
    final rawSelection = ReaderTextSelection(anchor: anchor, focus: endpoint);
    final adjusted = applySelectionPunctuationRule(
      rawSelection,
      blocks,
    );
    if (!force && adjusted == _popupSelection) return;
    setState(() {
      _popupBlocksSnapshot = blocks;
      _popupSelection = adjusted;
      _syncPopupSelectionVisuals(adjusted);
    });
    _popupRegistry.setHighlight(adjusted);
  }

  void _updatePopupEdgeScroll(Offset globalPosition) {
    _lastPopupDragGlobal = globalPosition;
    if (!_isPopupActivelySelecting || !_listScroll.hasClients) {
      _stopPopupEdgeScrollTimer();
      return;
    }
    final clip = _popupGlobalClipRect();
    if (clip == null) return;
    const zone = 32.0;
    if (globalPosition.dy >= clip.top + zone &&
        globalPosition.dy <= clip.bottom - zone) {
      _stopPopupEdgeScrollTimer();
      return;
    }
    _popupEdgeScrollTimer ??= Timer.periodic(
      const Duration(milliseconds: 28),
      (_) {
        if (!mounted ||
            !_isPopupActivelySelecting ||
            !_listScroll.hasClients ||
            _lastPopupDragGlobal == null) {
          _stopPopupEdgeScrollTimer();
          return;
        }
        final c = _popupGlobalClipRect();
        final dragPos = _lastPopupDragGlobal!;
        if (c == null) return;
        double step = 0.0;
        if (dragPos.dy < c.top + zone) {
          final r = ((c.top + zone - dragPos.dy) / zone).clamp(0.15, 1.0);
          step = -(5.0 + 9.0 * r);
        } else if (dragPos.dy > c.bottom - zone) {
          final r = ((dragPos.dy - (c.bottom - zone)) / zone).clamp(0.15, 1.0);
          step = 5.0 + 9.0 * r;
        }
        if (step == 0.0) {
          _stopPopupEdgeScrollTimer();
          return;
        }
        final pos = _listScroll.position;
        final nextOffset = (pos.pixels + step).clamp(
          pos.minScrollExtent,
          pos.maxScrollExtent,
        );
        if ((nextOffset - pos.pixels).abs() < 0.2) return;
        _listScroll.jumpTo(nextOffset);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !_isPopupActivelySelecting ||
              _lastPopupDragGlobal == null) {
            return;
          }
          _updatePopupActiveFocus(_lastPopupDragGlobal!, force: true);
        });
      },
    );
  }

  void _onPopupLongPressStart(LongPressStartDetails details) {
    final endpoint = _popupRegistry.hitEndpointAt(
      details.globalPosition,
      widget.tokenRules,
      allowNearest: false,
      globalClipRect: _popupGlobalClipRect(),
    );
    if (endpoint == null) {
      _popupAnchor = null;
      _popupRawFocus = null;
      return;
    }
    final blocks = _effectivePopupBlocks();
    final rawSelection = ReaderTextSelection(anchor: endpoint, focus: endpoint);
    final selection = applySelectionPunctuationRule(
      rawSelection,
      blocks,
    );
    HapticFeedback.selectionClick();
    setState(() {
      _popupDraggingHandle = false;
      _popupDraggingSlotIsStart = null;
      _popupHandleFixedAnchor = null;
      _popupAnchor = endpoint;
      _popupRawFocus = endpoint;
      _popupBlocksSnapshot = blocks;
      _popupSelection = selection;
      _syncPopupSelectionVisuals(selection);
      _popupBarVisible = false;
      _lastPopupDragGlobal = details.globalPosition;
    });
    _popupRegistry.setHighlight(selection);
  }

  void _onPopupLongPressMoveUpdate(LongPressMoveUpdateDetails details) {
    if (_popupAnchor == null) return;
    _updatePopupActiveFocus(details.globalPosition);
    _updatePopupEdgeScroll(details.globalPosition);
  }

  void _onPopupLongPressEnd(LongPressEndDetails details) {
    _stopPopupEdgeScrollTimer();
    if (_popupAnchor == null) return;
    _popupAnchor = null;
    _popupRawFocus = null;
    _lastPopupDragGlobal = null;
    if (_popupSelection == null) {
      _clearPopupSelection();
      return;
    }
    setState(() {
      _syncPopupSelectionVisuals(_popupSelection);
      _popupBarVisible = true;
    });
  }

  void _onPopupHandleDragStart(bool isStart, DragStartDetails details) {
    final selection = _popupSelection;
    if (selection == null) return;
    if (_popupScrollShiftY.value != 0.0) {
      _syncPopupSelectionVisuals(selection);
    }
    final blocks = _effectivePopupBlocks();
    final fixed = extractEdgeUnitEndpoint(
      selection,
      blocks,
      widget.tokenRules,
      fromStart: !isStart,
    );
    final targetGlobal = details.globalPosition - const Offset(0, 18);
    setState(() {
      _popupDraggingHandle = true;
      _popupDraggingSlotIsStart = isStart;
      _popupHandleFixedAnchor = fixed;
      _popupRawFocus = null;
      _popupBarVisible = false;
      _lastPopupDragGlobal = targetGlobal;
    });
  }

  void _onPopupHandleDragUpdate(DragUpdateDetails details) {
    if (!_popupDraggingHandle || _popupHandleFixedAnchor == null) return;
    final targetGlobal = details.globalPosition - const Offset(0, 18);
    _updatePopupActiveFocus(targetGlobal);
    _updatePopupEdgeScroll(targetGlobal);
  }

  void _onPopupHandleDragEnd() {
    _stopPopupEdgeScrollTimer();
    if (!_popupDraggingHandle) return;
    _popupDraggingHandle = false;
    _popupDraggingSlotIsStart = null;
    _popupHandleFixedAnchor = null;
    _popupRawFocus = null;
    _lastPopupDragGlobal = null;
    if (_popupSelection == null) {
      _clearPopupSelection();
      return;
    }
    setState(() {
      _syncPopupSelectionVisuals(_popupSelection);
      _popupBarVisible = true;
    });
  }

  void _expandPopupSelection() {
    final selection = _popupSelection;
    if (selection == null) return;
    final blocks = _effectivePopupBlocks();
    final expanded = expandSelection(selection, blocks);
    if (expanded == null) return;
    setState(() {
      _popupBlocksSnapshot = blocks;
      _popupSelection = expanded;
      _syncPopupSelectionVisuals(expanded);
      _popupBarVisible = true;
    });
    _popupRegistry.setHighlight(expanded);
  }

  void _copyPopupSelection() {
    final selection = _popupSelection;
    if (selection == null) return;
    final text = selection.extractSelectedText(_effectivePopupBlocks());
    if (text.trim().isEmpty) return;
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    showAppToast(context, '已复制选中内容');
  }

  Future<void> _lookupPopupSelection() async {
    final selection = _popupSelection;
    if (selection == null) return;
    final text =
        selection.extractSelectedText(_effectivePopupBlocks()).trim();
    _clearPopupSelection();
    if (text.isEmpty) return;
    await _drillWord(text, allowFallbackTranslate: true);
  }

  Future<void> _notePopupSelection() async {
    final selection = _popupSelection;
    if (selection == null) return;
    final text =
        selection.extractSelectedText(_effectivePopupBlocks()).trim();
    if (text.isEmpty) return;
    final next = await widget.onEditNoteForText(text);
    if (!mounted) return;
    if (text.toLowerCase() == headerWord.toLowerCase()) {
      setState(() {
        _note = next;
        if (_note.trim().isNotEmpty) _expanded['笔记'] = true;
      });
    }
  }

  void _scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listScroll.hasClients) {
        _listScroll.jumpTo(0);
      }
    });
  }

  Future<void> _drillWord(
    String word, {
    bool allowFallbackTranslate = false,
  }) async {
    final next = await widget.onLookup(
      word,
      allowFallbackTranslate: allowFallbackTranslate,
    );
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
    _clearPopupSelection(notify: false);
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
              child: SelectableTextRegion(
                registry: _popupRegistry,
                blockRef: SelectableBlockRef(
                  id: 'popup_custom_0',
                  order: 4000,
                  sourceText: term.target,
                ),
                child: Text(term.target, style: theme.textTheme.bodyLarge),
              ),
            ),
          ],
        ),
        if (term.note.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 26, top: 4),
            child: Text(
              '备注：${term.note.trim()}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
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
                child: _translation.isEmpty
                    ? Text('暂无译文', style: theme.textTheme.bodyLarge)
                    : SelectableTextRegion(
                        registry: _popupRegistry,
                        blockRef: SelectableBlockRef(
                          id: 'popup_tr_0',
                          order: 7000,
                          sourceText: _translation,
                        ),
                        child: Text(
                          _translation,
                          style: theme.textTheme.bodyLarge,
                        ),
                      ),
              ),
            ],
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
      regionPrefix: 'popup_infl',
      orderBase: 5000,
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
      regionPrefix: 'popup_diff',
      orderBase: 6000,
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
            regionPrefix: 'popup_ch',
            orderBase: 1000,
          ));
        case 'english':
          sections.add(_section(
            title: option.title,
            lines: _english,
            theme: theme,
            regionPrefix: 'popup_en',
            orderBase: 2000,
          ));
        case 'professional':
          sections.add(_section(
            title: option.title,
            lines: _professional,
            theme: theme,
            regionPrefix: 'popup_pro',
            orderBase: 3000,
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

  List<InlineSpan> _dictLineSpans(
    String text,
    TextStyle? bodyStyle,
    ThemeData theme, {
    required bool highlightPos,
  }) {
    if (!highlightPos) return _clickableSpans(text, bodyStyle);
    final posSplit = splitLeadingDictionaryPosTag(text);
    if (posSplit == null) return _clickableSpans(text, bodyStyle);
    return <InlineSpan>[
      TextSpan(
        text: posSplit.posTag,
        style: bodyStyle?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
      ..._clickableSpans(posSplit.rest, bodyStyle),
    ];
  }

  Widget _linesWidget(
    List<_DictLine> lines,
    ThemeData theme, {
    required String regionPrefix,
    required int orderBase,
  }) {
    final highlightPos = regionPrefix == 'popup_ch' ||
        regionPrefix == 'popup_en' ||
        regionPrefix == 'popup_pro';
    final bodyStyle = theme.textTheme.bodyLarge;
    final numberStyle = theme.textTheme.bodyLarge?.copyWith(
      color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.55),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < lines.length; i++)
          Padding(
            padding: EdgeInsets.only(
              left: lines[i].depth * 16,
              bottom: 5,
            ),
            child: lines[i].depth == 0
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 26,
                        child: Text(
                          '${lines[i].number ?? 1}.',
                          style: numberStyle,
                        ),
                      ),
                      Expanded(
                        child: SelectableTextRegion(
                          registry: _popupRegistry,
                          blockRef: SelectableBlockRef(
                            id: '${regionPrefix}_$i',
                            order: orderBase + i,
                            sourceText: lines[i].text,
                          ),
                          child: Text.rich(
                            TextSpan(
                              style: bodyStyle,
                              children: _dictLineSpans(
                                lines[i].text,
                                bodyStyle,
                                theme,
                                highlightPos: highlightPos,
                              ),
                            ),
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
                        child: SelectableTextRegion(
                          registry: _popupRegistry,
                          blockRef: SelectableBlockRef(
                            id: '${regionPrefix}_$i',
                            order: orderBase + i,
                            sourceText: lines[i].text,
                          ),
                          child: Text.rich(
                            TextSpan(
                              style: bodyStyle,
                              children: _dictLineSpans(
                                lines[i].text,
                                bodyStyle,
                                theme,
                                highlightPos: highlightPos,
                              ),
                            ),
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
    String regionPrefix = '',
    int orderBase = 0,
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
            onTap: () {
              setState(() => _expanded[title] = !expanded);
              if (_popupSelection != null) {
                _schedulePopupBarRefresh();
              }
            },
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
            child: customBody ??
                _linesWidget(
                  lines,
                  theme,
                  regionPrefix: regionPrefix,
                  orderBase: orderBase,
                ),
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
    final safePad = widget.safePadding ?? MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final maxHeight = constraints.maxHeight;
        final width = _size.width.clamp(240.0, (maxWidth - 16).clamp(240.0, 420.0));
        final height = _size.height.clamp(140.0, maxHeight * 0.4);
        final minX = 8.0;
        final maxX = (maxWidth - width - 8.0) < minX
            ? minX
            : (maxWidth - width - 8.0);
        final minY = safePad.top + 8.0;
        final rawMaxY = maxHeight - safePad.bottom - height - 8.0;
        final maxY = rawMaxY < minY ? minY : rawMaxY;
        final gap = (widget.fontSize * 2.5).clamp(40.0, 120.0);
        final initial = _offset ??
            () {
              final estimate = height.clamp(220.0, maxHeight * 0.6);
              final top = widget.tapPosition.dy < maxHeight / 2
                  ? widget.tapPosition.dy + gap
                  : widget.tapPosition.dy - estimate - gap;
              final left = widget.tapPosition.dx - width / 2;
              return Offset(
                left.clamp(minX, maxX),
                top.clamp(minY, maxY),
              );
            }();
        _offset ??= initial;
        final offset = Offset(
          _offset!.dx.clamp(minX, maxX),
          _offset!.dy.clamp(minY, maxY),
        );

        final popupRadius =
            (AnchorColors.of(context).cardRadius * 0.7).clamp(6.0, 16.0);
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
                  borderRadius: BorderRadius.circular(popupRadius),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.10),
                      blurRadius: 6,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(popupRadius),
                  child: Column(
                    children: [
                      GestureDetector(
                        onPanStart: (details) {
                          _dragStart = details.globalPosition;
                          _offsetAtDragStart = offset;
                        },
                        onPanUpdate: (details) {
                          final raw = _offsetAtDragStart +
                              (details.globalPosition - _dragStart);
                          final clamped = Offset(
                            raw.dx.clamp(minX, maxX),
                            raw.dy.clamp(minY, maxY),
                          );
                          setState(() => _offset = clamped);
                          widget.onPositionChanged?.call(clamped);
                        },
                        child: Container(
                          color: theme.colorScheme.surfaceContainerHighest,
                          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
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
                                  child: FadingBottomEllipsisText(
                                    text: headerWord,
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
                                      color:
                                          theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              IconButton(
                                tooltip: glossaryTerm != null
                                    ? '修改当前术语条目'
                                    : '加入术语库',
                                visualDensity: VisualDensity.compact,
                                onPressed: () async {
                                  final fallbackTarget =
                                      _translation.trim().isNotEmpty &&
                                              !_translation
                                                  .startsWith('翻译失败')
                                          ? _translation.trim()
                                          : null;
                                  final updated = await widget.onAddGlossary(
                                    headerWord,
                                    glossaryTerm,
                                    fallbackTarget,
                                  );
                                  if (!mounted || updated == null) return;
                                  setState(() {
                                    _current = updated;
                                    _saved = updated.favorite;
                                    _note = updated.note;
                                    if (updated.glossaryTerm != null) {
                                      for (final option
                                          in widget.config.options) {
                                        if (option.key == 'custom') {
                                          _expanded[option.title] = true;
                                        }
                                      }
                                    }
                                    if (_note.trim().isNotEmpty) {
                                      _expanded['笔记'] = true;
                                    }
                                  });
                                },
                                icon: Icon(
                                  glossaryTerm != null
                                      ? Icons.account_tree_rounded
                                      : Icons.account_tree_outlined,
                                  size: 20,
                                  color: glossaryTerm != null
                                      ? theme.colorScheme.primary
                                      : null,
                                ),
                              ),
                              IconButton(
                                tooltip: _saved ? '取消收藏' : '收藏',
                                visualDensity: VisualDensity.compact,
                                onPressed: () async {
                                  final next = await widget.onToggleFavorite(
                                      entry, headerWord, _saved);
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
                        child: ClipRect(
                          child: Stack(
                            key: _popupBodyStackKey,
                            children: [
                              NotificationListener<ScrollNotification>(
                                onNotification: (notification) {
                                  if (notification is ScrollUpdateNotification &&
                                      _popupSelection != null &&
                                      !_isPopupActivelySelecting) {
                                    final delta = notification.scrollDelta;
                                    if (delta != null && delta != 0.0) {
                                      _popupScrollShiftY.value -= delta;
                                      final mountedIds = {
                                        for (final b
                                            in _popupRegistry.orderedBlocks)
                                          b.id,
                                      };
                                      final sel = _popupSelection!;
                                      final startMissingMounted =
                                          _popupStartHandleRect == null &&
                                              mountedIds
                                                  .contains(sel.first.blockId);
                                      final endMissingMounted =
                                          _popupEndHandleRect == null &&
                                              mountedIds
                                                  .contains(sel.last.blockId);
                                      if (startMissingMounted ||
                                          endMissingMounted) {
                                        _schedulePopupBarRefresh();
                                      }
                                    }
                                  } else if (notification
                                          is ScrollEndNotification &&
                                      _popupSelection != null &&
                                      !_isPopupActivelySelecting) {
                                    _schedulePopupBarRefresh();
                                  }
                                  return false;
                                },
                                child: GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTapUp: (_) => _clearPopupSelection(),
                                  onLongPressStart: _onPopupLongPressStart,
                                  onLongPressMoveUpdate:
                                      _onPopupLongPressMoveUpdate,
                                  onLongPressEnd: _onPopupLongPressEnd,
                                  onLongPressCancel: () {
                                    _popupAnchor = null;
                                    _popupRawFocus = null;
                                  },
                                  child: ListView(
                                    controller: _listScroll,
                                    padding: const EdgeInsets.only(bottom: 38),
                                    children: _buildSections(theme),
                                  ),
                                ),
                              ),
                              if (_popupSelection != null &&
                                  _popupAnchor == null)
                                Positioned.fill(
                                  child: ValueListenableBuilder<double>(
                                    valueListenable: _popupScrollShiftY,
                                    builder: (context, scrollDy, _) {
                                      final dy = _popupDraggingHandle
                                          ? 0.0
                                          : scrollDy;
                                      return Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          _buildPopupSelectionHandle(
                                            context,
                                            isStart: true,
                                            dy: dy,
                                          ),
                                          _buildPopupSelectionHandle(
                                            context,
                                            isStart: false,
                                            dy: dy,
                                          ),
                                        ],
                                      );
                                    },
                                  ),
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
                                    _schedulePopupBarRefresh();
                                  },
                                  onPanEnd: (_) => widget.onSizeChanged(_size),
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(
                                      Icons.open_in_full,
                                      size: 16,
                                      color:
                                          theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_popupBarVisible &&
                _popupSelection != null &&
                !_isPopupActivelySelecting)
              Builder(
                builder: (context) {
                  final blocks = _effectivePopupBlocks();
                  final selectedText =
                      _popupSelection!.extractSelectedText(blocks);
                  final canExpand =
                      canExpandSelection(_popupSelection!, blocks);
                  final canLookup = isSelectionLookupEligible(selectedText);
                  final pos = computePopupExternalBarPosition(
                    popupRect: Rect.fromLTWH(
                      offset.dx,
                      offset.dy,
                      width,
                      height,
                    ),
                    screenSize: Size(maxWidth, maxHeight),
                    barSize: SelectionActionBar.estimateSize(
                      showExpand: canExpand,
                      showLookup: canLookup,
                    ),
                    safePadding: MediaQuery.paddingOf(context),
                  );
                  return Positioned(
                    left: pos.dx,
                    top: pos.dy,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {},
                      child: SelectionActionBar(
                        onCopy: _copyPopupSelection,
                        onExpand: canExpand ? _expandPopupSelection : null,
                        onLookup: canLookup
                            ? () => unawaited(_lookupPopupSelection())
                            : null,
                        onNote: () => unawaited(_notePopupSelection()),
                      ),
                    ),
                  );
                },
              ),
          ],
        );
      },
    );
  }

  Widget _buildPopupSelectionHandle(
    BuildContext context, {
    required bool isStart,
    required double dy,
  }) {
    final liveRect = isStart ? _popupStartHandleRect : _popupEndHandleRect;
    final holdingThisSlot =
        _popupDraggingHandle && _popupDraggingSlotIsStart == isStart;
    final effectiveRect = liveRect ??
        (holdingThisSlot
            ? (isStart
                ? _popupLastStartHandleRect
                : _popupLastEndHandleRect)
            : null);
    if (effectiveRect == null) return const SizedBox.shrink();

    final viewportWidth = MediaQuery.sizeOf(context).width;
    final handleDy = holdingThisSlot ? 0.0 : dy;
    final layout = SelectionDragHandle.layoutForAnchor(
      anchorRect: effectiveRect.shift(Offset(0, handleDy)),
      isStart: isStart,
      maxViewportWidth: viewportWidth,
    );
    return Positioned(
      key: ValueKey(isStart ? 'popup_handle_start' : 'popup_handle_end'),
      left: layout.offset.dx,
      top: layout.offset.dy,
      child: Visibility(
        visible: liveRect != null,
        maintainState: true,
        maintainAnimation: true,
        maintainSize: true,
        child: SelectionDragHandle(
          isStart: isStart,
          leanLeft: layout.leanLeft,
          tipOffsetX: layout.tipOffsetX,
          color: Theme.of(context).colorScheme.primary,
          onPanStart: (d) => _onPopupHandleDragStart(isStart, d),
          onPanUpdate: _onPopupHandleDragUpdate,
          onPanEnd: (_) => _onPopupHandleDragEnd(),
          onPanCancel: _onPopupHandleDragEnd,
        ),
      ),
    );
  }
}

class _FixedSeparatorProgressRow extends StatelessWidget {
  const _FixedSeparatorProgressRow({
    required this.leftText,
    required this.leftTemplate,
    required this.rightText,
    required this.rightTemplate,
    required this.style,
  });

  final String leftText;
  final String leftTemplate;
  final String rightText;
  final String rightTemplate;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = (style ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: Alignment.centerRight,
          children: [
            Opacity(
              opacity: 0,
              child: Text(leftTemplate, style: effectiveStyle),
            ),
            Text(leftText, style: effectiveStyle),
          ],
        ),
        Text(' · ', style: effectiveStyle),
        Stack(
          alignment: Alignment.centerLeft,
          children: [
            Opacity(
              opacity: 0,
              child: Text(rightTemplate, style: effectiveStyle),
            ),
            Text(rightText, style: effectiveStyle),
          ],
        ),
      ],
    );
  }
}

class _BuiltInStatusBar extends StatelessWidget {
  const _BuiltInStatusBar({
    required this.backgroundColor,
    required this.height,
    required this.leftBuilder,
    required this.scrollProgress,
    required this.status,
  });

  final Color backgroundColor;
  final double height;
  final Widget Function(
    BuildContext context,
    TextStyle? style,
    ({double chapterRemainPct, double totalPct}) scrollProg,
  ) leftBuilder;
  final ValueListenable<({double chapterRemainPct, double totalPct})>
      scrollProgress;
  final ValueListenable<SystemStatusSnapshot> status;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72);
    final textStyle = theme.textTheme.labelSmall?.copyWith(
      color: fg,
      fontSize: 11.5,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return IgnorePointer(
      child: Container(
        height: height,
        color: backgroundColor,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: ValueListenableBuilder<
                      ({double chapterRemainPct, double totalPct})>(
                    valueListenable: scrollProgress,
                    builder: (context, prog, _) =>
                        leftBuilder(context, textStyle, prog),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder<SystemStatusSnapshot>(
              valueListenable: status,
              builder: (context, snap, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(snap.timeText, style: textStyle),
                  if (snap.batteryLevel >= 0) ...[
                    const SizedBox(width: 8),
                    _ThemeBatteryIcon(
                      level: snap.batteryLevel,
                      charging: snap.charging,
                      color: fg,
                    ),
                    const SizedBox(width: 4),
                    Text('${snap.batteryLevel}%', style: textStyle),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ThemeBatteryIcon extends StatelessWidget {
  const _ThemeBatteryIcon({
    required this.level,
    required this.charging,
    required this.color,
  });

  final int level;
  final bool charging;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 20,
      height: 11,
      child: CustomPaint(
        painter: _BatteryPainter(
          level: level,
          charging: charging,
          color: color,
        ),
      ),
    );
  }
}

class _BatteryPainter extends CustomPainter {
  const _BatteryPainter({
    required this.level,
    required this.charging,
    required this.color,
  });

  final int level;
  final bool charging;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final bodyRect = Rect.fromLTWH(0.5, 0.5, size.width - 3.5, size.height - 1);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    canvas.drawRRect(
      RRect.fromRectAndRadius(bodyRect, const Radius.circular(2)),
      stroke,
    );
    final tipRect = Rect.fromLTWH(
      size.width - 2.3,
      size.height * 0.28,
      1.8,
      size.height * 0.44,
    );
    canvas.drawRect(tipRect, Paint()..color = color);

    final fraction = (level / 100).clamp(0.0, 1.0);
    final innerWidth = (bodyRect.width - 3.0) * fraction;
    if (innerWidth > 0.5) {
      final fillRect = Rect.fromLTWH(
        bodyRect.left + 1.5,
        bodyRect.top + 1.5,
        innerWidth,
        bodyRect.height - 3.0,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(fillRect, const Radius.circular(1)),
        Paint()..color = charging ? color : color.withValues(alpha: 0.85),
      );
    }
  }

  @override
  bool shouldRepaint(_BatteryPainter oldDelegate) =>
      oldDelegate.level != level ||
      oldDelegate.charging != charging ||
      oldDelegate.color != color;
}

class _TocDrawer extends StatefulWidget {
  const _TocDrawer({
    required this.doc,
    required this.bookTitle,
    required this.bookAuthor,
    required this.activeIndex,
    this.currentChapter = 0,
    this.currentBlock = 0,
    this.lastClickedHighlightId,
    required this.isOpen,
    required this.selectedTab,
    required this.onTabChanged,
    required this.bookmarks,
    required this.highlights,
    required this.onSelect,
    required this.onSelectBookmark,
    required this.onDeleteBookmark,
    required this.onSelectHighlight,
    required this.onEditHighlightNote,
    required this.onDeleteHighlight,
    this.onExportHighlights,
    this.onImportHighlights,
    this.onBatchChangeHighlightColor,
    this.onBatchDeleteHighlights,
  });

  final EpubDocument doc;
  final String bookTitle;
  final String bookAuthor;
  final int activeIndex;
  final int currentChapter;
  final int currentBlock;
  final String? lastClickedHighlightId;
  final bool isOpen;
  final int selectedTab;
  final ValueChanged<int> onTabChanged;
  final List<ReaderBookmark> bookmarks;
  final List<TextHighlight> highlights;
  final void Function(int index, EpubTocEntry entry) onSelect;
  final ValueChanged<ReaderBookmark> onSelectBookmark;
  final ValueChanged<ReaderBookmark> onDeleteBookmark;
  final ValueChanged<TextHighlight> onSelectHighlight;
  final ValueChanged<TextHighlight> onEditHighlightNote;
  final ValueChanged<TextHighlight> onDeleteHighlight;
  final ValueChanged<List<TextHighlight>>? onExportHighlights;
  final VoidCallback? onImportHighlights;
  final Future<void> Function(List<String> ids, HighlightColor color)?
      onBatchChangeHighlightColor;
  final Future<bool> Function(List<String> ids)? onBatchDeleteHighlights;

  @override
  State<_TocDrawer> createState() => _TocDrawerState();
}

enum _ReadingNoteSortField { time, chapter }

class _TocDrawerState extends State<_TocDrawer> {
  static const double _itemExtent = 50.0;
  final ScrollController _controller = ScrollController();
  final ItemScrollController _notesScrollController = ItemScrollController();
  String? _focusedHighlightId;
  List<TextHighlight> _lastSortedHighlights = const <TextHighlight>[];
  Map<String, ResolvedHighlightRange?> _lastResolvedHighlights =
      const <String, ResolvedHighlightRange?>{};
  _ReadingNoteSortField _noteSortField = _ReadingNoteSortField.time;
  bool _noteSortDescending = true;
  HighlightColor? _noteColorFilter;
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};

  @override
  void initState() {
    super.initState();
    _scheduleCenterScroll();
    _scheduleNotesCenterScroll();
  }

  @override
  void didUpdateWidget(covariant _TocDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((!oldWidget.isOpen && widget.isOpen) ||
        oldWidget.activeIndex != widget.activeIndex ||
        (oldWidget.selectedTab != 0 && widget.selectedTab == 0)) {
      _scheduleCenterScroll();
    }
    if ((!oldWidget.isOpen && widget.isOpen && widget.selectedTab == 2) ||
        (oldWidget.selectedTab != 2 && widget.selectedTab == 2) ||
        (widget.isOpen &&
            widget.selectedTab == 2 &&
            oldWidget.lastClickedHighlightId != widget.lastClickedHighlightId)) {
      _scheduleNotesCenterScroll();
    }
    if ((oldWidget.isOpen && !widget.isOpen) ||
        (oldWidget.selectedTab == 2 && widget.selectedTab != 2) ||
        widget.highlights.isEmpty) {
      if (_selectionMode || _selectedIds.isNotEmpty) {
        _selectionMode = false;
        _selectedIds.clear();
      }
    } else if (_selectedIds.isNotEmpty) {
      final liveIds = widget.highlights.map((h) => h.id).toSet();
      _selectedIds.removeWhere((id) => !liveIds.contains(id));
    }
  }

  void _exitSelectionMode() {
    if (!mounted) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selectedIds.add(id)) {
        _selectedIds.remove(id);
      }
    });
  }

  Future<void> _showBatchColorPicker() async {
    final ids = _selectedIds.toList(growable: false);
    if (ids.isEmpty || widget.onBatchChangeHighlightColor == null) return;
    final picked = await showModalBottomSheet<HighlightColor>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '批量修改颜色（已选 ${ids.length} 条）',
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  for (final color in HighlightColor.values)
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => Navigator.of(ctx).pop(color),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: BoxDecoration(
                                color: color.swatchColor,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Theme.of(ctx)
                                      .colorScheme
                                      .outlineVariant,
                                ),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              color.label,
                              style: Theme.of(ctx).textTheme.labelSmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await widget.onBatchChangeHighlightColor!(ids, picked);
    _exitSelectionMode();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int _globalBlockOrder(int chapter, int block) {
    var sum = 0;
    final chapters = widget.doc.chapters;
    final safeCh = chapter.clamp(0, chapters.length - 1);
    for (var i = 0; i < safeCh; i++) {
      sum += chapters[i].blocks.length;
    }
    return sum + block;
  }

  int? _resolveTargetHighlightIndex(
    List<TextHighlight> sorted,
    Map<String, ResolvedHighlightRange?> resolvedById,
  ) {
    if (sorted.isEmpty) return null;
    final lastId = widget.lastClickedHighlightId;
    if (lastId != null && lastId.isNotEmpty) {
      final hitIdx = sorted.indexWhere((h) => h.id == lastId);
      if (hitIdx >= 0) return hitIdx;
    }
    if (widget.doc.chapters.isEmpty) return null;
    final curGlobal =
        _globalBlockOrder(widget.currentChapter, widget.currentBlock);
    int? bestIdx;
    var bestDist = 1 << 30;
    var bestIsAhead = false;
    for (var i = 0; i < sorted.length; i++) {
      final h = sorted[i];
      if (h.isUnlocated) continue;
      final r = resolvedById[h.id];
      final hGlobal = _globalBlockOrder(
        r?.chapter ?? h.chapter,
        r?.startBlock ?? h.startBlock,
      );
      final dist = (hGlobal - curGlobal).abs();
      final isAhead = hGlobal >= curGlobal;
      if (bestIdx == null ||
          dist < bestDist ||
          (dist == bestDist && isAhead && !bestIsAhead)) {
        bestIdx = i;
        bestDist = dist;
        bestIsAhead = isAhead;
      }
    }
    return bestIdx;
  }

  void _scheduleNotesCenterScroll() {
    if (widget.selectedTab != 2 || widget.highlights.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.selectedTab != 2) return;
      final targetIdx = _resolveTargetHighlightIndex(
        _lastSortedHighlights,
        _lastResolvedHighlights,
      );
      if (targetIdx == null) return;
      final targetId = _lastSortedHighlights[targetIdx].id;
      if (_focusedHighlightId != targetId) {
        setState(() => _focusedHighlightId = targetId);
      }
      if (_notesScrollController.isAttached &&
          targetIdx < _lastSortedHighlights.length) {
        _notesScrollController.jumpTo(
          index: targetIdx,
          alignment: 0.22,
        );
      }
    });
  }

  void _scheduleCenterScroll() {
    if (widget.selectedTab != 0 ||
        widget.activeIndex < 0 ||
        widget.doc.toc.isEmpty) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final pos = _controller.position;
      final viewport = pos.viewportDimension;
      if (viewport <= 0) return;
      final target =
          (widget.activeIndex * _itemExtent - (viewport - _itemExtent) / 2)
              .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      _controller.jumpTo(target);
    });
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  void _toggleNoteSort(_ReadingNoteSortField field) {
    setState(() {
      if (_noteSortField == field) {
        _noteSortDescending = !_noteSortDescending;
      } else {
        _noteSortField = field;
        _noteSortDescending = field == _ReadingNoteSortField.time;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final toc = widget.doc.toc;
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.bookTitle.trim().isEmpty
                        ? widget.doc.title
                        : widget.bookTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (widget.bookAuthor.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      widget.bookAuthor,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            AppSectionTabBar(
              labels: const ['目录', '书签', '阅读笔记'],
              subtitles: [
                '${toc.length}',
                '${widget.bookmarks.length}',
                '${widget.highlights.length}',
              ],
              selectedIndex: widget.selectedTab,
              onChanged: widget.onTabChanged,
            ),
            Expanded(
              child: switch (widget.selectedTab) {
                1 => _buildBookmarksTab(theme, scheme),
                2 => _buildHighlightsTab(theme, scheme),
                _ => _buildTocTab(theme, scheme, toc),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTocTab(
    ThemeData theme,
    ColorScheme scheme,
    List<EpubTocEntry> toc,
  ) {
    return ListView.builder(
      controller: _controller,
      itemExtent: _itemExtent,
      itemCount: toc.length,
      itemBuilder: (context, index) {
        final entry = toc[index];
        final active = index == widget.activeIndex;
        final indent = 16.0 + entry.depth.clamp(0, 3) * 16.0;
        return InkWell(
          onTap: () => widget.onSelect(index, entry),
          child: Container(
            height: _itemExtent,
            decoration: BoxDecoration(
              color: active
                  ? scheme.primaryContainer.withValues(alpha: 0.45)
                  : null,
              border: active
                  ? Border(
                      left: BorderSide(
                        width: 3,
                        color: scheme.primary,
                      ),
                    )
                  : null,
            ),
            padding: EdgeInsets.fromLTRB(
              active ? indent - 3 : indent,
              0,
              16,
              0,
            ),
            alignment: Alignment.centerLeft,
            child: Text(
              entry.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.25,
                color: active ? scheme.primary : scheme.onSurface,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        );
      },
    );
  }

  String _bookmarkChapterTitle(ReaderBookmark bookmark) {
    final resolved = resolveBookmarkLocation(widget.doc, bookmark);
    return resolveLogicalChapterTitleForLocation(
      widget.doc,
      resolved.chapter,
      resolved.block,
      fallbackTitle: bookmark.chapterTitle,
    );
  }

  String _highlightChapterTitle(
    TextHighlight highlight,
    ResolvedHighlightRange? resolved,
  ) {
    if (highlight.isUnlocated) return '未定位';
    return resolveLogicalChapterTitleForLocation(
      widget.doc,
      resolved?.chapter ?? highlight.chapter,
      resolved?.startBlock ?? highlight.startBlock,
      fallbackTitle: highlight.chapterTitle,
    );
  }

  Widget _buildBookmarksTab(ThemeData theme, ColorScheme scheme) {
    if (widget.bookmarks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '暂无书签，点击右上角书签图标即可添加',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: widget.bookmarks.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final bookmark = widget.bookmarks[index];
        final pct = '${(bookmark.progress * 100).clamp(0, 100).toStringAsFixed(1)}%';
        return ListTile(
          onTap: () => widget.onSelectBookmark(bookmark),
          title: Text(
            _bookmarkChapterTitle(bookmark),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (bookmark.excerpt.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    bookmark.excerpt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 2),
              Text(
                '$pct · ${_formatDate(bookmark.createdAt)}',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
          trailing: IconButton(
            tooltip: '删除书签',
            onPressed: () => widget.onDeleteBookmark(bookmark),
            icon: const Icon(Icons.delete_outline, size: 20),
          ),
        );
      },
    );
  }

  Widget _buildHighlightsTab(ThemeData theme, ColorScheme scheme) {
    if (widget.highlights.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '暂无阅读笔记，长按选择正文并添加笔记即可记录',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              if (widget.onImportHighlights != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: widget.onImportHighlights,
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('导入阅读笔记'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final resolvedById = <String, ResolvedHighlightRange?>{
      for (final h in widget.highlights) h.id: resolveHighlightRange(widget.doc, h),
    };
    final filtered = _noteColorFilter == null
        ? List<TextHighlight>.from(widget.highlights)
        : widget.highlights
            .where((h) => h.color == _noteColorFilter)
            .toList();
    final sorted = filtered;
    sorted.sort((a, b) {
      final ra = resolvedById[a.id];
      final rb = resolvedById[b.id];
      final aCh = ra?.chapter ?? a.chapter;
      final aBlk = ra?.startBlock ?? a.startBlock;
      final aOff = ra?.startOffset ?? a.startOffset;
      final bCh = rb?.chapter ?? b.chapter;
      final bBlk = rb?.startBlock ?? b.startBlock;
      final bOff = rb?.startOffset ?? b.startOffset;
      int cmp;
      switch (_noteSortField) {
        case _ReadingNoteSortField.time:
          cmp = a.updatedAt.compareTo(b.updatedAt);
          if (cmp == 0) cmp = aCh.compareTo(bCh);
          if (cmp == 0) cmp = aBlk.compareTo(bBlk);
        case _ReadingNoteSortField.chapter:
          final aToc = a.isUnlocated
              ? (1 << 29)
              : logicalTocSortKey(widget.doc, aCh, aBlk);
          final bToc = b.isUnlocated
              ? (1 << 29)
              : logicalTocSortKey(widget.doc, bCh, bBlk);
          cmp = aToc.compareTo(bToc);
          if (cmp == 0) cmp = aCh.compareTo(bCh);
          if (cmp == 0) cmp = aBlk.compareTo(bBlk);
          if (cmp == 0) cmp = aOff.compareTo(bOff);
          if (cmp == 0) cmp = a.updatedAt.compareTo(b.updatedAt);
      }
      return _noteSortDescending ? -cmp : cmp;
    });
    _lastSortedHighlights = sorted;
    _lastResolvedHighlights = resolvedById;
    return Column(
      children: [
        if (_selectionMode)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
            child: Row(
              children: [
                IconButton(
                  tooltip: '退出多选',
                  visualDensity: VisualDensity.compact,
                  onPressed: _exitSelectionMode,
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
                Text(
                  '已选 ${_selectedIds.length}',
                  style: theme.textTheme.labelLarge,
                ),
                IconButton(
                  tooltip: sorted.isNotEmpty &&
                          sorted.every((h) => _selectedIds.contains(h.id))
                      ? '取消全选'
                      : '全选',
                  visualDensity: VisualDensity.compact,
                  onPressed: sorted.isEmpty
                      ? null
                      : () {
                          final allSelected =
                              sorted.every((h) => _selectedIds.contains(h.id));
                          setState(() {
                            if (allSelected) {
                              for (final h in sorted) {
                                _selectedIds.remove(h.id);
                              }
                            } else {
                              for (final h in sorted) {
                                _selectedIds.add(h.id);
                              }
                            }
                          });
                        },
                  icon: Icon(
                    sorted.isNotEmpty &&
                            sorted.every((h) => _selectedIds.contains(h.id))
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                    size: 20,
                  ),
                ),
                const Spacer(),
                if (widget.onExportHighlights != null)
                  IconButton(
                    tooltip: '导出所选笔记到剪贴板',
                    visualDensity: VisualDensity.compact,
                    onPressed: _selectedIds.isEmpty
                        ? null
                        : () {
                            final picked = sorted
                                .where((h) => _selectedIds.contains(h.id))
                                .toList(growable: false);
                            widget.onExportHighlights!(picked);
                            _exitSelectionMode();
                          },
                    icon: const Icon(Icons.copy_all_rounded, size: 20),
                  ),
                if (widget.onBatchChangeHighlightColor != null)
                  IconButton(
                    tooltip: '批量修改颜色',
                    visualDensity: VisualDensity.compact,
                    onPressed:
                        _selectedIds.isEmpty ? null : _showBatchColorPicker,
                    icon: const Icon(Icons.palette_outlined, size: 20),
                  ),
                if (widget.onBatchDeleteHighlights != null)
                  IconButton(
                    tooltip: '批量删除',
                    visualDensity: VisualDensity.compact,
                    onPressed: _selectedIds.isEmpty
                        ? null
                        : () async {
                            final deleted =
                                await widget.onBatchDeleteHighlights!(
                              _selectedIds.toList(growable: false),
                            );
                            if (deleted) _exitSelectionMode();
                          },
                    icon: const Icon(Icons.delete_outline, size: 20),
                  ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
            child: Row(
              children: [
                ChoiceChip(
                  label: Text(
                    _noteSortField == _ReadingNoteSortField.time
                        ? '按时间 ${_noteSortDescending ? '↓' : '↑'}'
                        : '按时间',
                  ),
                  selected: _noteSortField == _ReadingNoteSortField.time,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => _toggleNoteSort(_ReadingNoteSortField.time),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(
                    _noteSortField == _ReadingNoteSortField.chapter
                        ? '按章节 ${_noteSortDescending ? '↓' : '↑'}'
                        : '按章节',
                  ),
                  selected: _noteSortField == _ReadingNoteSortField.chapter,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      _toggleNoteSort(_ReadingNoteSortField.chapter),
                ),
                const Spacer(),
                if (widget.onImportHighlights != null)
                  IconButton(
                    tooltip: '导入阅读笔记',
                    visualDensity: VisualDensity.compact,
                    onPressed: widget.onImportHighlights,
                    icon: const Icon(Icons.file_download_outlined, size: 20),
                  ),
                if (widget.onExportHighlights != null)
                  IconButton(
                    tooltip: '导出阅读笔记到剪贴板',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => widget.onExportHighlights!(sorted),
                    icon: const Icon(Icons.copy_all_rounded, size: 20),
                  ),
              ],
            ),
          ),
        SizedBox(
          height: 40,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Row(
              children: [
                FilterChip(
                  label: const Text('全部'),
                  selected: _noteColorFilter == null,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => setState(() => _noteColorFilter = null),
                ),
                for (final color in HighlightColor.values) ...[
                  const SizedBox(width: 6),
                  FilterChip(
                    key: ValueKey<String>('note_color_filter_${color.id}'),
                    avatar: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: color.swatchColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: scheme.outlineVariant,
                          width: 0.7,
                        ),
                      ),
                    ),
                    label: Text(color.label),
                    selected: _noteColorFilter == color,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (selected) => setState(
                      () => _noteColorFilter = selected ? color : null,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: sorted.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '当前颜色下暂无阅读笔记',
                        style: theme.textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () =>
                            setState(() => _noteColorFilter = null),
                        child: const Text('显示全部'),
                      ),
                    ],
                  ),
                )
              : ScrollablePositionedList.separated(
                  itemScrollController: _notesScrollController,
                  itemCount: sorted.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final highlight = sorted[index];
                    final resolved = resolvedById[highlight.id];
                    final chapterLabel =
                        _highlightChapterTitle(highlight, resolved);
                    final isSelected = _selectedIds.contains(highlight.id);
                    final isFocused =
                        !_selectionMode && highlight.id == _focusedHighlightId;
                    return InkWell(
                      onTap: _selectionMode
                          ? () => _toggleSelected(highlight.id)
                          : () => widget.onSelectHighlight(highlight),
                      onLongPress: () {
                        setState(() {
                          _selectionMode = true;
                          _selectedIds.add(highlight.id);
                        });
                      },
                      child: Container(
                        color: _selectionMode && isSelected
                            ? scheme.primaryContainer.withValues(alpha: 0.28)
                            : (isFocused
                                ? scheme.secondaryContainer
                                    .withValues(alpha: 0.35)
                                : null),
                        padding: EdgeInsets.fromLTRB(
                          _selectionMode ? 4 : 16,
                          12,
                          8,
                          12,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_selectionMode)
                              Checkbox(
                                value: isSelected,
                                visualDensity: VisualDensity.compact,
                                onChanged: (_) => _toggleSelected(highlight.id),
                              ),
                            Container(
                              width: 4,
                              height: 44,
                              margin: const EdgeInsets.only(top: 2, right: 10),
                              decoration: BoxDecoration(
                                color: highlight.color.swatchColor,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    highlight.selectedText,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (highlight.note.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      highlight.note,
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                  const SizedBox(height: 4),
                                  if (highlight.isUnlocated)
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: scheme.errorContainer,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            '未定位',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: scheme.onErrorContainer,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            _formatDate(highlight.updatedAt),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.labelSmall,
                                          ),
                                        ),
                                      ],
                                    )
                                  else
                                    Text(
                                      '$chapterLabel · ${_formatDate(highlight.updatedAt)}',
                                      style: theme.textTheme.labelSmall,
                                    ),
                                ],
                              ),
                            ),
                            if (!_selectionMode) ...[
                              IconButton(
                                tooltip: '编辑笔记',
                                onPressed: () =>
                                    widget.onEditHighlightNote(highlight),
                                icon: const Icon(Icons.edit_outlined, size: 19),
                              ),
                              IconButton(
                                tooltip: '删除高亮',
                                onPressed: () =>
                                    widget.onDeleteHighlight(highlight),
                                icon: const Icon(Icons.delete_outline, size: 19),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ImportReadingNotesDialog extends StatefulWidget {
  const _ImportReadingNotesDialog();

  @override
  State<_ImportReadingNotesDialog> createState() =>
      _ImportReadingNotesDialogState();
}

class _ImportReadingNotesDialogState extends State<_ImportReadingNotesDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      showAppToast(context, '剪贴板为空');
      return;
    }
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('导入阅读笔记'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '支持按时间、颜色、原文“…”、笔记“…”格式导入（忽略引号前标签，可兼容仅日期及缺失颜色）。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _controller,
              maxLines: 8,
              minLines: 5,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: '粘贴导出的阅读笔记文本…',
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _pasteClipboard,
                icon: const Icon(Icons.content_paste_rounded, size: 18),
                label: const Text('粘贴剪贴板'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('导入'),
        ),
      ],
    );
  }
}

class _AmbiguousNoteItem {
  const _AmbiguousNoteItem({
    required this.keyIndex,
    required this.selectedText,
    required this.note,
    required this.candidates,
  });

  final int keyIndex;
  final String selectedText;
  final String note;
  final List<ImportedHighlightMatch> candidates;
}

class _AmbiguousNoteLocationDialog extends StatefulWidget {
  const _AmbiguousNoteLocationDialog({required this.items});

  final List<_AmbiguousNoteItem> items;

  @override
  State<_AmbiguousNoteLocationDialog> createState() =>
      _AmbiguousNoteLocationDialogState();
}

class _AmbiguousNoteLocationDialogState
    extends State<_AmbiguousNoteLocationDialog> {
  late final Map<int, int?> _selected = <int, int?>{
    for (final item in widget.items) item.keyIndex: null,
  };

  Widget _buildSnippetText(
    ImportedHighlightMatch match,
    TextStyle? baseStyle,
    Color highlightColor,
  ) {
    final text = match.snippet;
    final s = match.snippetMatchStart.clamp(0, text.length);
    final e = match.snippetMatchEnd.clamp(s, text.length);
    if (e <= s) {
      return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: baseStyle);
    }
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (s > 0) TextSpan(text: text.substring(0, s)),
          TextSpan(
            text: text.substring(s, e),
            style: baseStyle?.copyWith(
              color: highlightColor,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (e < text.length) TextSpan(text: text.substring(e)),
        ],
      ),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      title: Text('选择笔记位置（${widget.items.length} 条多处匹配）'),
      content: SizedBox(
        width: double.maxFinite,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.58,
          ),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: widget.items.length,
            separatorBuilder: (_, _) => const Divider(height: 20),
            itemBuilder: (context, idx) {
              final item = widget.items[idx];
              final chosen = _selected[item.keyIndex];
              final preview = item.selectedText.replaceAll('\n', ' ');
              final notePreview = item.note.trim().replaceAll('\n', ' ');
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${idx + 1}/${widget.items.length}  $preview',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (notePreview.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '笔记：$notePreview',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  for (var cIdx = 0; cIdx < item.candidates.length; cIdx++)
                    InkWell(
                      borderRadius: BorderRadius.circular(8),
                      onTap: () =>
                          setState(() => _selected[item.keyIndex] = cIdx),
                      child: Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: chosen == cIdx
                              ? scheme.primaryContainer.withValues(alpha: 0.45)
                              : scheme.surfaceContainerLow,
                          border: Border.all(
                            color: chosen == cIdx
                                ? scheme.primary
                                : scheme.outlineVariant.withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              chosen == cIdx
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              size: 18,
                              color: chosen == cIdx
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.candidates[cIdx].chapterTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  _buildSnippetText(
                                    item.candidates[cIdx],
                                    theme.textTheme.bodySmall,
                                    scheme.primary,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() => _selected[item.keyIndex] = null),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            chosen == null
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            size: 18,
                            color: chosen == null
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '保持未定位',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: chosen == null
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(<int, int?>{
            for (final item in widget.items) item.keyIndex: null,
          }),
          child: const Text('全部设为未定位'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_selected),
          child: const Text('确认导入'),
        ),
      ],
    );
  }
}

class _MarginClipper extends CustomClipper<Rect> {
  const _MarginClipper({
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
        left,
        top,
        (size.width - right).clamp(left, size.width),
        (size.height - bottom).clamp(top, size.height),
      );

  @override
  bool shouldReclip(_MarginClipper oldClipper) =>
      oldClipper.left != left ||
      oldClipper.top != top ||
      oldClipper.right != right ||
      oldClipper.bottom != bottom;
}
