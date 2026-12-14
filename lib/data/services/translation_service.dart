// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_matcher.dart';
import '../../domain/translation/prompt_budget.dart';
import '../../domain/translation/translation_cache_key.dart';
import '../../domain/translation/prompt_builder.dart';
import '../../domain/translation/translation_style.dart';
import '../../domain/translation/translation_postprocessor.dart';
import '../../domain/translation/translation_result.dart';
import '../repositories/glossary_repository.dart';
import '../repositories/translation_repository.dart';
import 'llama_translation_engine.dart';
import 'model_manager.dart';
import 'translation_queue.dart';

class ModelMissingException implements Exception {
  const ModelMissingException(this.expectedPath);

  final String expectedPath;

  @override
  String toString() =>
      '未找到模型文件。\n请把 Hy-MT3-1.8B-Q8_0.gguf 放到：\n$expectedPath';
}

class TranslationService {
  TranslationService({
    required ModelManager modelManager,
    required GlossaryRepository glossary,
    required TranslationRepository translations,
    required LlamaTranslationEngine engine,
    TermMatcher? matcher,
    PromptBuilder? promptBuilder,
    TranslationPostprocessor? postprocessor,
  }) : _modelManager = modelManager,
       _glossary = glossary,
       _translations = translations,
       _engine = engine,
       _matcher = matcher ?? TermMatcher(),
       _promptBuilder = promptBuilder ?? PromptBuilder(),
       _postprocessor = postprocessor ?? TranslationPostprocessor();

  final ModelManager _modelManager;
  final GlossaryRepository _glossary;
  final TranslationRepository _translations;
  final LlamaTranslationEngine _engine;
  final TermMatcher _matcher;
  final PromptBuilder _promptBuilder;
  final TranslationPostprocessor _postprocessor;

  final TranslationQueue _queue = TranslationQueue();

  File? _modelFile;
  String? _modelId;

  bool get isModelLoaded => _engine.isLoaded;

  Future<File> ensureModel({
    void Function(String status, double? fraction)? onStatus,
  }) async {
    final existing = _modelFile;
    if (existing != null && _engine.isLoaded) return existing;

    onStatus?.call('检查模型文件', null);
    final file = await _modelManager.resolveModelFile();
    if (file == null) {
      final expected = await _modelManager.expectedModelFile();
      throw ModelMissingException(expected.path);
    }
    onStatus?.call('加载本地模型', null);
    await _engine.load(
      file,
      onProgress: (fraction) => onStatus?.call('加载本地模型', fraction),
    );
    _modelFile = file;
    final modified = file.lastModifiedSync().millisecondsSinceEpoch;
    final sizeBytes = await file.length();
    _modelId = '${file.path}|$modified|$sizeBytes';
    return file;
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

  Future<List<TranslationBlockResult>> translateBlocks({
    required String bookId,
    required List<String> blocks,
    String? cfiStart,
    String? cfiEnd,
    bool force = false,
    TranslationStyle style = TranslationStyle.literary,
    String? taskKey,
    bool manual = false,
    void Function(int completed, int total, String status)? onProgress,
  }) {
    return _queue.runCancellable(
      (isCancelled) => _translateBlocks(
        bookId: bookId,
        blocks: blocks,
        cfiStart: cfiStart,
        cfiEnd: cfiEnd,
        force: force,
        style: style,
        isCancelled: isCancelled,
        onProgress: onProgress,
      ),
      key: taskKey ?? cfiStart,
      manual: manual,
      onCancelActive: _engine.cancelGeneration,
    );
  }

  Future<List<TranslationBlockResult>> _translateBlocks({
    required String bookId,
    required List<String> blocks,
    String? cfiStart,
    String? cfiEnd,
    bool force = false,
    TranslationStyle style = TranslationStyle.literary,
    required bool Function() isCancelled,
    void Function(int completed, int total, String status)? onProgress,
  }) async {
    if (isCancelled()) throw const TranslationCancelled();
    final model = await ensureModel(
      onStatus: (status, _) => onProgress?.call(0, blocks.length, status),
    );
    if (isCancelled()) throw const TranslationCancelled();
    final modelId = _modelId ?? '${await model.length()}';
    final terms = await _glossary.termsForBook(bookId);
    final results = <TranslationBlockResult>[];

    for (var index = 0; index < blocks.length; index++) {
      if (isCancelled()) throw const TranslationCancelled();
      final source = blocks[index].trim();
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
      final matches = _matcher.match(source, terms);
      final prompt = _promptBuilder.build(
        sourceText: source,
        matches: matches,
        style: style,
      );
      final matchedTerms = prompt.matches.map((m) => m.term).toList();
      final variants = await _glossary.variantsForTerms(
        matchedTerms.map((term) => term.id),
      );

      final sourceHash = sha256.convert(utf8.encode(source)).toString();
      final glossaryFingerprint = sha256
          .convert(utf8.encode(prompt.fingerprint))
          .toString();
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
          results.add(
            TranslationBlockResult(
              id: cacheId,
              sourceText: source,
              targetText: cached.targetText,
              matches: matchedTerms,
              repairs: const <TermRepair>[],
              warnings: const <String>[],
              report: prompt.report,
              fromCache: true,
              userEdited: cached.userEdited,
            ),
          );
          onProgress?.call(index + 1, blocks.length, '缓存命中');
          continue;
        }
      }

      onProgress?.call(index, blocks.length, '本地推理');
      late final String raw;
      try {
        raw = await _engine.translate(user: prompt.user).timeout(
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
        matchedTerms: matchedTerms,
        variantsByTerm: variants,
      );
      await _translations.save(
        id: cacheId,
        bookId: bookId,
        sourceHash: sourceHash,
        sourceText: source,
        targetText: processed.text,
        cfiStart: cfiStart,
        cfiEnd: cfiEnd,
        paragraphIndex: index,
        glossaryFingerprint: glossaryFingerprint,
        promptVersion: PromptBuilder.promptVersion,
        modelId: modelId,
        fromCache: false,
      );
      if (processed.repairs.isNotEmpty) {
        await _glossary.recordRepairs(processed.repairs);
      }
      results.add(
        TranslationBlockResult(
          id: cacheId,
          sourceText: source,
          targetText: processed.text,
          matches: matchedTerms,
          repairs: processed.repairs,
          warnings: processed.warnings,
          report: prompt.report,
          fromCache: false,
        ),
      );
      onProgress?.call(index + 1, blocks.length, '已完成');
    }

    return results;
  }

  /// Saves a user-edited translation. The cache id is stable for the same
  /// source, glossary, model and style, so the edit is returned on next lookup.
  Future<void> saveUserEdit({
    required String translationId,
    required String targetText,
  }) async {
    final clean = targetText.trim();
    if (translationId.isEmpty || clean.isEmpty) return;
    await _translations.saveUserEdit(translationId, clean);
  }

  Future<void> clearBookCache(String bookId) =>
      _translations.clearBook(bookId);

  Future<void> clearAllCache() => _translations.clearAll();

  Future<void> dispose() => _engine.dispose();
}
