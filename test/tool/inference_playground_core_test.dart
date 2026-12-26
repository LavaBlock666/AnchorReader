import 'dart:convert';

import 'package:anchor_reader/domain/glossary/glossary_codec.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_xlsx_codec.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_budget.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_debug_log.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_preference.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:anchor_reader/domain/translation/worldbook_config.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/playground/playground_core.dart';
import '../../tool/playground/playground_presets.dart';
import '../../tool/playground/playground_web_ui.dart';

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

    test('imports AnchorReader .xlsx workbook including aliases, variants, group, scope, caseSensitive, active, attributes, guidance, and Sheet 2 extras', () {
      final now = DateTime.utc(2026, 12, 25);
      final terms = [
        GlossaryTerm(
          id: 't1',
          bookId: 'b1',
          collectionId: null,
          source: 'Rowan',
          target: '花楸',
          typeKey: 'character',
          typeLabel: '角色名',
          mode: GlossaryTermMode.fixed,
          groupName: '雷族',
          note: '草药师',
          priority: 10,
          active: false,
          caseSensitive: true,
          attributes: const {'gender': '母猫'},
          sourceAliases: const ['Rowanpaw'],
          variants: const ['洛温', '罗温'],
          createdAt: now,
          updatedAt: now,
        ),
        GlossaryTerm(
          id: 't2',
          bookId: null,
          collectionId: 'col_1',
          source: 'Clan',
          target: '作群体译“全族”，作组织译“部族”',
          typeKey: 'organization',
          typeLabel: '组织',
          mode: GlossaryTermMode.guidance,
          groupName: '设定',
          note: '多义词',
          priority: 5,
          active: true,
          caseSensitive: true,
          attributes: const {},
          createdAt: now,
          updatedAt: now,
        ),
      ];
      final bytes = encodeGlossaryXlsx(
        terms,
        settings: const GlossaryBookSettingsSnapshot(),
        extras: const GlossaryExtrasSnapshot(
          worldbook: WorldbookData(
            collectionText: '合集设定',
            bookText: '本书设定',
            enabledForBook: false,
          ),
          preferences: [
            GlossaryPreferenceRecord(
              scope: TranslationPreferenceScope.book,
              enabled: true,
              text: '保持对话口语化',
            ),
            GlossaryPreferenceRecord(
              scope: TranslationPreferenceScope.book,
              enabled: false,
              text: '停用偏好不应导入',
            ),
          ],
        ),
      );

      final imported = importGlossaryFromXlsxBytes(bytes);
      expect(imported.entries, hasLength(2));
      final first = imported.entries[0];
      expect(first.source, 'Rowan');
      expect(first.target, '花楸');
      expect(first.typeKey, 'character');
      expect(first.typeLabel, '角色名');
      expect(first.sourceAliases, const ['Rowanpaw']);
      expect(first.variants, const ['洛温', '罗温']);
      expect(first.groupName, '雷族');
      expect(first.scope, GlossaryScope.book);
      expect(first.caseSensitive, isTrue);
      expect(first.active, isFalse);
      expect(first.note, '草药师');
      expect(first.attributes['gender'], '母猫');

      final second = imported.entries[1];
      expect(second.mode, GlossaryTermMode.guidance);
      expect(second.groupName, '设定');
      expect(second.scope, GlossaryScope.collection);
      expect(second.toGlossaryTerm().collectionId, 'playground_collection');
      expect(second.toGlossaryTerm().bookId, isNull);
      expect(second.toGlossaryTerm().groupName, '设定');

      expect(imported.withAliasesCount, 1);
      expect(imported.withVariantsCount, 1);
      expect(imported.withAttributesCount, 1);
      expect(imported.guidanceCount, 1);
      expect(imported.inactiveCount, 1);
      expect(imported.hasExtras, isTrue);
      expect(imported.worldbookEnabled, isFalse);
      expect(imported.worldbook, contains('合集设定'));
      expect(imported.worldbook, contains('本书设定'));
      expect(imported.preferences, const ['保持对话口语化']);

      // Merge respects caseSensitive (Clan vs clan stay distinct)
      final merged = mergePlaygroundGlossary(
        const [
          PlaygroundGlossaryEntry(
            id: 'old_upper',
            source: 'Clan',
            target: '旧部族',
            caseSensitive: true,
            mode: GlossaryTermMode.guidance,
          ),
          PlaygroundGlossaryEntry(
            id: 'old_lower',
            source: 'clan',
            target: '小写氏族',
            caseSensitive: true,
            mode: GlossaryTermMode.guidance,
          ),
        ],
        [second],
      );
      expect(merged, hasLength(2));
      expect(merged[0].target, '作群体译“全族”，作组织译“部族”');
      expect(merged[1].target, '小写氏族');

      // JSON round-trip preserves groupName and scope
      final rt = PlaygroundGlossaryEntry.fromJson(
        jsonDecode(jsonEncode(second.toJson())),
      );
      expect(rt.groupName, '设定');
      expect(rt.scope, GlossaryScope.collection);
    });

    test('convertInputMarkupToWire converts custom shorthand to corner-bracket wire markers', () {
      // Default Markdown shorthand
      final md1 = convertInputMarkupToWire(
        'She *really* warned **StarClan** and ***both***!',
        InputMarkupConfig.defaults,
      );
      expect(md1.text, 'She 「really」 warned 『StarClan』 and 『「both」』!');
      expect(md1.convertedItalic, isTrue);
      expect(md1.convertedBold, isTrue);

      // Nested bold wrapping italic
      final nested = convertInputMarkupToWire(
        '**bold *both* bold** and 2 * 3 = 6',
        InputMarkupConfig.defaults,
      );
      expect(nested.text, '『bold 「both」 bold』 and 2 * 3 = 6');

      // Custom symmetric shorthand (% / $)
      final customSym = convertInputMarkupToWire(
        'I %never% warned \$them\$.',
        const InputMarkupConfig(
          italicOpen: '%',
          italicClose: '%',
          boldOpen: r'$',
          boldClose: r'$',
        ),
      );
      expect(customSym.text, 'I 「never」 warned 『them』.');

      // Custom asymmetric shorthand ([i]...[/i] / [b]...[/b])
      final customAsym = convertInputMarkupToWire(
        'I [i]never[/i] warned [b]Cedar[/b].',
        const InputMarkupConfig(
          italicOpen: '[i]',
          italicClose: '[/i]',
          boldOpen: '[b]',
          boldClose: '[/b]',
        ),
      );
      expect(customAsym.text, 'I 「never」 warned 『Cedar』.');

      // HTML shorthand converted to single-token wire markers
      final html = convertInputMarkupToWire(
        'I <i>never</i> warned <b>Cedar</b>.',
        const InputMarkupConfig(
          italicOpen: '<i>',
          italicClose: '</i>',
          boldOpen: '<b>',
          boldClose: '</b>',
        ),
      );
      expect(html.text, 'I 「never」 warned 『Cedar』.');

      // Disabled leaves input untouched
      final disabled = convertInputMarkupToWire(
        'She *really* knew.',
        const InputMarkupConfig(enabled: false),
      );
      expect(disabled.text, 'She *really* knew.');
      expect(disabled.convertedItalic, isFalse);

      // End-to-end preview converts shorthand, matches glossary, and adds tagClause
      const cfg = PlaygroundSessionConfig(
        glossary: [
          PlaygroundGlossaryEntry(id: 'g1', source: 'Cedar', target: '雪松'),
        ],
      );
      final preview = buildPlaygroundPreview(
        cfg,
        testCase: const PlaygroundCase(
          id: 'im1',
          label: 'shorthand',
          source: 'She *really* warned **Cedar**!',
        ),
      );
      expect(preview.sourceText, 'She 「really」 warned 『Cedar』!');
      expect(preview.promptUser, contains('She 「really」 warned 『Cedar』!'));
      expect(preview.promptUser, contains('原文中的「」和『』为格式分隔符'));
      expect(preview.matchedFixedTerms, const ['Cedar → 雪松']);

      // Round-trip preserves inputMarkup
      final customCfg = cfg.copyWith(
        inputMarkup: const InputMarkupConfig(
          enabled: true,
          italicOpen: '[i]',
          italicClose: '[/i]',
          boldOpen: '[b]',
          boldClose: '[/b]',
        ),
      );
      final decoded = PlaygroundSessionConfig.fromJson(
        jsonDecode(jsonEncode(customCfg.toJson())),
      );
      expect(decoded.inputMarkup, customCfg.inputMarkup);
    });

    test('playground preview detects corner-bracket wire markers for prompt tagClause', () {
      const cfg = PlaygroundSessionConfig();
      const tc = PlaygroundCase(
        id: 'wire1',
        label: 'corner wire',
        source: 'I 「never」 wanted to hurt 『you』!',
        invertItalic: true,
      );
      final preview = buildPlaygroundPreview(cfg, testCase: tc);
      expect(preview.promptUser, contains('原文中的「」和『』为格式分隔符'));
    });

    test('PlaygroundCase expectedOutput and reviewNote round-trip cleanly into PlaygroundRunResult', () {
      const tc = PlaygroundCase(
        id: 'ev1',
        label: 'eval case',
        source: 'She glanced across the frozen creek.',
        expectedOutput: '她望向结冰的小溪对岸。',
        reviewNote: '检查代词与语气',
      );
      final roundTripped = PlaygroundCase.fromJson(
        jsonDecode(jsonEncode(tc.toJson())),
      );
      expect(roundTripped.expectedOutput, '她望向结冰的小溪对岸。');
      expect(roundTripped.reviewNote, '检查代词与语气');

      final res = PlaygroundRunResult(
        caseId: tc.id,
        label: tc.label,
        group: '',
        sourceText: tc.source,
        promptUser: 'prompt',
        rawOutput: '她瞥过冰冻的小溪。',
        finalOutput: '她瞥过冰冻的小溪。',
        expectedOutput: tc.expectedOutput,
        reviewNote: tc.reviewNote,
        repairs: const [],
        warnings: const [],
        promptTokens: 40,
        cachedPromptTokens: 0,
        outputTokens: 12,
        elapsedMs: 1200,
        foreignScriptRetried: false,
        backendLabel: 'CPU',
        effectiveContextSize: 2048,
        matchedFixedTerms: const [],
        matchedGuidanceTerms: const [],
        report: const PromptBudgetReport(
          systemChars: 0,
          sourceChars: 34,
          glossaryChars: 0,
          termCount: 0,
          promptChars: 6,
          truncated: false,
        ),
      );
      final j = res.toJson();
      expect(j['expectedOutput'], '她望向结冰的小溪对岸。');
      expect(j['reviewNote'], '检查代词与语气');
    });

    test('buildCompactEvalResultsJson omits glossary dump and keeps per-case context/source/output/expected', () {
      final cfg = PlaygroundSessionConfig(
        modelPath: 'models/Hy-MT3-1.8B-Q8_0.gguf',
        worldbook: '示例世界书',
        preferences: const ['偏好 A'],
        glossary: const [
          PlaygroundGlossaryEntry(id: 'g1', source: 'Cedar', target: '雪松'),
          PlaygroundGlossaryEntry(id: 'g2', source: 'Rowan', target: '花楸'),
        ],
        cases: const [
          PlaygroundCase(
            id: 'c1',
            label: 'case 1',
            source: 'She *never* looked back.',
            contextEntries: [ContextSentenceEntry(source: 'Rain fell heavily.')],
            expectedOutput: '她<i>从未</i>回头。',
            reviewNote: '检查斜体',
          ),
        ],
      );
      final payload = buildCompactEvalResultsJson(
        cfg: cfg,
        rawResults: const [
          {
            'caseId': 'c1',
            'label': 'case 1',
            'sourceText': 'She 「never」 looked back.',
            'promptUser': 'VERY LONG PROMPT THAT SHOULD NOT BE SAVED',
            'rawOutput': '她从未回头。',
            'finalOutput': '她从未回头。',
            'matchedFixedTerms': ['Cedar → 雪松'],
            'elapsedMs': 1234,
            'promptTokens': 88,
            'cachedPromptTokens': 2,
            'outputTokens': 10,
          },
        ],
        rawBaseline: const {
          'c1': {'finalOutput': '旧版译文'},
        },
      );

      expect(payload['type'], 'playground_eval_results_v2');
      expect(payload.containsKey('config'), isFalse);
      final summary = payload['summary'] as Map<String, Object?>;
      expect(summary['glossaryCount'], 2);
      expect(summary.containsKey('glossary'), isFalse);
      final item = (payload['items'] as List).single as Map<String, Object?>;
      expect(item['context'], const ['Rain fell heavily.']);
      expect(item['source'], 'She *never* looked back.');
      expect(item['wireSource'], 'She 「never」 looked back.');
      expect(item['output'], '她从未回头。');
      expect(item.containsKey('rawOutput'), isFalse);
      expect(item.containsKey('promptUser'), isFalse);
      expect(item['expected'], '她<i>从未</i>回头。');
      expect(item['reviewNote'], '检查斜体');
      expect(item['baselineOutput'], '旧版译文');
      expect(item['metrics'], {'ms': 1234, 'in': 88, 'cache': 2, 'out': 10});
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

  group('Split simulator, lookahead, and reading notes import', () {
    test('splitPlaygroundSource toggles off / app_current / term_capped / no_isolation with maxTermsPerChunk', () {
      const source =
          'Alden met Bram by the gate. Cora greeted Dain near the wall. '
          'Elin called Finn from the tower. Gwen watched Hale by the well.';
      const terms = <PlaygroundGlossaryEntry>[
        PlaygroundGlossaryEntry(id: 't1', source: 'Alden', target: '奥登'),
        PlaygroundGlossaryEntry(id: 't2', source: 'Bram', target: '布拉姆'),
        PlaygroundGlossaryEntry(id: 't3', source: 'Cora', target: '科拉'),
        PlaygroundGlossaryEntry(id: 't4', source: 'Dain', target: '戴恩'),
        PlaygroundGlossaryEntry(id: 't5', source: 'Elin', target: '艾琳'),
        PlaygroundGlossaryEntry(id: 't6', source: 'Finn', target: '芬恩'),
        PlaygroundGlossaryEntry(id: 't7', source: 'Gwen', target: '格温'),
        PlaygroundGlossaryEntry(id: 't8', source: 'Hale', target: '黑尔'),
      ];
      const base = PlaygroundSessionConfig(glossary: terms);

      final off = splitPlaygroundSource(source, base);
      expect(off, hasLength(1));

      final appCurrent = splitPlaygroundSource(
        source,
        base.copyWith(splitConfig: const PlaygroundSplitConfig(mode: 'app_current')),
      );
      expect(appCurrent, hasLength(2));

      final cap4 = splitPlaygroundSource(
        source,
        base.copyWith(
          splitConfig: const PlaygroundSplitConfig(
            mode: 'term_capped',
            targetMergeChars: 180,
            maxSentenceChars: 320,
            maxTermsPerChunk: 4,
          ),
        ),
      );
      expect(cap4, hasLength(2));

      final noIsolation = splitPlaygroundSource(
        source,
        base.copyWith(
          splitConfig: const PlaygroundSplitConfig(
            mode: 'no_isolation',
            targetMergeChars: 500,
            maxSentenceChars: 600,
            maxTermsPerChunk: 0,
          ),
        ),
      );
      expect(noIsolation, hasLength(1));
    });

    test('buildPlaygroundPreview injects lookahead according to mode', () {
      const tcNoPrev = PlaygroundCase(
        id: 'c1',
        label: '章首',
        source: 'They waited.',
        nextContext: 'The door burst open.',
      );
      const tcWithPrev = PlaygroundCase(
        id: 'c2',
        label: '章中',
        source: 'They waited.',
        contextEntries: <ContextSentenceEntry>[
          ContextSentenceEntry(source: 'Silence filled the hall.'),
        ],
        nextContext: 'The door burst open.',
      );

      const fallbackCfg = PlaygroundSessionConfig(
        lookaheadConfig: PlaygroundLookaheadConfig(
          mode: 'fallback_when_no_prev',
        ),
      );
      final fallbackNoPrev = buildPlaygroundPreview(fallbackCfg, testCase: tcNoPrev);
      expect(fallbackNoPrev.promptUser, contains('后文参考'));
      expect(fallbackNoPrev.promptUser, contains('The door burst open.'));

      final fallbackWithPrev = buildPlaygroundPreview(fallbackCfg, testCase: tcWithPrev);
      expect(fallbackWithPrev.promptUser, isNot(contains('后文参考')));

      const alwaysCfg = PlaygroundSessionConfig(
        lookaheadConfig: PlaygroundLookaheadConfig(mode: 'always'),
      );
      final alwaysWithPrev = buildPlaygroundPreview(alwaysCfg, testCase: tcWithPrev);
      expect(alwaysWithPrev.promptUser, contains('后文参考'));
    });

    test('importCasesFromReadingNotesText parses plain-text notes into cases', () {
      const raw = '''
2026-12-26 18:00:00
天蓝
原文：“They paused at the door.”
笔记：“章首缺前文”

2026-12-26
“Only highlight.”
“”
''';
      final cases = importCasesFromReadingNotesText(raw);
      expect(cases, hasLength(2));
      expect(cases[0].source, 'They paused at the door.');
      expect(cases[0].reviewNote, '章首缺前文');
      expect(cases[1].source, 'Only highlight.');
      expect(cases[1].reviewNote, isEmpty);
    });

    test('buildSplitPlaygroundPreview, splitCases round-trip, and 2-tab web UI', () {
      const splitCase = PlaygroundCase(
        id: 'sp1',
        label: '拆句测试段',
        source:
            'Alden met Bram. Cora greeted Dain. Elin called Finn. Gwen saw Hale.',
      );
      const terms = <PlaygroundGlossaryEntry>[
        PlaygroundGlossaryEntry(id: 't1', source: 'Alden', target: '奥登'),
        PlaygroundGlossaryEntry(id: 't2', source: 'Bram', target: '布拉姆'),
        PlaygroundGlossaryEntry(id: 't3', source: 'Cora', target: '科拉'),
        PlaygroundGlossaryEntry(id: 't4', source: 'Dain', target: '戴恩'),
        PlaygroundGlossaryEntry(id: 't5', source: 'Elin', target: '艾琳'),
        PlaygroundGlossaryEntry(id: 't6', source: 'Finn', target: '芬恩'),
        PlaygroundGlossaryEntry(id: 't7', source: 'Gwen', target: '格温'),
        PlaygroundGlossaryEntry(id: 't8', source: 'Hale', target: '黑尔'),
      ];
      const cfg = PlaygroundSessionConfig(
        glossary: terms,
        splitConfig: PlaygroundSplitConfig(
          mode: 'term_capped',
          targetMergeChars: 180,
          maxSentenceChars: 320,
          maxTermsPerChunk: 6,
        ),
        splitCases: <PlaygroundCase>[splitCase],
      );

      final reparsed = PlaygroundSessionConfig.fromJson(cfg.toJson());
      expect(reparsed.splitCases, hasLength(1));
      expect(reparsed.splitCases.single.id, 'sp1');
      expect(reparsed.splitConfig.maxTermsPerChunk, 6);

      final report = buildSplitPlaygroundPreview(cfg, splitCase: splitCase);
      final active = report['active'] as Map<String, Object?>;
      expect(active['count'], 2);
      expect(active['maxTermsPerChunk'], 6);
      final comparisons = report['comparisons'] as List<Map<String, Object?>>;
      expect(comparisons, hasLength(7));
      expect(comparisons.first['label'], '现行 (安全上限6+目标180)');
      expect(comparisons.last['label'], '整段不拆');

      final html = buildPlaygroundHtml();
      expect(html, contains('翻译测试'));
      expect(html, contains('拆句测试'));
      expect(html, contains('id="paneSplit"'));
      expect(html, contains('id="splitMaxTerms"'));
      expect(html, contains('/api/split_preview'));
    });

    test('buildPlaygroundPreview converts literal HTML <i>/<b> tags and auto-folds compound inverted markup', () {
      const cfg = PlaygroundSessionConfig(
        glossary: <PlaygroundGlossaryEntry>[
          PlaygroundGlossaryEntry(
            id: 't1',
            source: 'junior scholar',
            target: '初级学者',
            active: true,
          ),
        ],
      );
      const tc = PlaygroundCase(
        id: 'inv1',
        label: '反相斜体',
        source: "<i>Isn't she a</i> junior <i>scholar now?</i>",
      );
      final preview = buildPlaygroundPreview(cfg, testCase: tc);
      expect(preview.effectiveInvertItalic, isTrue);
      expect(preview.sourceText, "Isn't she a 「junior」 scholar now?");

      const tcCompound = PlaygroundCase(
        id: 'inv2',
        label: '复合粗斜体',
        source: "<b><i>Isn't she a</i></b> junior <b><i>scholar now?</i></b>",
      );
      final compoundPreview = buildPlaygroundPreview(cfg, testCase: tcCompound);
      expect(compoundPreview.effectiveInvertItalic, isTrue);
      expect(compoundPreview.effectiveInvertBold, isTrue);
      expect(compoundPreview.effectiveCoupledBoldToItalic, isTrue);
      expect(compoundPreview.sourceText, "Isn't she a 「junior」 scholar now?");
    });
  });
}
