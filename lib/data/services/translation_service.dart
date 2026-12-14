// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_matcher.dart';
import '../../domain/reader/epub_document.dart';
import '../../domain/translation/inline_format_tags.dart';
import '../../domain/translation/model_runtime_config.dart';
import '../../domain/translation/prompt_budget.dart';
import '../../domain/translation/prompt_builder.dart';
import '../../domain/translation/sentence_splitter.dart';
import '../../domain/translation/translation_cache_key.dart';
import '../../domain/translation/translation_options_config.dart';
import '../../domain/translation/translation_postprocessor.dart';
import '../../domain/translation/translation_result.dart';
import '../../domain/translation/translation_style.dart';
import '../../domain/translation/worldbook_config.dart';
import '../repositories/glossary_repository.dart';
import '../repositories/translation_repository.dart';
import '../repositories/worldbook_repository.dart';
import 'llama_translation_engine.dart';
import 'model_manager.dart';
import 'system_status_service.dart';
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
    TermMatcher? matcher,
    PromptBuilder? promptBuilder,
    TranslationPostprocessor? postprocessor,
    SystemStatusService? systemStatusService,
    ModelRuntimeConfig? initialRuntimeConfig,
    TranslationOptionsConfig? initialOptionsConfig,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleeper,
  }) : _modelManager = modelManager,
       _glossary = glossary,
       _translations = translations,
       _worldbook = worldbook,
       _engine = engine,
       _matcher = matcher ?? TermMatcher(),
       _promptBuilder = promptBuilder ?? PromptBuilder(),
       _postprocessor = postprocessor ?? TranslationPostprocessor(),
       _systemStatusService = systemStatusService ?? const SystemStatusService(),
       _runtimeConfig = initialRuntimeConfig ?? ModelRuntimeConfig.defaults,
       _optionsConfig = initialOptionsConfig ?? TranslationOptionsConfig.defaults,
       _clock = clock ?? DateTime.now,
       _customSleeper = sleeper;

  final ModelManager _modelManager;
  final GlossaryRepository _glossary;
  final TranslationRepository _translations;
  final WorldbookRepository? _worldbook;
  final LlamaTranslationEngine _engine;
  final TermMatcher _matcher;
  final PromptBuilder _promptBuilder;
  final TranslationPostprocessor _postprocessor;
  final SystemStatusService _systemStatusService;
  final DateTime Function() _clock;
  final Future<void> Function(Duration)? _customSleeper;

  final TranslationQueue _queue = TranslationQueue();

  ModelRuntimeConfig _runtimeConfig;
  TranslationOptionsConfig _optionsConfig;
  File? _modelFile;
  String? _modelId;
  String? _loadedSignature;

  int _activeReaderCount = 0;
  Timer? _idleUnloadTimer;
  bool _appBackgrounded = false;
  DateTime? _lastInferenceEndedAt;
  ThermalSnapshot? _cachedThermal;
  DateTime? _cachedThermalAt;

  bool get isModelLoaded => _engine.isLoaded;
  ModelRuntimeConfig get runtimeConfig => _runtimeConfig;
  TranslationOptionsConfig get optionsConfig => _optionsConfig;
  bool get isAppBackgrounded => _appBackgrounded;
  LlamaTranslationEngine get engine => _engine;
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

  void updateOptionsConfig(TranslationOptionsConfig next) {
    _optionsConfig = next;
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
    String? cfiStart,
    String? cfiEnd,
    bool force = false,
    TranslationStyle style = TranslationStyle.literary,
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

  Future<List<TranslationBlockResult>> _translateBlocks({
    required String bookId,
    required List<String> blocks,
    List<List<EpubInline>>? blockInlines,
    List<ContextSentenceEntry> precedingContext =
        const <ContextSentenceEntry>[],
    String? cfiStart,
    String? cfiEnd,
    bool force = false,
    TranslationStyle style = TranslationStyle.literary,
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
    final meta = await _resolveModelMetadata(
      onStatus: (status, _) => onProgress?.call(0, blocks.length, status),
    );
    if (isCancelled()) throw const TranslationCancelled();
    final modelId = meta.modelId;
    final terms = await _glossary.termsForBook(bookId);

    var effectiveWorldbook = '';
    if (_worldbook != null) {
      final wb = await _worldbook.loadForBook(bookId);
      if (wb.enabledForBook && !wb.isEmpty) {
        effectiveWorldbook = composeWorldbookText(
          collectionText: wb.collectionText,
          bookText: wb.bookText,
          maxChars: _optionsConfig.worldbookMaxChars,
        ).text;
      }
    }

    final maxCtx = _optionsConfig.slidingContextEnabled
        ? _optionsConfig.slidingContextSentences.clamp(
            TranslationOptionsConfig.minSlidingContextSentences,
            TranslationOptionsConfig.maxSlidingContextSentences,
          )
        : 0;
    final rollingContext = <ContextSentenceEntry>[
      if (maxCtx > 0) ...precedingContext,
    ];
    List<ContextSentenceEntry> currentContextSlice() {
      if (maxCtx <= 0 || rollingContext.isEmpty) {
        return const <ContextSentenceEntry>[];
      }
      final start = math.max(0, rollingContext.length - maxCtx);
      return rollingContext.sublist(start);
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

      final List<SentenceSlice> sentences;
      if (_optionsConfig.sentenceSplitEnabled) {
        final split = SentenceSplitter.split(rawSource);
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
      var usedCustomTemplate = false;
      var anyTruncated = false;

      for (var sIdx = 0; sIdx < sentences.length; sIdx++) {
        final slice = sentences[sIdx];
        final sentMatches = _matcher.match(slice.text, terms);
        final tagged = (_optionsConfig.preserveInlineFormatTags && inlinesAligned)
            ? injectInlineFormatTags(
                text: rawSource,
                inlines: inlines,
                sliceStart: slice.start,
                sliceEnd: slice.end,
              )
            : (
                taggedText: slice.text,
                hasItalicTags: false,
                hasBoldTags: false,
              );
        final sentPrompt = _promptBuilder.build(
          sourceText: tagged.taggedText,
          matches: sentMatches,
          style: style,
          maxTerms: _optionsConfig.maxTermsPerSentence,
          injectTermAttributes: _optionsConfig.injectTermAttributes,
          injectTermNotes: _optionsConfig.injectTermNotes,
          hasItalicTags: tagged.hasItalicTags,
          hasBoldTags: tagged.hasBoldTags,
          worldbookText: effectiveWorldbook,
          worldbookMaxChars: _optionsConfig.worldbookMaxChars,
          contextEntries:
              sIdx == 0 ? blockSeedContext : const <ContextSentenceEntry>[],
          customPromptTemplate: _optionsConfig.customPromptTemplate,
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
        if (sentPrompt.report.usedCustomTemplate) usedCustomTemplate = true;
        if (sentPrompt.report.truncated) anyTruncated = true;
        sentencePlans.add((
          slice: slice,
          taggedText: tagged.taggedText,
          hasItalicTags: tagged.hasItalicTags,
          hasBoldTags: tagged.hasBoldTags,
          rawMatches: sentMatches,
          prompt: sentPrompt,
          matchedTerms: sentTerms,
        ));
      }

      final matchedTerms = blockMatchedMap.values.toList(growable: false);
      final blockReport = PromptBudgetReport(
        systemChars: totalSystemChars,
        sourceChars: totalSourceChars,
        glossaryChars: totalGlossaryChars,
        termCount: matchedTerms.length,
        promptChars: totalPromptChars,
        truncated: anyTruncated,
        worldbookChars: totalWorldbookChars,
        contextChars: totalContextChars,
        usedCustomTemplate: usedCustomTemplate,
      );
      final variants = await _glossary.variantsForTerms(
        matchedTerms.map((term) => term.id),
      );

      final sourceHash = sha256.convert(utf8.encode(source)).toString();
      final trimmedCustomTemplate = _optionsConfig.customPromptTemplate.trim();
      final blockFingerprintRaw = jsonEncode(<String, Object?>{
        'split': _optionsConfig.sentenceSplitEnabled,
        'tags': _optionsConfig.preserveInlineFormatTags,
        if (effectiveWorldbook.isNotEmpty) 'worldbook': effectiveWorldbook,
        if (trimmedCustomTemplate.isNotEmpty) 'template': trimmedCustomTemplate,
        'ctxEnabled': _optionsConfig.slidingContextEnabled,
        'ctxN': maxCtx,
        if (blockSeedContext.isNotEmpty)
          'ctxSeed': [
            for (final c in blockSeedContext) '${c.source}=>${c.target ?? ''}',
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
        styleId: style.id,
      );

      if (!force) {
        final cached = await _translations.byId(cacheId);
        if (cached != null && cached.targetText.trim().isNotEmpty) {
          final decodedSents =
              TranslationRepository.decodeSentenceTargets(
                cached.sentenceTargets,
              ) ??
              const <String>[];
          if (maxCtx > 0) {
            if (decodedSents.length == sentences.length) {
              for (var sIdx = 0; sIdx < sentences.length; sIdx++) {
                rollingContext.add(
                  ContextSentenceEntry(
                    source: sentences[sIdx].text,
                    target: decodedSents[sIdx],
                  ),
                );
              }
            } else {
              rollingContext.add(
                ContextSentenceEntry(
                  source: source,
                  target: cached.targetText,
                ),
              );
            }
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

      if (!manual && _appBackgrounded) {
        throw const TranslationCancelled();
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
      var liveTruncated = anyTruncated;

      for (var sIdx = 0; sIdx < sentencePlans.length; sIdx++) {
        if (isCancelled()) throw const TranslationCancelled();
        final plan = sentencePlans[sIdx];
        final PromptBuildResult livePrompt;
        if (sIdx == 0 || maxCtx <= 0) {
          livePrompt = plan.prompt;
        } else {
          livePrompt = _promptBuilder.build(
            sourceText: plan.taggedText,
            matches: plan.rawMatches,
            style: style,
            maxTerms: _optionsConfig.maxTermsPerSentence,
            injectTermAttributes: _optionsConfig.injectTermAttributes,
            injectTermNotes: _optionsConfig.injectTermNotes,
            hasItalicTags: plan.hasItalicTags,
            hasBoldTags: plan.hasBoldTags,
            worldbookText: effectiveWorldbook,
            worldbookMaxChars: _optionsConfig.worldbookMaxChars,
            contextEntries: currentContextSlice(),
            customPromptTemplate: _optionsConfig.customPromptTemplate,
          );
        }
        livePromptChars += livePrompt.report.promptChars;
        liveContextChars += livePrompt.report.contextChars;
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
        late final String raw;
        try {
          raw = await _engine.translate(user: livePrompt.user).timeout(
            const Duration(seconds: 90),
          );
        } on TimeoutException {
          // 让底层生成停止，避免下一段与旧生成并发使用同一引擎。
          _engine.cancelGeneration();
          await Future<void>.delayed(const Duration(milliseconds: 300));
          throw TimeoutException('单段翻译超时（90 秒）');
        } catch (error) {
          if (isCancelled()) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            throw const TranslationCancelled();
          }
          rethrow;
        } finally {
          _lastInferenceEndedAt = _clock();
        }
        if (isCancelled()) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          throw const TranslationCancelled();
        }
        if (raw.trim().isEmpty) {
          throw StateError('模型返回空译文（第 ${index + 1} 段）。');
        }
        final processed = _postprocessor.apply(
          translated: raw,
          matchedTerms: plan.matchedTerms,
          variantsByTerm: variants,
          expectItalicTags: plan.hasItalicTags,
          expectBoldTags: plan.hasBoldTags,
        );
        sentenceTargets.add(processed.text);
        blockRepairs.addAll(processed.repairs);
        blockWarnings.addAll(processed.warnings);

        if (maxCtx > 0) {
          rollingContext.add(
            ContextSentenceEntry(
              source: plan.slice.text,
              target: processed.text,
            ),
          );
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
        termCount: matchedTerms.length,
        promptChars: livePromptChars,
        truncated: liveTruncated,
        worldbookChars: totalWorldbookChars,
        contextChars: liveContextChars,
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
    await _engine.dispose();
  }
}
