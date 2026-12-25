import 'dart:convert';

import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_debug_log.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/playground/playground_core.dart';
import '../tool/playground/playground_presets.dart';

void main() {
  group('PlaygroundSessionConfig parity & interop', () {
    test('round-trips ModelRuntimeConfig and TranslationOptionsConfig identically', () {
      final original = PlaygroundSessionConfig(
        modelPath: 'models/Hy-MT3-1.8B-Q8_0.gguf',
        runtimeConfig: ModelRuntimeConfig.defaults.copyWith(
          preset: TranslationPerformancePreset.performance,
          threads: 4,
          contextSize: 4096,
          batchSize: 256,
          experimentalVulkanGpu: true,
        ),
        translationOptions: TranslationOptionsConfig.defaults.copyWith(
          translationStyleId: 'colloquial',
          injectTermAttributes: true,
          injectTermNotes: true,
          maxTermsPerSentence: 16,
          slidingContextMode: SlidingContextMode.sourceOnly,
          slidingContextSentences: 3,
          customPromptTemplate: '测试模板：\n{{source}}',
        ),
        sampling: const SamplingConfig(
          temp: 0.3,
          topP: 0.7,
          topK: 30,
          penalty: 1.08,
          maxTokens: 512,
        ),
        worldbook: '示例世界观设定',
        preferences: const ['偏好一', '偏好二'],
        glossary: const [
          PlaygroundGlossaryEntry(
            id: 'g1',
            source: 'Cedar',
            target: '雪松',
            mode: GlossaryTermMode.fixed,
            attributes: {'gender': '公猫'},
          ),
        ],
      );

      final roundTripped = PlaygroundSessionConfig.fromJson(
        jsonDecode(jsonEncode(original.toJson())),
      );
      expect(roundTripped.runtimeConfig, original.runtimeConfig);
      expect(roundTripped.translationOptions, original.translationOptions);
      expect(roundTripped.sampling.temp, closeTo(0.3, 1e-9));
      expect(roundTripped.sampling.topK, 30);
      expect(roundTripped.worldbook, '示例世界观设定');
      expect(roundTripped.preferences, const ['偏好一', '偏好二']);
      expect(roundTripped.glossary.single.source, 'Cedar');

      final exported = exportAppCompatibleBundle(original);
      final parsedRuntime = ModelRuntimeConfig.parse(
        jsonEncode(exported['modelRuntimeConfig']),
      );
      final parsedOptions = TranslationOptionsConfig.parse(
        jsonEncode(exported['translationOptionsConfig']),
      );
      expect(parsedRuntime, original.runtimeConfig);
      expect(parsedOptions, original.translationOptions);
      expect(exported['customPromptTemplate'], '测试模板：\n{{source}}');
    });

    test('importFromAppDebugJson restores TranslationDebugRecord payload', () {
      final record = TranslationDebugRecord(
        id: 42,
        timestamp: DateTime.utc(2026, 12, 25, 10, 0),
        bookId: 'book_1',
        blockKey: 'c0_b12',
        sentenceIndex: 0,
        sentenceTotal: 2,
        sourceText: 'He whispered across the stream.',
        taggedSourceText: 'He <i>whispered</i> across the stream.',
        promptUser: '将以下文本翻译为中文：\nHe <i>whispered</i> across the stream.',
        matchedFixedTerms: const ['Cedar → 雪松'],
        matchedGuidanceTerms: const [],
        contextEntries: const ['Prev line one —— 前一句译文'],
        styleId: 'formal',
        temperature: 0.2,
        topP: 0.65,
        topK: 25,
        penalty: 1.04,
        maxTokens: 512,
        contextSize: 3072,
        elapsedMs: 1850,
        rawOutput: '他低声说道。',
        finalOutput: '他低声说道。',
      );

      final imported = importFromAppDebugJson(record.toPrettyJson());
      expect(imported.runtimeConfig.contextSize, 3072);
      expect(imported.translationOptions.translationStyleId, 'formal');
      expect(imported.sampling.temp, closeTo(0.2, 1e-9));
      expect(imported.sampling.topP, closeTo(0.65, 1e-9));
      expect(imported.sampling.topK, 25);
      expect(imported.sampling.penalty, closeTo(1.04, 1e-9));
      expect(imported.sampling.maxTokens, 512);
      expect(imported.rawPromptMode, isTrue);
      expect(imported.rawPromptText, record.promptUser);
      expect(imported.contextEntries.single.source, 'Prev line one');
      expect(imported.contextEntries.single.target, '前一句译文');
      expect(imported.cases.single.expectItalic, isTrue);
      expect(imported.cases.single.expectBold, isFalse);
    });

    test('buildPlaygroundPreview matches PromptBuilder.build exactly', () {
      final entry = const PlaygroundGlossaryEntry(
        id: 'c1',
        source: 'Rowan',
        target: '花楸',
        attributes: {'gender': '母猫'},
      );
      final cfg = PlaygroundSessionConfig(
        runtimeConfig: ModelRuntimeConfig.defaults.copyWith(contextSize: 2048),
        translationOptions: TranslationOptionsConfig.defaults.copyWith(
          translationStyleId: 'literary',
          injectTermAttributes: true,
          slidingContextMode: SlidingContextMode.sourceOnly,
        ),
        worldbook: '森林背景',
        preferences: const ['保持叙述节奏'],
        glossary: [entry],
      );
      final tc = const PlaygroundCase(
        id: 'p1',
        label: 'match',
        source: 'Rowan stepped softly onto the wet moss.',
        contextEntries: [ContextSentenceEntry(source: 'Rain tapped the pines.')],
      );

      final preview = buildPlaygroundPreview(cfg, testCase: tc);
      final direct = PromptBuilder().build(
        sourceText: tc.source,
        matches: TermMatcher().match(tc.source, [entry.toGlossaryTerm()]),
        style: TranslationStyle.literary,
        injectTermAttributes: true,
        worldbookText: '森林背景',
        contextEntries: const [
          ContextSentenceEntry(source: 'Rain tapped the pines.'),
        ],
        preferences: const ['保持叙述节奏'],
        contextSize: 2048,
      );

      expect(preview.promptUser, direct.user);
      expect(preview.matchedFixedTerms, const ['Rowan → 花楸']);
    });

    test('all synthetic P3.6-C presets build valid non-empty prompts without errors', () {
      for (final id in availablePresetIds) {
        final cfg = buildPreset(id);
        expect(cfg.cases, isNotEmpty, reason: 'Preset $id should have cases');
        for (final tc in cfg.cases) {
          final preview = buildPlaygroundPreview(cfg, testCase: tc);
          expect(preview.promptUser, isNotEmpty, reason: '${tc.id} prompt empty');
          expect(
            preview.report.trimmedSections,
            isEmpty,
            reason: '${tc.id} unexpectedly trimmed: ${preview.report.trimmedSections}',
          );
        }
      }
    });
  });
}
