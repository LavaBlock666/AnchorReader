// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../../domain/glossary/glossary_term.dart';
import '../../../domain/glossary/term_matcher.dart';
import '../../../domain/reader/epub/epub_document.dart';
import '../../../domain/translation/inline_format_tags.dart';
import '../../../domain/translation/model_profile.dart';
import '../../../domain/translation/model_runtime_config.dart';
import '../../../domain/translation/prompt_budget.dart';
import '../../../domain/translation/prompt_builder.dart';
import '../../../domain/translation/sentence_splitter.dart';
import '../../../domain/translation/translation_cache_key.dart';
import '../../../domain/translation/translation_debug_log.dart';
import '../../../domain/translation/translation_options_config.dart';
import '../../../domain/translation/translation_postprocessor.dart';
import '../../../domain/translation/translation_result.dart';
import '../../../domain/translation/translation_style.dart';
import '../../../domain/translation/worldbook_config.dart';
import '../../repositories/glossary_repository.dart';
import '../../repositories/translation_preferences_repository.dart';
import '../../repositories/translation_repository.dart';
import '../../repositories/worldbook_repository.dart';
import 'llama_translation_engine.dart';
import 'model_manager.dart';
import '../system/system_status_service.dart';
import 'translation_queue.dart';

class ModelMissingException implements Exception {
  const ModelMissingException(this.expectedPath);

  final String expectedPath;

  @override
  String toString() =>
      '未找到模型文件。\n请把 Hy-MT3-1.8B-Q8_0.gguf 放到：\n$expectedPath';
}

class ModelNotLoadedException implements Exception {
  const ModelNotLoadedException();

  @override
  String toString() => '当前为手动加载模式，请先在设置中加载本地模型。';
}

class ThermalThrottledException implements Exception {
  const ThermalThrottledException(this.snapshot);

  final ThermalSnapshot snapshot;

  @override
  String toString() =>
      '设备温度较高（${snapshot.displayLabel}），已暂停自动预译。';
}

class TranslationService {
  TranslationService({
    required ModelManager modelManager,
    required GlossaryRepository glossary,
    required TranslationRepository translations,
    required LlamaTranslationEngine engine,
    WorldbookRepository? worldbook,
    TranslationPreferencesRepository? translationPreferences,
    TermMatcher? matcher,
    PromptBuilder? promptBuilder,
    TranslationPostprocessor? postprocessor,
    SystemStatusService? systemStatusService,
    ModelRuntimeConfig? initialRuntimeConfig,
    TranslationOptionsConfig? initialOptionsConfig,
    bool initialInheritSourceFormat = true,
    TranslationDebugLog? debugLog,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleeper,
  }) : _modelManager = modelManager,
       _glossary = glossary,
       _translations = translations,
       _worldbook = worldbook,
       _translationPreferences = translationPreferences,
       _engine = engine,
       _matcher = matcher ?? TermMatcher(),
       _promptBuilder = promptBuilder ?? PromptBuilder(),
       _postprocessor = postprocessor ?? TranslationPostprocessor(),
       _systemStatusService = systemStatusService ?? const SystemStatusService(),
       _runtimeConfig = initialRuntimeConfig ?? ModelRuntimeConfig.defaults,
       _optionsConfig = initialOptionsConfig ?? TranslationOptionsConfig.defaults,
       _inheritSourceFormat = initialInheritSourceFormat,
       _ownsDebugLog = debugLog == null,
       _debugLog = debugLog ?? TranslationDebugLog(),
       _clock = clock ?? DateTime.now,
       _customSleeper = sleeper;

  final ModelManager _modelManager;
  final GlossaryRepository _glossary;
  final TranslationRepository _translations;
  final WorldbookRepository? _worldbook;
  final TranslationPreferencesRepository? _translationPreferences;
  final LlamaTranslationEngine _engine;
  final TermMatcher _matcher;
  final PromptBuilder _promptBuilder;
  final TranslationPostprocessor _postprocessor;
  final SystemStatusService _systemStatusService;
  final bool _ownsDebugLog;
  final TranslationDebugLog _debugLog;
  final DateTime Function() _clock;
  final Future<void> Function(Duration)? _customSleeper;

  final TranslationQueue _queue = TranslationQueue();

  ModelRuntimeConfig _runtimeConfig;
  TranslationOptionsConfig _optionsConfig;
  bool _inheritSourceFormat;
  File? _modelFile;
  String? _modelId;
  String? _loadedSignature;

  int _activeReaderCount = 0;
  Timer? _idleUnloadTimer;
  Timer? _scrollResumeTimer;
  bool _appBackgrounded = false;
  bool _autoTranslationPaused = false;
  bool _uiScrolling = false;
  DateTime? _lastInferenceEndedAt;
  ThermalSnapshot? _cachedThermal;
  DateTime? _cachedThermalAt;

  bool get isModelLoaded => _engine.isLoaded;
  ModelRuntimeConfig get runtimeConfig => _runtimeConfig;
  TranslationOptionsConfig get optionsConfig => _optionsConfig;
  bool get isAppBackgrounded => _appBackgrounded;
  bool get isAutoTranslationPaused => _autoTranslationPaused;
  bool get isUiScrolling => _uiScrolling;
  LlamaTranslationEngine get engine => _engine;
  TranslationDebugLog get debugLog => _debugLog;
  ValueListenable<LlamaEngineStatus> get engineStatusListenable =>
      _engine.statusListenable;

  void updateRuntimeConfig(ModelRuntimeConfig next) {
    _runtimeConfig = next;
    if (_activeReaderCount == 0 &&
        next.unloadPolicy == ModelUnloadPolicy.keepResident) {
      _idleUnloadTimer?.cancel();
      _idleUnloadTimer = null;
    }
  }

  bool get effectivePreserveInlineFormatTags =>
      _inheritSourceFormat && _optionsConfig.preserveInlineFormatTags;

  void updateOptionsConfig(TranslationOptionsConfig next) {
    _optionsConfig = next;
  }

  void updateInheritSourceFormat(bool next) {
    _inheritSourceFormat = next;
  }

  Future<ThermalSnapshot> readThermalStatus({bool force = false}) async {
    final now = _clock();
    final cached = _cachedThermal;
    final cachedAt = _cachedThermalAt;
    if (!force &&
        cached != null &&
        cachedAt != null &&
        now.difference(cachedAt) < const Duration(seconds: 5)) {
      return cached;
    }
    final next = await _systemStatusService.readThermalStatus();
    _cachedThermal = next;
    _cachedThermalAt = now;
    return next;
  }

  void onReaderEntered({bool triggerPreload = true}) {
    _activeReaderCount++;
    _idleUnloadTimer?.cancel();
    _idleUnloadTimer = null;
    if (triggerPreload &&
        _runtimeConfig.loadPolicy == ModelLoadPolicy.onReaderEnter &&
        !isModelLoaded) {
      unawaited(loadModelNow().then<File?>((f) => f, onError: (_) => null));
    }
  }

  void onReaderExited() {
    _activeReaderCount = (_activeReaderCount - 1).clamp(0, 1 << 20);
    _queue.cancelPending(abortActive: false);
    if (_activeReaderCount > 0) return;

    switch (_runtimeConfig.unloadPolicy) {
      case ModelUnloadPolicy.immediateOnExit:
        unawaited(unloadModel());
      case ModelUnloadPolicy.idle3Min:
        _idleUnloadTimer?.cancel();
        _idleUnloadTimer = Timer(const Duration(minutes: 3), () {
          if (_activeReaderCount == 0 && _queue.totalCount == 0) {
            unawaited(unloadModel());
          }
        });
      case ModelUnloadPolicy.keepResident:
        break;
    }
  }

  void setAppBackgrounded(bool backgrounded) {
    _appBackgrounded = backgrounded;
    if (backgrounded) {
      _queue.cancelWhere(
        ({required String? key, required bool manual, required bool isActive}) =>
            !manual,
      );
    }
  }

  /// Pauses automatic background prefetch translation (e.g. when the user
  /// opens a drawer/settings sheet or leaves the reading canvas) while still
  /// allowing manual user-triggered translation requests.
  void setAutoTranslationPaused(bool paused) {
    if (_autoTranslationPaused == paused) return;
    _autoTranslationPaused = paused;
    if (paused) {
      _queue.cancelWhere(
        ({required String? key, required bool manual, required bool isActive}) =>
            !manual,
      );
    }
  }

  /// Hints that a vertical scrollable somewhere in the app is actively moving.
  /// Automatic inference waits briefly (up to 600ms) so native C++ threads do
  /// not starve Flutter's UI/raster threads during gestures and flings.
  void setUiScrolling(bool scrolling) {
    _scrollResumeTimer?.cancel();
    _scrollResumeTimer = null;
    if (scrolling) {
      _uiScrolling = true;
    } else {
      _scrollResumeTimer = Timer(const Duration(milliseconds: 160), () {
        _scrollResumeTimer = null;
        _uiScrolling = false;
      });
    }
  }

  Future<void> _yieldIfUiScrolling(bool Function() isCancelled) async {
    if (!_uiScrolling) return;
    final custom = _customSleeper;
    var waitedMs = 0;
    const stepMs = 80;
    const maxWaitMs = 600;
    while (_uiScrolling && waitedMs < maxWaitMs) {
      if (isCancelled()) throw const TranslationCancelled();
      if (custom != null) {
        await custom(const Duration(milliseconds: stepMs));
      } else {
        await Future<void>.delayed(const Duration(milliseconds: stepMs));
      }
      waitedMs += stepMs;
    }
    if (isCancelled()) throw const TranslationCancelled();
  }

  Future<File> loadModelNow({
    void Function(String status, double? fraction)? onStatus,
  }) =>
      ensureModel(onStatus: onStatus);

  Future<void> unloadModel() async {
    _idleUnloadTimer?.cancel();
    _idleUnloadTimer = null;
    _queue.cancelPending(abortActive: true);
    _modelFile = null;
    _modelId = null;
    _loadedSignature = null;
    await _engine.dispose();
  }

  /// Called after switching or deleting the active local GGUF model so the
  /// next translation resolves and loads the new file with a fresh cache key.
  Future<void> notifyModelChanged() => unloadModel();

  Future<({File file, String modelId})> _resolveModelMetadata({
    void Function(String status, double? fraction)? onStatus,
  }) async {
    final existing = _modelFile;
    if (existing != null && existing.existsSync() && _modelId != null) {
      return (file: existing, modelId: _modelId!);
    }
    onStatus?.call('检查模型文件', null);
    final file = await _modelManager.resolveModelFile();
    if (file == null) {
      final expected = await _modelManager.expectedModelFile();
      throw ModelMissingException(expected.path);
    }
    final modified = file.lastModifiedSync().millisecondsSinceEpoch;
    final sizeBytes = await file.length();
    final id = '${file.path}|$modified|$sizeBytes';
    _modelFile = file;
    _modelId = id;
    return (file: file, modelId: id);
  }

  Future<String> activeModelKey() => _modelManager.activeModelKey();

  Future<File> ensureModel({
    void Function(String status, double? fraction)? onStatus,
  }) async {
    final meta = await _resolveModelMetadata(onStatus: onStatus);
    if (_engine.isLoaded &&
        _loadedSignature == _runtimeConfig.engineSignature &&
        _modelFile?.path == meta.file.path) {
      return meta.file;
    }
    onStatus?.call('加载本地模型', null);
    await _engine.load(
      meta.file,
      config: _runtimeConfig,
      onProgress: (fraction) => onStatus?.call('加载本地模型', fraction),
    );
    _loadedSignature = _runtimeConfig.engineSignature;
    return meta.file;
  }

  void cancelPending({bool abortActive = false}) =>
      _queue.cancelPending(abortActive: abortActive);

  int cancelTasksWhere(
    bool Function({
      required String? key,
      required bool manual,
      required bool isActive,
    })
    predicate,
  ) =>
      _queue.cancelWhere(predicate);

  Future<void> _waitCooldownIfNeeded(
    int cooldownMs,
    bool Function() isCancelled,
  ) async {
    if (cooldownMs <= 0) return;
    final last = _lastInferenceEndedAt;
    if (last == null) return;
    final elapsedMs = _clock().difference(last).inMilliseconds;
    final remainingMs = cooldownMs - elapsedMs;
    if (remainingMs <= 0) return;

    final custom = _customSleeper;
    if (custom != null) {
      await custom(Duration(milliseconds: remainingMs));
      if (isCancelled()) throw const TranslationCancelled();
      return;
    }

    var left = remainingMs;
    while (left > 0) {
      if (isCancelled()) throw const TranslationCancelled();
      final step = left > 50 ? 50 : left;
      await Future<void>.delayed(Duration(milliseconds: step));
      left -= step;
    }
    if (isCancelled()) throw const TranslationCancelled();
  }

  static final RegExp _asciiBoundaryJoinRegex = RegExp(r'^[A-Za-z0-9]$');

  static String joinSentenceTargets(List<String> targets) {
    final nonEmpty = [
      for (final t in targets)
        if (t.trim().isNotEmpty) t.trim(),
    ];
    if (nonEmpty.isEmpty) return '';
    if (nonEmpty.length == 1) return nonEmpty.first;
    final buffer = StringBuffer(nonEmpty.first);
    for (var i = 1; i < nonEmpty.length; i++) {
      final prev = buffer.toString();
      final next = nonEmpty[i];
      final prevChar = prev[prev.length - 1];
      final nextChar = next[0];
      if (_asciiBoundaryJoinRegex.hasMatch(prevChar) &&
          _asciiBoundaryJoinRegex.hasMatch(nextChar)) {
        buffer.write(' ');
      }
      buffer.write(next);
    }
    return buffer.toString();
  }

  Future<List<TranslationBlockResult>> translateBlocks({
    required String bookId,
    required List<String> blocks,
    List<List<EpubInline>>? blockInlines,
    List<ContextSentenceEntry> precedingContext =
        const <ContextSentenceEntry>[],
    List<ContextSentenceEntry> Function()? precedingContextProvider,
    String? cfiStart,
    String? cfiEnd,
    bool force = false,
    TranslationStyle? style,
    String? taskKey,
    bool manual = false,
    void Function(int completed, int total, String status)? onProgress,
    void Function(
      int blockIndex,
      String partialText,
      List<String> sentenceTargets,
      int completedSentences,
      int totalSentences,
    )? onSentenceProgress,
  }) {
    return _queue.runCancellable(
      (isCancelled) => _translateBlocks(
        bookId: bookId,
        blocks: blocks,
        blockInlines: blockInlines,
        precedingContext: precedingContext,
        precedingContextProvider: precedingContextProvider,
        cfiStart: cfiStart,
        cfiEnd: cfiEnd,
        force: force,
        style: style,
        manual: manual,
        isCancelled: isCancelled,
        onProgress: onProgress,
        onSentenceProgress: onSentenceProgress,
      ),
      key: taskKey ?? cfiStart,
      manual: manual,
      onCancelActive: _engine.cancelGeneration,
    );
  }

  /// Retranslates a single sentence [sentenceIndex] inside [blockText] when
  /// interleave sentence mode is active, preserving all sibling sentence targets
  /// and updating the same block translation cache record.
  Future<TranslationBlockResult?> retranslateSingleSentence({
    required String bookId,
    required String blockText,
    required int sentenceIndex,
    required List<String> existingSentenceTargets,
    List<EpubInline>? blockInlines,
    List<ContextSentenceEntry> precedingContext =
        const <ContextSentenceEntry>[],
    List<ContextSentenceEntry> Function()? precedingContextProvider,
    String? cfiStart,
    String? cfiEnd,
    TranslationStyle? style,
    String? taskKey,
  }) {
    return _queue.runCancellable(
      (isCancelled) => _retranslateSingleSentenceImpl(
        bookId: bookId,
        blockText: blockText,
        sentenceIndex: sentenceIndex,
        existingSentenceTargets: existingSentenceTargets,
        blockInlines: blockInlines,
        precedingContext: precedingContext,
        precedingContextProvider: precedingContextProvider,
        cfiStart: cfiStart,
        cfiEnd: cfiEnd,
        style: style,
        isCancelled: isCancelled,
      ),
      key: taskKey ?? '${cfiStart ?? ''}#$sentenceIndex',
      manual: true,
      onCancelActive: _engine.cancelGeneration,
    );
  }

  Future<TranslationBlockResult?> _retranslateSingleSentenceImpl({
    required String bookId,
    required String blockText,
    required int sentenceIndex,
    required List<String> existingSentenceTargets,
    List<EpubInline>? blockInlines,
    List<ContextSentenceEntry> precedingContext =
        const <ContextSentenceEntry>[],
    List<ContextSentenceEntry> Function()? precedingContextProvider,
    String? cfiStart,
    String? cfiEnd,
    TranslationStyle? style,
    required bool Function() isCancelled,
  }) async {
    if (isCancelled()) throw const TranslationCancelled();
    final source = blockText.trim();
    if (source.isEmpty) return null;

    final terms = await _glossary.termsForBook(bookId);
    if (isCancelled()) throw const TranslationCancelled();

    final safeTermCap = SentenceSplitter.effectiveSafeTermLimit(
      _optionsConfig.maxTermsPerSentence,
    );
    final preInlinesAligned = blockInlines != null &&
        blockInlines.isNotEmpty &&
        blockInlines.map((r) => r.text).join() == blockText;
    final fixedOccs = _optionsConfig.sentenceSplitEnabled
        ? fixedTermOccurrencesForText(blockText, terms, _matcher)
        : const <({int start, int end, String termId})>[];
    final preStyleSpans = (_optionsConfig.sentenceSplitEnabled &&
            _optionsConfig.preserveInlineFormatTags &&
            preInlinesAligned)
        ? buildStyleSpansFromInlines(blockInlines)
        : const <({int start, int end, bool italic, bool bold})>[];
    final sentences = _optionsConfig.sentenceSplitEnabled
        ? SentenceSplitter.split(
            blockText,
            mergeMode: _optionsConfig.sentenceMergeMode,
            fixedTermOccurrences: fixedOccs,
            maxTermsPerChunk: safeTermCap,
            styleSpans: preStyleSpans,
          )
        : <SentenceSlice>[
            SentenceSlice(start: 0, end: blockText.length, text: source),
          ];
    if (sentences.length < 2 ||
        sentenceIndex < 0 ||
        sentenceIndex >= sentences.length) {
      final fallback = await _translateBlocks(
        bookId: bookId,
        blocks: <String>[blockText],
        blockInlines: blockInlines == null ? null : <List<EpubInline>>[blockInlines],
        precedingContext: precedingContext,
        precedingContextProvider: precedingContextProvider,
        cfiStart: cfiStart,
        cfiEnd: cfiEnd,
        force: true,
        style: style,
        manual: true,
        isCancelled: isCancelled,
      );
      return fallback.isEmpty ? null : fallback.first;
    }

    final effectiveStyle = style ?? _optionsConfig.translationStyle;
    final meta = await _resolveModelMetadata();
    if (isCancelled()) throw const TranslationCancelled();
    final modelId = meta.modelId;
    final activeModelKey = ModelManager.modelKeyFromPath(meta.file.path);
    final activeProfile = ModelProfile.resolve(
      modelKey: activeModelKey,
      familyOverride: _optionsConfig.familyOverrideForModel(activeModelKey),
    );
    final activeCustomTemplate =
        _optionsConfig.promptTemplateForModel(activeModelKey);

    var effectiveWorldbook = '';
    if (_worldbook != null) {
      final wb = await _worldbook.loadForBook(bookId);
      if (wb.enabledForBook && !wb.isEmpty) {
        effectiveWorldbook = composeWorldbookText(
          collectionText: wb.collectionText,
          bookText: wb.bookText,
          maxChars: fixedWorldbookMaxChars,
        ).text;
      }
    }

    var activePreferences = const <String>[];
    if (_translationPreferences != null) {
      final prefsData = await _translationPreferences.loadForBook(bookId);
      activePreferences = prefsData.composeActive();
    }

    final ctxMode = _optionsConfig.slidingContextMode;
    final maxCtxChars = ctxMode != SlidingContextMode.off
        ? _optionsConfig.slidingContextMaxChars.clamp(
            TranslationOptionsConfig.minSlidingContextMaxChars,
            TranslationOptionsConfig.maxSlidingContextMaxChars,
          )
        : 0;
    ContextSentenceEntry projectContext(ContextSentenceEntry entry) =>
        ContextSentenceEntry(source: entry.source);
    void appendFineContextSentences(
      List<ContextSentenceEntry> target,
      String rawSource,
    ) {
      final trimmed = rawSource.trim();
      if (trimmed.isEmpty) return;
      final fine = SentenceSplitter.splitFineSentences(trimmed);
      if (fine.isEmpty) {
        target.add(ContextSentenceEntry(source: trimmed));
        return;
      }
      for (final slice in fine) {
        final s = slice.text.trim();
        if (s.isNotEmpty) {
          target.add(ContextSentenceEntry(source: s));
        }
      }
    }
    final rawBlockSeed =
        precedingContextProvider?.call() ?? precedingContext;
    final projectedSeed = <ContextSentenceEntry>[];
    for (final c in rawBlockSeed) {
      appendFineContextSentences(projectedSeed, c.source);
    }
    final blockSeedLimited = maxCtxChars > 0
        ? selectContextByCharBudget(projectedSeed, maxChars: maxCtxChars)
        : const <ContextSentenceEntry>[];

    final inlinesAligned = blockInlines != null &&
        blockInlines.isNotEmpty &&
        blockInlines.map((r) => r.text).join() == blockText;

    final sentencePlans = <({
      SentenceSlice slice,
      String taggedText,
      bool hasItalicTags,
      bool hasBoldTags,
      bool invertItalic,
      bool invertBold,
      bool coupledBoldToItalic,
      bool wholeSliceItalic,
      bool wholeSliceBold,
      QuoteContinuationPosition quotePosition,
      List<TermMatch> rawMatches,
      PromptBuildResult prompt,
      List<GlossaryTerm> matchedTerms,
    })>[];
    final blockMatchedMap = <String, GlossaryTerm>{};
    for (var sIdx = 0; sIdx < sentences.length; sIdx++) {
      final slice = sentences[sIdx];
      final sentMatches = _matcher.match(slice.text, terms);
      final quotePos = _optionsConfig.sentenceSplitEnabled
          ? SentenceSplitter.classifyQuotePosition(
              blockText,
              slice.start,
              slice.end,
            )
          : QuoteContinuationPosition.none;
      final tagged = (effectivePreserveInlineFormatTags && inlinesAligned)
          ? injectInlineFormatTags(
              text: blockText,
              inlines: blockInlines,
              sliceStart: slice.start,
              sliceEnd: slice.end,
              matchedTerms: sentMatches,
            )
          : (
              taggedText: slice.text,
              hasItalicTags: false,
              hasBoldTags: false,
              invertItalic: false,
              invertBold: false,
              coupledBoldToItalic: false,
              wholeSliceItalic: false,
              wholeSliceBold: false,
            );
      final sentPrompt = _promptBuilder.build(
        sourceText: tagged.taggedText,
        matches: sentMatches,
        style: effectiveStyle,
        maxTerms: _optionsConfig.maxTermsPerSentence,
        injectTermAttributes: _optionsConfig.injectTermAttributes,
        injectTermNotes: _optionsConfig.injectTermNotes,
        hasItalicTags: tagged.hasItalicTags,
        hasBoldTags: tagged.hasBoldTags,
        worldbookText: effectiveWorldbook,
        worldbookMaxChars: fixedWorldbookMaxChars,
        contextEntries:
            sIdx == 0 ? blockSeedLimited : const <ContextSentenceEntry>[],
        contextMaxChars: maxCtxChars > 0 ? maxCtxChars : PromptBudget.slidingContextMaxChars,
        preferences: activePreferences,
        customPromptTemplate: activeCustomTemplate,
        contextSize: _runtimeConfig.contextSize,
        modelProfile: activeProfile,
      );
      final sentTerms = sentPrompt.matches.map((m) => m.term).toList();
      for (final t in sentTerms) {
        blockMatchedMap.putIfAbsent(t.id, () => t);
      }
      sentencePlans.add((
        slice: slice,
        taggedText: tagged.taggedText,
        hasItalicTags: tagged.hasItalicTags,
        hasBoldTags: tagged.hasBoldTags,
        invertItalic: tagged.invertItalic,
        invertBold: tagged.invertBold,
        coupledBoldToItalic: tagged.coupledBoldToItalic,
        wholeSliceItalic: tagged.wholeSliceItalic,
        wholeSliceBold: tagged.wholeSliceBold,
        quotePosition: quotePos,
        rawMatches: sentMatches,
        prompt: sentPrompt,
        matchedTerms: sentTerms,
      ));
    }

    final matchedTerms = blockMatchedMap.values.toList(growable: false);
    final sourceHash = sha256.convert(utf8.encode(source)).toString();
    final trimmedCustomTemplate = activeCustomTemplate.trim();
    final blockFingerprintRaw = jsonEncode(<String, Object?>{
      'split': _optionsConfig.sentenceSplitEnabled,
      if (_optionsConfig.sentenceSplitEnabled) ...<String, Object?>{
        'merge': _optionsConfig.sentenceMergeMode.id,
        'splitAlgo': 'dp_v2',
        'safeTerms': safeTermCap,
      },
      'tags': effectivePreserveInlineFormatTags,
      if (effectiveWorldbook.isNotEmpty) 'worldbook': effectiveWorldbook,
      if (activePreferences.isNotEmpty) 'preferences': activePreferences,
      if (trimmedCustomTemplate.isNotEmpty) 'template': trimmedCustomTemplate,
      'ctxEnabled': _optionsConfig.slidingContextEnabled,
      'ctxMode': ctxMode.id,
      'ctxMaxChars': maxCtxChars,
      if (blockSeedLimited.isNotEmpty)
        'ctxSeed': [
          for (final c in blockSeedLimited) '${c.source}=>${c.target ?? ''}',
        ],
      if (sentencePlans.any((p) => p.invertItalic))
        'invertItalicMask': [for (final p in sentencePlans) p.invertItalic],
      if (sentencePlans.any((p) => p.invertBold))
        'invertBoldMask': [for (final p in sentencePlans) p.invertBold],
      if (sentencePlans.any((p) => p.coupledBoldToItalic))
        'coupledBoldToItalicMask': [
          for (final p in sentencePlans) p.coupledBoldToItalic,
        ],
      'sentences': [
        for (final sp in sentencePlans) sp.prompt.fingerprint,
      ],
    });
    final glossaryFingerprint =
        sha256.convert(utf8.encode(blockFingerprintRaw)).toString();
    final cacheId = TranslationCacheKey.build(
      bookId: bookId,
      sourceHash: sourceHash,
      glossaryFingerprint: glossaryFingerprint,
      promptVersion: PromptBuilder.promptVersion,
      modelId: modelId,
      styleId: effectiveStyle.id,
    );

    await ensureModel();
    if (isCancelled()) throw const TranslationCancelled();

    final plan = sentencePlans[sentenceIndex];
    final combinedPrior = <ContextSentenceEntry>[
      ...blockSeedLimited,
    ];
    for (var j = 0; j < sentenceIndex; j++) {
      if (j < existingSentenceTargets.length &&
          existingSentenceTargets[j].trim().isNotEmpty) {
        appendFineContextSentences(combinedPrior, sentences[j].text);
      }
    }
    final isQuoteContinuation =
        plan.quotePosition == QuoteContinuationPosition.middleInside ||
        plan.quotePosition == QuoteContinuationPosition.closesOpened;
    final List<ContextSentenceEntry> dynamicContext;
    if (maxCtxChars > 0) {
      dynamicContext = selectContextByCharBudget(
        combinedPrior,
        maxChars: maxCtxChars,
      );
    } else if (isQuoteContinuation &&
        sentenceIndex > 0 &&
        sentenceIndex - 1 < existingSentenceTargets.length &&
        existingSentenceTargets[sentenceIndex - 1].trim().isNotEmpty) {
      dynamicContext = <ContextSentenceEntry>[
        projectContext(
          ContextSentenceEntry(
            source: sentences[sentenceIndex - 1].text,
            target: existingSentenceTargets[sentenceIndex - 1],
          ),
        ),
      ];
    } else {
      dynamicContext = const <ContextSentenceEntry>[];
    }

    final livePrompt = sentenceIndex == 0
        ? plan.prompt
        : _promptBuilder.build(
            sourceText: plan.taggedText,
            matches: plan.rawMatches,
            style: effectiveStyle,
            maxTerms: _optionsConfig.maxTermsPerSentence,
            injectTermAttributes: _optionsConfig.injectTermAttributes,
            injectTermNotes: _optionsConfig.injectTermNotes,
            hasItalicTags: plan.hasItalicTags,
            hasBoldTags: plan.hasBoldTags,
            worldbookText: effectiveWorldbook,
            worldbookMaxChars: fixedWorldbookMaxChars,
            contextEntries: dynamicContext,
            contextMaxChars: maxCtxChars > 0 ? maxCtxChars : PromptBudget.slidingContextMaxChars,
            preferences: activePreferences,
            customPromptTemplate: activeCustomTemplate,
            contextSize: _runtimeConfig.contextSize,
            modelProfile: activeProfile,
          );

    final thermal = await readThermalStatus();
    var effectiveCooldownMs = _runtimeConfig.cooldownMs;
    if (_runtimeConfig.thermalProtection &&
        thermal.level == ThermalLevel.moderate) {
      effectiveCooldownMs = math.max(effectiveCooldownMs * 2, 500);
    }
    await _waitCooldownIfNeeded(effectiveCooldownMs, isCancelled);
    if (isCancelled()) throw const TranslationCancelled();

    void recordSingleDebug({
      required String rawOutput,
      required String finalOutput,
      required int elapsedMs,
      required bool foreignScriptRetried,
      String? retryPromptUser,
      List<String> warnings = const <String>[],
      List<String> repairs = const <String>[],
      String? errorMessage,
    }) {
      final lastRes = _engine.lastInferenceResult;
      final lastParams = _engine.lastSamplingParams;
      _debugLog.add(
        TranslationDebugRecord(
          id: _debugLog.allocateId(),
          timestamp: _clock(),
          bookId: bookId,
          blockKey: cfiStart ?? '',
          sentenceIndex: sentenceIndex,
          sentenceTotal: sentences.length,
          sourceText: plan.slice.text,
          taggedSourceText: plan.taggedText,
          promptUser: livePrompt.user,
          matchedFixedTerms: [
            for (final m in livePrompt.matches)
              if (!m.term.isGuidance) '${m.matchedText} -> ${m.term.target}',
          ],
          matchedGuidanceTerms: [
            for (final m in livePrompt.matches)
              if (m.term.isGuidance) '${m.matchedText}: ${m.term.target}',
          ],
          contextEntries: [
            for (final c in dynamicContext)
              c.target == null || c.target!.trim().isEmpty
                  ? c.source
                  : '${c.source} —— ${c.target}',
          ],
          styleId: effectiveStyle.id,
          temperature: lastParams?.temp ?? _optionsConfig.temperature,
          topP: lastParams?.topP ?? 0.6,
          topK: lastParams?.topK ?? 20,
          penalty: lastParams?.penalty ?? 1.05,
          maxTokens: lastParams?.maxTokens ??
              math.min(1024, math.max(128, _runtimeConfig.contextSize - 256)),
          contextSize: _runtimeConfig.contextSize,
          promptTokens: lastRes?.usage?.promptTokens,
          cachedPromptTokens: lastRes?.usage?.cachedPromptTokens,
          outputTokens: lastRes?.usage?.completionTokens,
          elapsedMs: elapsedMs,
          foreignScriptRetried: foreignScriptRetried,
          retryPromptUser: retryPromptUser,
          rawOutput: rawOutput,
          finalOutput: finalOutput,
          warnings: warnings,
          repairs: repairs,
          errorMessage: errorMessage,
        ),
      );
    }

    late String raw;
    var foreignScriptRetried = false;
    String? retryPromptUsed;
    _engine.clearLastInferenceResult();
    final inferSw = Stopwatch()..start();
    try {
      raw = await _engine
          .translateWithProfile(
            user: livePrompt.user,
            system: livePrompt.system,
            profile: activeProfile,
            tempOverride: _optionsConfig.temperature,
          )
          .timeout(const Duration(seconds: 90));
    } on TimeoutException {
      inferSw.stop();
      recordSingleDebug(
        rawOutput: '',
        finalOutput: '',
        elapsedMs: inferSw.elapsedMilliseconds,
        foreignScriptRetried: false,
        errorMessage: '单句重译超时（90 秒）',
      );
      _engine.cancelGeneration();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      throw TimeoutException('单句重译超时（90 秒）');
    } catch (error) {
      inferSw.stop();
      if (isCancelled()) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        throw const TranslationCancelled();
      }
      recordSingleDebug(
        rawOutput: '',
        finalOutput: '',
        elapsedMs: inferSw.elapsedMilliseconds,
        foreignScriptRetried: false,
        errorMessage: '$error',
      );
      rethrow;
    } finally {
      _lastInferenceEndedAt = _clock();
    }
    if (isCancelled()) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      throw const TranslationCancelled();
    }
    if (raw.trim().isEmpty) {
      inferSw.stop();
      recordSingleDebug(
        rawOutput: raw,
        finalOutput: '',
        elapsedMs: inferSw.elapsedMilliseconds,
        foreignScriptRetried: false,
        errorMessage: '模型返回空译文（第 ${sentenceIndex + 1} 句）。',
      );
      throw StateError('模型返回空译文（第 ${sentenceIndex + 1} 句）。');
    }
    if (hasUnexpectedForeignScript(plan.slice.text, raw)) {
      foreignScriptRetried = true;
      final retryPrompt = _optionsConfig.temperature > 0
          ? livePrompt.user
          : '${livePrompt.user}\n\n注意：仅使用简体中文输出，严禁夹杂任何其他语种文字。';
      retryPromptUsed = retryPrompt;
      try {
        final retried = await _engine
            .translateWithProfile(
              user: retryPrompt,
              system: livePrompt.system,
              profile: activeProfile,
              tempOverride: 0.0,
            )
            .timeout(const Duration(seconds: 90));
        if (isCancelled()) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          throw const TranslationCancelled();
        }
        if (retried.trim().isNotEmpty &&
            (!hasUnexpectedForeignScript(plan.slice.text, retried) ||
                countUnexpectedForeignChars(plan.slice.text, retried) <
                    countUnexpectedForeignChars(plan.slice.text, raw))) {
          raw = retried;
        }
      } catch (error) {
        if (isCancelled() || error is TranslationCancelled) {
          throw const TranslationCancelled();
        }
      } finally {
        _lastInferenceEndedAt = _clock();
      }
    }
    inferSw.stop();

    final variants = await _glossary.variantsForTerms(
      plan.matchedTerms.map((term) => term.id),
    );
    final processed = _postprocessor.apply(
      translated: raw,
      matchedTerms: plan.matchedTerms,
      variantsByTerm: variants,
      expectItalicTags: plan.hasItalicTags,
      expectBoldTags: plan.hasBoldTags,
      invertItalic: plan.invertItalic,
      invertBold: plan.invertBold,
      coupledBoldToItalic: plan.coupledBoldToItalic,
      wholeSliceItalic: plan.wholeSliceItalic,
      wholeSliceBold: plan.wholeSliceBold,
      quotePosition: plan.quotePosition,
      sourceText: plan.slice.text,
      stripThinking: activeProfile.stripThinkingTags,
    );
    final warnings = <String>[
      ...processed.warnings,
      if (hasUnexpectedForeignScript(plan.slice.text, processed.text))
        '检测到异常非中文字符，已尝试低温重译',
    ];
    recordSingleDebug(
      rawOutput: raw,
      finalOutput: processed.text,
      elapsedMs: inferSw.elapsedMilliseconds,
      foreignScriptRetried: foreignScriptRetried,
      retryPromptUser: retryPromptUsed,
      warnings: warnings,
      repairs: [
        for (final r in processed.repairs) '${r.wrongText} -> ${r.correctText}',
      ],
    );

    final updatedSentences = <String>[
      for (var i = 0; i < sentences.length; i++)
        i == sentenceIndex
            ? processed.text
            : (i < existingSentenceTargets.length
                ? existingSentenceTargets[i]
                : ''),
    ];
    final finalText = joinSentenceTargets(updatedSentences);
    await _translations.save(
      id: cacheId,
      bookId: bookId,
      sourceHash: sourceHash,
      sourceText: source,
      targetText: finalText,
      sentenceTargets: updatedSentences,
      cfiStart: cfiStart,
      cfiEnd: cfiEnd,
      paragraphIndex: 0,
      glossaryFingerprint: glossaryFingerprint,
      promptVersion: PromptBuilder.promptVersion,
      modelId: modelId,
      fromCache: false,
    );
    if (processed.repairs.isNotEmpty) {
      await _glossary.recordRepairs(processed.repairs);
    }
    return TranslationBlockResult(
      id: cacheId,
      sourceText: source,
      targetText: finalText,
      matches: matchedTerms,
      repairs: processed.repairs,
      warnings: warnings,
      report: livePrompt.report,
      fromCache: false,
      sentenceTargets: List<String>.unmodifiable(updatedSentences),
    );
  }

  Future<List<TranslationBlockResult>> _translateBlocks({
    required String bookId,
    required List<String> blocks,
    List<List<EpubInline>>? blockInlines,
    List<ContextSentenceEntry> precedingContext =
        const <ContextSentenceEntry>[],
    List<ContextSentenceEntry> Function()? precedingContextProvider,
    String? cfiStart,
    String? cfiEnd,
    bool force = false,
    TranslationStyle? style,
    required bool manual,
    required bool Function() isCancelled,
    void Function(int completed, int total, String status)? onProgress,
    void Function(
      int blockIndex,
      String partialText,
      List<String> sentenceTargets,
      int completedSentences,
      int totalSentences,
    )? onSentenceProgress,
  }) async {
    if (isCancelled()) throw const TranslationCancelled();
    final effectiveStyle = style ?? _optionsConfig.translationStyle;
    final meta = await _resolveModelMetadata(
      onStatus: (status, _) => onProgress?.call(0, blocks.length, status),
    );
    if (isCancelled()) throw const TranslationCancelled();
    final modelId = meta.modelId;
    final activeModelKey = ModelManager.modelKeyFromPath(meta.file.path);
    final activeProfile = ModelProfile.resolve(
      modelKey: activeModelKey,
      familyOverride: _optionsConfig.familyOverrideForModel(activeModelKey),
    );
    final activeCustomTemplate =
        _optionsConfig.promptTemplateForModel(activeModelKey);
    final terms = await _glossary.termsForBook(bookId);

    var effectiveWorldbook = '';
    if (_worldbook != null) {
      final wb = await _worldbook.loadForBook(bookId);
      if (wb.enabledForBook && !wb.isEmpty) {
        effectiveWorldbook = composeWorldbookText(
          collectionText: wb.collectionText,
          bookText: wb.bookText,
          maxChars: fixedWorldbookMaxChars,
        ).text;
      }
    }

    var activePreferences = const <String>[];
    if (_translationPreferences != null) {
      final prefsData = await _translationPreferences.loadForBook(bookId);
      activePreferences = prefsData.composeActive();
    }

    final ctxMode = _optionsConfig.slidingContextMode;
    final maxCtxChars = ctxMode != SlidingContextMode.off
        ? _optionsConfig.slidingContextMaxChars.clamp(
            TranslationOptionsConfig.minSlidingContextMaxChars,
            TranslationOptionsConfig.maxSlidingContextMaxChars,
          )
        : 0;
    ContextSentenceEntry projectContext(ContextSentenceEntry entry) =>
        ContextSentenceEntry(source: entry.source);
    void appendFineContextSentences(
      List<ContextSentenceEntry> target,
      String rawSource,
    ) {
      final trimmed = rawSource.trim();
      if (trimmed.isEmpty) return;
      final fine = SentenceSplitter.splitFineSentences(trimmed);
      if (fine.isEmpty) {
        target.add(ContextSentenceEntry(source: trimmed));
        return;
      }
      for (final slice in fine) {
        final s = slice.text.trim();
        if (s.isNotEmpty) {
          target.add(ContextSentenceEntry(source: s));
        }
      }
    }
    final resolvedPreceding =
        precedingContextProvider?.call() ?? precedingContext;
    final rollingContext = <ContextSentenceEntry>[];
    if (maxCtxChars > 0) {
      for (final c in resolvedPreceding) {
        appendFineContextSentences(rollingContext, c.source);
      }
    }
    const maxRollingSentences = 24;
    void trimRolling() {
      if (rollingContext.length > maxRollingSentences) {
        rollingContext.removeRange(
          0,
          rollingContext.length - maxRollingSentences,
        );
      }
    }
    trimRolling();
    List<ContextSentenceEntry> currentContextSlice() {
      if (maxCtxChars <= 0 || rollingContext.isEmpty) {
        return const <ContextSentenceEntry>[];
      }
      return selectContextByCharBudget(rollingContext, maxChars: maxCtxChars);
    }

    final results = <TranslationBlockResult>[];

    for (var index = 0; index < blocks.length; index++) {
      if (isCancelled()) throw const TranslationCancelled();
      final rawSource = blocks[index];
      final source = rawSource.trim();
      if (source.isEmpty) {
        results.add(
          TranslationBlockResult(
            id: '',
            sourceText: source,
            targetText: '',
            matches: const <GlossaryTerm>[],
            repairs: const <TermRepair>[],
            warnings: const <String>[],
            report: const PromptBudgetReport(
              systemChars: 0,
              sourceChars: 0,
              glossaryChars: 0,
              termCount: 0,
              promptChars: 0,
              truncated: false,
            ),
            fromCache: false,
          ),
        );
        continue;
      }

      onProgress?.call(index, blocks.length, '匹配术语');
      final blockSeedContext = currentContextSlice();
      final inlines = (blockInlines != null && index < blockInlines.length)
          ? blockInlines[index]
          : null;
      final inlinesAligned = inlines != null &&
          inlines.isNotEmpty &&
          inlines.map((r) => r.text).join() == rawSource;

      final safeTermCap = SentenceSplitter.effectiveSafeTermLimit(
        _optionsConfig.maxTermsPerSentence,
      );
      final List<SentenceSlice> sentences;
      if (_optionsConfig.sentenceSplitEnabled) {
        final fixedOccs = fixedTermOccurrencesForText(rawSource, terms, _matcher);
        final styleSpans = (effectivePreserveInlineFormatTags && inlinesAligned)
            ? buildStyleSpansFromInlines(inlines)
            : const <({int start, int end, bool italic, bool bold})>[];
        final split = SentenceSplitter.split(
          rawSource,
          mergeMode: _optionsConfig.sentenceMergeMode,
          fixedTermOccurrences: fixedOccs,
          maxTermsPerChunk: safeTermCap,
          styleSpans: styleSpans,
        );
        sentences = split.isEmpty
            ? <SentenceSlice>[
                SentenceSlice(start: 0, end: rawSource.length, text: rawSource),
              ]
            : split;
      } else {
        final leadTrim = rawSource.indexOf(source);
        final startOffset = leadTrim >= 0 ? leadTrim : 0;
        sentences = <SentenceSlice>[
          SentenceSlice(
            start: startOffset,
            end: startOffset + source.length,
            text: source,
          ),
        ];
      }

      final sentencePlans = <({
        SentenceSlice slice,
        String taggedText,
        bool hasItalicTags,
        bool hasBoldTags,
        bool invertItalic,
        bool invertBold,
        bool coupledBoldToItalic,
        bool wholeSliceItalic,
        bool wholeSliceBold,
        QuoteContinuationPosition quotePosition,
        List<TermMatch> rawMatches,
        PromptBuildResult prompt,
        List<GlossaryTerm> matchedTerms,
      })>[];
      final blockMatchedMap = <String, GlossaryTerm>{};
      var totalSystemChars = 0;
      var totalSourceChars = 0;
      var totalGlossaryChars = 0;
      var totalPromptChars = 0;
      var totalWorldbookChars = 0;
      var totalContextChars = 0;
      var totalGuidanceChars = 0;
      var totalPreferencesChars = 0;
      var maxEstimatedTokens = 0;
      final trimmedSet = <String>{};
      var usedCustomTemplate = false;
      var anyTruncated = false;

      for (var sIdx = 0; sIdx < sentences.length; sIdx++) {
        final slice = sentences[sIdx];
        final sentMatches = _matcher.match(slice.text, terms);
        final quotePos = _optionsConfig.sentenceSplitEnabled
            ? SentenceSplitter.classifyQuotePosition(
                rawSource,
                slice.start,
                slice.end,
              )
            : QuoteContinuationPosition.none;
        final tagged = (effectivePreserveInlineFormatTags && inlinesAligned)
            ? injectInlineFormatTags(
                text: rawSource,
                inlines: inlines,
                sliceStart: slice.start,
                sliceEnd: slice.end,
                matchedTerms: sentMatches,
              )
            : (
                taggedText: slice.text,
                hasItalicTags: false,
                hasBoldTags: false,
                invertItalic: false,
                invertBold: false,
                coupledBoldToItalic: false,
                wholeSliceItalic: false,
                wholeSliceBold: false,
              );
        final sentPrompt = _promptBuilder.build(
          sourceText: tagged.taggedText,
          matches: sentMatches,
          style: effectiveStyle,
          maxTerms: _optionsConfig.maxTermsPerSentence,
          injectTermAttributes: _optionsConfig.injectTermAttributes,
          injectTermNotes: _optionsConfig.injectTermNotes,
          hasItalicTags: tagged.hasItalicTags,
          hasBoldTags: tagged.hasBoldTags,
          worldbookText: effectiveWorldbook,
          worldbookMaxChars: fixedWorldbookMaxChars,
          contextEntries:
              sIdx == 0 ? blockSeedContext : const <ContextSentenceEntry>[],
          contextMaxChars: maxCtxChars > 0 ? maxCtxChars : PromptBudget.slidingContextMaxChars,
          preferences: activePreferences,
          customPromptTemplate: activeCustomTemplate,
          contextSize: _runtimeConfig.contextSize,
          modelProfile: activeProfile,
        );
        final sentTerms = sentPrompt.matches.map((m) => m.term).toList();
        for (final t in sentTerms) {
          blockMatchedMap.putIfAbsent(t.id, () => t);
        }
        totalSystemChars += sentPrompt.report.systemChars;
        totalSourceChars += sentPrompt.report.sourceChars;
        totalGlossaryChars += sentPrompt.report.glossaryChars;
        totalPromptChars += sentPrompt.report.promptChars;
        totalWorldbookChars += sentPrompt.report.worldbookChars;
        totalContextChars += sentPrompt.report.contextChars;
        totalGuidanceChars += sentPrompt.report.guidanceChars;
        totalPreferencesChars += sentPrompt.report.preferencesChars;
        if (sentPrompt.report.estimatedTokens > maxEstimatedTokens) {
          maxEstimatedTokens = sentPrompt.report.estimatedTokens;
        }
        trimmedSet.addAll(sentPrompt.report.trimmedSections);
        if (sentPrompt.report.usedCustomTemplate) usedCustomTemplate = true;
        if (sentPrompt.report.truncated) anyTruncated = true;
        sentencePlans.add((
          slice: slice,
          taggedText: tagged.taggedText,
          hasItalicTags: tagged.hasItalicTags,
          hasBoldTags: tagged.hasBoldTags,
          invertItalic: tagged.invertItalic,
          invertBold: tagged.invertBold,
          coupledBoldToItalic: tagged.coupledBoldToItalic,
          wholeSliceItalic: tagged.wholeSliceItalic,
          wholeSliceBold: tagged.wholeSliceBold,
          quotePosition: quotePos,
          rawMatches: sentMatches,
          prompt: sentPrompt,
          matchedTerms: sentTerms,
        ));
      }

      final matchedTerms = blockMatchedMap.values.toList(growable: false);
      final fixedTermCount = matchedTerms.where((t) => !t.isGuidance).length;
      final guidanceTermCount = matchedTerms.where((t) => t.isGuidance).length;
      final blockReport = PromptBudgetReport(
        systemChars: totalSystemChars,
        sourceChars: totalSourceChars,
        glossaryChars: totalGlossaryChars,
        termCount: fixedTermCount,
        promptChars: totalPromptChars,
        truncated: anyTruncated,
        worldbookChars: totalWorldbookChars,
        contextChars: totalContextChars,
        guidanceCount: guidanceTermCount,
        guidanceChars: totalGuidanceChars,
        preferencesChars: totalPreferencesChars,
        estimatedTokens: maxEstimatedTokens,
        contextSize: _runtimeConfig.contextSize,
        trimmedSections: List<String>.unmodifiable(trimmedSet),
        usedCustomTemplate: usedCustomTemplate,
      );
      final variants = await _glossary.variantsForTerms(
        matchedTerms.map((term) => term.id),
      );

      final sourceHash = sha256.convert(utf8.encode(source)).toString();
      final trimmedCustomTemplate = activeCustomTemplate.trim();
      final blockFingerprintRaw = jsonEncode(<String, Object?>{
        'split': _optionsConfig.sentenceSplitEnabled,
        if (_optionsConfig.sentenceSplitEnabled) ...<String, Object?>{
          'merge': _optionsConfig.sentenceMergeMode.id,
          'splitAlgo': 'dp_v2',
          'safeTerms': safeTermCap,
        },
        'tags': effectivePreserveInlineFormatTags,
        if (effectiveWorldbook.isNotEmpty) 'worldbook': effectiveWorldbook,
        if (activePreferences.isNotEmpty) 'preferences': activePreferences,
        if (trimmedCustomTemplate.isNotEmpty) 'template': trimmedCustomTemplate,
        'ctxEnabled': _optionsConfig.slidingContextEnabled,
        'ctxMode': ctxMode.id,
        'ctxMaxChars': maxCtxChars,
        if (blockSeedContext.isNotEmpty)
          'ctxSeed': [
            for (final c in blockSeedContext) '${c.source}=>${c.target ?? ''}',
          ],
        if (sentencePlans.any((p) => p.invertItalic))
          'invertItalicMask': [for (final p in sentencePlans) p.invertItalic],
        if (sentencePlans.any((p) => p.invertBold))
          'invertBoldMask': [for (final p in sentencePlans) p.invertBold],
        if (sentencePlans.any((p) => p.coupledBoldToItalic))
          'coupledBoldToItalicMask': [
            for (final p in sentencePlans) p.coupledBoldToItalic,
          ],
        'sentences': [
          for (final sp in sentencePlans) sp.prompt.fingerprint,
        ],
      });
      final glossaryFingerprint =
          sha256.convert(utf8.encode(blockFingerprintRaw)).toString();
      final cacheId = TranslationCacheKey.build(
        bookId: bookId,
        sourceHash: sourceHash,
        glossaryFingerprint: glossaryFingerprint,
        promptVersion: PromptBuilder.promptVersion,
        modelId: modelId,
        styleId: effectiveStyle.id,
      );

      if (!force) {
        final cached = await _translations.byId(cacheId);
        if (cached != null && cached.targetText.trim().isNotEmpty) {
          final decodedSents =
              TranslationRepository.decodeSentenceTargets(
                cached.sentenceTargets,
              ) ??
              const <String>[];
          if (maxCtxChars > 0) {
            appendFineContextSentences(rollingContext, source);
            trimRolling();
          }
          results.add(
            TranslationBlockResult(
              id: cacheId,
              sourceText: source,
              targetText: cached.targetText,
              matches: matchedTerms,
              repairs: const <TermRepair>[],
              warnings: const <String>[],
              report: blockReport,
              fromCache: true,
              sentenceTargets: decodedSents,
            ),
          );
          onProgress?.call(index + 1, blocks.length, '缓存命中');
          continue;
        }
      }

      if (!manual && (_appBackgrounded || _autoTranslationPaused)) {
        throw const TranslationCancelled();
      }
      if (!manual) {
        await _yieldIfUiScrolling(isCancelled);
      }
      if (_runtimeConfig.loadPolicy == ModelLoadPolicy.manual && !isModelLoaded) {
        if (!manual) throw const TranslationCancelled();
        throw const ModelNotLoadedException();
      }

      await ensureModel(
        onStatus: (status, _) => onProgress?.call(index, blocks.length, status),
      );
      if (isCancelled()) throw const TranslationCancelled();

      final sentenceTargets = <String>[];
      final blockRepairs = <TermRepair>[];
      final blockWarnings = <String>[];
      var livePromptChars = 0;
      var liveContextChars = 0;
      var liveMaxEstimatedTokens = 0;
      final liveTrimmedSet = <String>{...trimmedSet};
      var liveTruncated = anyTruncated;
      ContextSentenceEntry? quotePrevEntry;

      for (var sIdx = 0; sIdx < sentencePlans.length; sIdx++) {
        if (isCancelled()) throw const TranslationCancelled();
        final plan = sentencePlans[sIdx];
        final isQuoteContinuation =
            plan.quotePosition == QuoteContinuationPosition.middleInside ||
            plan.quotePosition == QuoteContinuationPosition.closesOpened;
        final List<ContextSentenceEntry> liveContextUsed = sIdx == 0
            ? blockSeedContext
            : (maxCtxChars > 0
                  ? currentContextSlice()
                  : ((isQuoteContinuation && quotePrevEntry != null)
                        ? <ContextSentenceEntry>[quotePrevEntry]
                        : const <ContextSentenceEntry>[]));
        final PromptBuildResult livePrompt;
        if (sIdx == 0 ||
            (maxCtxChars <= 0 &&
                (!isQuoteContinuation || quotePrevEntry == null))) {
          livePrompt = plan.prompt;
        } else {
          livePrompt = _promptBuilder.build(
            sourceText: plan.taggedText,
            matches: plan.rawMatches,
            style: effectiveStyle,
            maxTerms: _optionsConfig.maxTermsPerSentence,
            injectTermAttributes: _optionsConfig.injectTermAttributes,
            injectTermNotes: _optionsConfig.injectTermNotes,
            hasItalicTags: plan.hasItalicTags,
            hasBoldTags: plan.hasBoldTags,
            worldbookText: effectiveWorldbook,
            worldbookMaxChars: fixedWorldbookMaxChars,
            contextEntries: liveContextUsed,
            contextMaxChars: maxCtxChars > 0 ? maxCtxChars : PromptBudget.slidingContextMaxChars,
            preferences: activePreferences,
            customPromptTemplate: activeCustomTemplate,
            contextSize: _runtimeConfig.contextSize,
            modelProfile: activeProfile,
          );
        }
        livePromptChars += livePrompt.report.promptChars;
        liveContextChars += livePrompt.report.contextChars;
        if (livePrompt.report.estimatedTokens > liveMaxEstimatedTokens) {
          liveMaxEstimatedTokens = livePrompt.report.estimatedTokens;
        }
        liveTrimmedSet.addAll(livePrompt.report.trimmedSections);
        if (livePrompt.report.truncated) liveTruncated = true;

        final thermal = await readThermalStatus();
        if (_runtimeConfig.thermalProtection &&
            thermal.level.index >= ThermalLevel.severe.index &&
            !manual) {
          throw ThermalThrottledException(thermal);
        }

        var effectiveCooldownMs = _runtimeConfig.cooldownMs;
        if (_runtimeConfig.thermalProtection &&
            thermal.level == ThermalLevel.moderate) {
          effectiveCooldownMs = math.max(effectiveCooldownMs * 2, 500);
        }
        await _waitCooldownIfNeeded(effectiveCooldownMs, isCancelled);
        if (isCancelled()) throw const TranslationCancelled();

        onProgress?.call(
          index,
          blocks.length,
          sentencePlans.length > 1
              ? '本地推理 (${sIdx + 1}/${sentencePlans.length})'
              : '本地推理',
        );
        void recordDebug({
          required String rawOutput,
          required String finalOutput,
          required int elapsedMs,
          required bool foreignScriptRetried,
          String? retryPromptUser,
          List<String> warnings = const <String>[],
          List<String> repairs = const <String>[],
          String? errorMessage,
        }) {
          final lastRes = _engine.lastInferenceResult;
          final lastParams = _engine.lastSamplingParams;
          _debugLog.add(
            TranslationDebugRecord(
              id: _debugLog.allocateId(),
              timestamp: _clock(),
              bookId: bookId,
              blockKey: cfiStart ?? '',
              sentenceIndex: sIdx,
              sentenceTotal: sentencePlans.length,
              sourceText: plan.slice.text,
              taggedSourceText: plan.taggedText,
              promptUser: livePrompt.user,
              matchedFixedTerms: [
                for (final m in livePrompt.matches)
                  if (!m.term.isGuidance)
                    '${m.matchedText} -> ${m.term.target}',
              ],
              matchedGuidanceTerms: [
                for (final m in livePrompt.matches)
                  if (m.term.isGuidance) '${m.matchedText}: ${m.term.target}',
              ],
              contextEntries: [
                for (final c in liveContextUsed)
                  c.target == null || c.target!.trim().isEmpty
                      ? c.source
                      : '${c.source} —— ${c.target}',
              ],
              styleId: effectiveStyle.id,
              temperature: lastParams?.temp ?? _optionsConfig.temperature,
              topP: lastParams?.topP ?? 0.6,
              topK: lastParams?.topK ?? 20,
              penalty: lastParams?.penalty ?? 1.05,
              maxTokens: lastParams?.maxTokens ??
                  math.min(
                    1024,
                    math.max(128, _runtimeConfig.contextSize - 256),
                  ),
              contextSize: _runtimeConfig.contextSize,
              promptTokens: lastRes?.usage?.promptTokens,
              cachedPromptTokens: lastRes?.usage?.cachedPromptTokens,
              outputTokens: lastRes?.usage?.completionTokens,
              elapsedMs: elapsedMs,
              foreignScriptRetried: foreignScriptRetried,
              retryPromptUser: retryPromptUser,
              rawOutput: rawOutput,
              finalOutput: finalOutput,
              warnings: warnings,
              repairs: repairs,
              errorMessage: errorMessage,
            ),
          );
        }

        late String raw;
        var foreignScriptRetried = false;
        String? retryPromptUsed;
        _engine.clearLastInferenceResult();
        final inferSw = Stopwatch()..start();
        try {
          raw = await _engine
              .translateWithProfile(
                user: livePrompt.user,
                system: livePrompt.system,
                profile: activeProfile,
                tempOverride: _optionsConfig.temperature,
              )
              .timeout(
                const Duration(seconds: 90),
              );
        } on TimeoutException {
          inferSw.stop();
          recordDebug(
            rawOutput: '',
            finalOutput: '',
            elapsedMs: inferSw.elapsedMilliseconds,
            foreignScriptRetried: false,
            errorMessage: '单段翻译超时（90 秒）',
          );
          // 让底层生成停止，避免下一段与旧生成并发使用同一引擎。
          _engine.cancelGeneration();
          await Future<void>.delayed(const Duration(milliseconds: 300));
          throw TimeoutException('单段翻译超时（90 秒）');
        } catch (error) {
          inferSw.stop();
          if (isCancelled()) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            throw const TranslationCancelled();
          }
          recordDebug(
            rawOutput: '',
            finalOutput: '',
            elapsedMs: inferSw.elapsedMilliseconds,
            foreignScriptRetried: false,
            errorMessage: '$error',
          );
          rethrow;
        } finally {
          _lastInferenceEndedAt = _clock();
        }
        if (isCancelled()) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          throw const TranslationCancelled();
        }
        if (raw.trim().isEmpty) {
          inferSw.stop();
          recordDebug(
            rawOutput: raw,
            finalOutput: '',
            elapsedMs: inferSw.elapsedMilliseconds,
            foreignScriptRetried: false,
            errorMessage: '模型返回空译文（第 ${index + 1} 段）。',
          );
          throw StateError('模型返回空译文（第 ${index + 1} 段）。');
        }
        if (hasUnexpectedForeignScript(plan.slice.text, raw)) {
          foreignScriptRetried = true;
          final retryPrompt = _optionsConfig.temperature > 0
              ? livePrompt.user
              : '${livePrompt.user}\n\n注意：仅使用简体中文输出，严禁夹杂任何其他语种文字。';
          retryPromptUsed = retryPrompt;
          try {
            final retried = await _engine
                .translateWithProfile(
                  user: retryPrompt,
                  system: livePrompt.system,
                  profile: activeProfile,
                  tempOverride: 0.0,
                )
                .timeout(const Duration(seconds: 90));
            if (isCancelled()) {
              await Future<void>.delayed(const Duration(milliseconds: 120));
              throw const TranslationCancelled();
            }
            if (retried.trim().isNotEmpty &&
                (!hasUnexpectedForeignScript(plan.slice.text, retried) ||
                    countUnexpectedForeignChars(plan.slice.text, retried) <
                        countUnexpectedForeignChars(plan.slice.text, raw))) {
              raw = retried;
            }
          } catch (error) {
            if (isCancelled() || error is TranslationCancelled) {
              throw const TranslationCancelled();
            }
          } finally {
            _lastInferenceEndedAt = _clock();
          }
        }
        inferSw.stop();
        final processed = _postprocessor.apply(
          translated: raw,
          matchedTerms: plan.matchedTerms,
          variantsByTerm: variants,
          expectItalicTags: plan.hasItalicTags,
          expectBoldTags: plan.hasBoldTags,
          invertItalic: plan.invertItalic,
          invertBold: plan.invertBold,
          coupledBoldToItalic: plan.coupledBoldToItalic,
          wholeSliceItalic: plan.wholeSliceItalic,
          wholeSliceBold: plan.wholeSliceBold,
          quotePosition: plan.quotePosition,
          sourceText: plan.slice.text,
          stripThinking: activeProfile.stripThinkingTags,
        );
        final sentWarnings = <String>[
          ...processed.warnings,
          if (hasUnexpectedForeignScript(plan.slice.text, processed.text))
            '检测到异常非中文字符，已尝试低温重译',
        ];
        recordDebug(
          rawOutput: raw,
          finalOutput: processed.text,
          elapsedMs: inferSw.elapsedMilliseconds,
          foreignScriptRetried: foreignScriptRetried,
          retryPromptUser: retryPromptUsed,
          warnings: sentWarnings,
          repairs: [
            for (final r in processed.repairs)
              '${r.wrongText} -> ${r.correctText}',
          ],
        );
        sentenceTargets.add(processed.text);
        blockRepairs.addAll(processed.repairs);
        blockWarnings.addAll(sentWarnings);

        final ctxEntry = projectContext(
          ContextSentenceEntry(
            source: plan.slice.text,
            target: processed.text,
          ),
        );
        if (plan.quotePosition == QuoteContinuationPosition.opensUnclosed ||
            plan.quotePosition == QuoteContinuationPosition.middleInside) {
          quotePrevEntry = ctxEntry;
        } else {
          quotePrevEntry = null;
        }
        if (maxCtxChars > 0) {
          appendFineContextSentences(rollingContext, plan.slice.text);
          trimRolling();
        }

        if (onSentenceProgress != null) {
          final partial = joinSentenceTargets(sentenceTargets);
          onSentenceProgress(
            index,
            partial,
            List<String>.unmodifiable(sentenceTargets),
            sIdx + 1,
            sentencePlans.length,
          );
        }
      }

      final finalReport = PromptBudgetReport(
        systemChars: totalSystemChars,
        sourceChars: totalSourceChars,
        glossaryChars: totalGlossaryChars,
        termCount: fixedTermCount,
        promptChars: livePromptChars,
        truncated: liveTruncated,
        worldbookChars: totalWorldbookChars,
        contextChars: liveContextChars,
        guidanceCount: guidanceTermCount,
        guidanceChars: totalGuidanceChars,
        preferencesChars: totalPreferencesChars,
        estimatedTokens: liveMaxEstimatedTokens,
        contextSize: _runtimeConfig.contextSize,
        trimmedSections: List<String>.unmodifiable(liveTrimmedSet),
        usedCustomTemplate: usedCustomTemplate,
      );

      final finalText = joinSentenceTargets(sentenceTargets);
      final persistSentences =
          sentenceTargets.length > 1 ? sentenceTargets : null;
      await _translations.save(
        id: cacheId,
        bookId: bookId,
        sourceHash: sourceHash,
        sourceText: source,
        targetText: finalText,
        sentenceTargets: persistSentences,
        cfiStart: cfiStart,
        cfiEnd: cfiEnd,
        paragraphIndex: index,
        glossaryFingerprint: glossaryFingerprint,
        promptVersion: PromptBuilder.promptVersion,
        modelId: modelId,
        fromCache: false,
      );
      if (blockRepairs.isNotEmpty) {
        await _glossary.recordRepairs(blockRepairs);
      }
      results.add(
        TranslationBlockResult(
          id: cacheId,
          sourceText: source,
          targetText: finalText,
          matches: matchedTerms,
          repairs: blockRepairs,
          warnings: blockWarnings,
          report: finalReport,
          fromCache: false,
          sentenceTargets: persistSentences == null
              ? const <String>[]
              : List<String>.unmodifiable(persistSentences),
        ),
      );
      onProgress?.call(index + 1, blocks.length, '已完成');
    }

    return results;
  }

  Future<void> clearBookCache(String bookId) =>
      _translations.clearBook(bookId);

  Future<void> clearAllCache() => _translations.clearAll();

  Future<void> dispose() async {
    _idleUnloadTimer?.cancel();
    _idleUnloadTimer = null;
    _scrollResumeTimer?.cancel();
    _scrollResumeTimer = null;
    _uiScrolling = false;
    await _engine.dispose();
    if (_ownsDebugLog) {
      _debugLog.dispose();
    }
  }
}
