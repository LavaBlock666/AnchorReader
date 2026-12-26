import 'dart:async';
import 'dart:io';

import 'package:anchor_reader/app/palette.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_queue.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/reader/translation/auto_translate_scope.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/translation/translation_rich_text.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/translation/inline_format_tags.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_budget.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqlite3/sqlite3.dart' as sq;

GlossaryTerm _makeTerm({
  required String id,
  required String source,
  required String target,
  String typeKey = 'character',
  int priority = 0,
  Map<String, String> attributes = const <String, String>{},
  String note = '',
  bool active = true,
  List<String> aliases = const <String>[],
}) {
  final now = DateTime(2026, 12, 14);
  return GlossaryTerm(
    id: id,
    bookId: 'book-p26',
    collectionId: null,
    source: source,
    target: target,
    typeKey: typeKey,
    typeLabel: termTypeLabelFor(typeKey),
    note: note,
    priority: priority,
    active: active,
    caseSensitive: false,
    attributes: attributes,
    sourceAliases: aliases,
    createdAt: now,
    updatedAt: now,
  );
}

class _FakeModelManager extends ModelManager {
  _FakeModelManager(super.db, this._file);

  final File _file;

  @override
  Future<File?> resolveModelFile() async => _file;

  @override
  Future<File> expectedModelFile() async => _file;
}

class _SequenceEngine extends LlamaTranslationEngine {
  _SequenceEngine(this.handler);

  final Future<String> Function(int callIndex, String prompt) handler;
  bool _loaded = false;
  int loadCount = 0;
  int translateCount = 0;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    loadCount++;
    _loaded = true;
  }

  @override
  Future<String> translate({required String user, double temp = 0.0}) async {
    final idx = translateCount++;
    return handler(idx, user);
  }

  @override
  Future<void> dispose() async {
    _loaded = false;
  }
}

class _MutableThermalService extends SystemStatusService {
  ThermalSnapshot snapshot = const ThermalSnapshot(
    level: ThermalLevel.none,
    batteryTempC: 30.0,
  );

  @override
  Future<ThermalSnapshot> readThermalStatus() async => snapshot;
}

void main() {
  group('P2.6 SentenceSplitter', () {
    test('preserves abbreviations, decimals, ellipses, and dialogue attribution', () {
      const sample =
          '  Dr. J. K. Smith arrived from the U.S.A. at 3.14 p.m. on Tuesday! '
          '“Wait . . . really?” she whispered. “Never again!” She bolted.  ';
      final slices = SentenceSplitter.split(sample, mergeMode: SentenceMergeMode.fine);

      expect(slices.length, 4);
      expect(
        slices[0].text,
        'Dr. J. K. Smith arrived from the U.S.A. at 3.14 p.m. on Tuesday!',
      );
      expect(slices[1].text, '“Wait . . . really?” she whispered.');
      expect(slices[2].text, '“Never again!”');
      expect(slices[3].text, 'She bolted.');
      for (final s in slices) {
        expect(sample.substring(s.start, s.end), s.text);
      }
    });

    test('merges tiny fragments and splits overly long compound sentences cleanly', () {
      const tinySample = 'Ok. Then Frostpaw stepped slowly toward the dark reeds.';
      final merged = SentenceSplitter.split(tinySample, minFragmentChars: 8);
      expect(merged.length, 1);
      expect(merged.single.text, tinySample);

      final longCompound =
          'Although the river had risen above the stepping stones during the night, '
          'the patrol pushed onward through the icy mist; '
          'meanwhile, the elders waited anxiously beside the fallen pine at the hollow entrance, '
          'listening for any sign of returning warriors before moonhigh fell across the valley floor.';
      final splitLong = SentenceSplitter.split(
        longCompound,
        maxSentenceChars: 140,
      );
      expect(splitLong.length, greaterThanOrEqualTo(2));
      for (final s in splitLong) {
        expect(longCompound.substring(s.start, s.end), s.text);
        expect(s.text.length, lessThanOrEqualTo(160));
      }
    });
  });

  group('P2.6 PromptBuilder, Term Ranking & Attribute/Note Injection', () {
    test('supports configurable cap (5..30), priority->order->length ranking, attributes & <=40 note truncation', () {
      final terms = <GlossaryTerm>[
        for (var i = 0; i < 16; i++)
          _makeTerm(
            id: 't$i',
            source: 'Term$i',
            target: '译名$i',
            priority: i == 14 ? 99 : i == 15 ? 50 : 0,
            attributes: i == 14
                ? const {'gender': '女', 'org_kind': '侦察兵'}
                : const {},
            note: i == 14 ? '这是一个超过四十个汉字的非常长的注释内容用于测试截断是否严格生效到底部一二三四五六七八九十' : '',
          ),
      ];
      final source = terms.map((t) => t.source).join(' ');
      final matches = TermMatcher().match(source, terms);
      final res = PromptBuilder().build(
        sourceText: source,
        matches: matches,
        maxTerms: 12,
        injectTermAttributes: true,
        injectTermNotes: true,
      );

      expect(res.report.termCount, 12);
      expect(res.report.truncated, isTrue);
      expect(res.user, contains('Term14 翻译成 译名14（性别：女；组织类型：侦察兵；备注：'));
      expect(res.user, contains('Term15 翻译成 译名15'));
      // Note inside Term14 line must be clipped to <= 40 chars.
      final line14 = res.user
          .split('\n')
          .firstWhere((l) => l.startsWith('Term14 翻译成'));
      final notePart = line14.split('备注：').last.replaceAll('）', '');
      expect(notePart.characters.length, PromptBudget.termNoteMaxChars);
      // Hy-MT3 official order: glossary block precedes instruction, instruction precedes source.
      expect(
        res.user.indexOf('参考下面的翻译：'),
        lessThan(res.user.indexOf('将以下文本翻译为中文')),
      );
      expect(
        res.user.indexOf('将以下文本翻译为中文'),
        lessThan(res.user.lastIndexOf(source)),
      );
    });

    test('cache fingerprint distinguishes attribute/note toggles and inline tag flags', () {
      final term = _makeTerm(
        id: '1',
        source: 'Frostpaw',
        target: '霜爪',
        attributes: const {'gender': '女'},
        note: '河族学徒',
      );
      final matches = TermMatcher().match('Frostpaw waited.', [term]);
      final pPlain = PromptBuilder().build(
        sourceText: 'Frostpaw waited.',
        matches: matches,
        injectTermAttributes: false,
        injectTermNotes: false,
      );
      final pAttrs = PromptBuilder().build(
        sourceText: 'Frostpaw waited.',
        matches: matches,
        injectTermAttributes: true,
        injectTermNotes: false,
      );
      final pNotes = PromptBuilder().build(
        sourceText: 'Frostpaw waited.',
        matches: matches,
        injectTermAttributes: true,
        injectTermNotes: true,
      );
      final pTagged = PromptBuilder().build(
        sourceText: 'Frostpaw <i>waited</i>.',
        matches: matches,
        injectTermAttributes: true,
        injectTermNotes: false,
        hasItalicTags: true,
      );

      expect(
        {pPlain.fingerprint, pAttrs.fingerprint, pNotes.fingerprint, pTagged.fingerprint}.length,
        4,
      );
      expect(
        pTagged.user,
        contains('原文中的「」为格式分隔符，你必须在译文中保留等量的分隔符，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。'),
      );
    });
  });

  group('P2.6 Inline Format Tags & Rich Layout Fallback', () {
    test('injectInlineFormatTags ignores drop-cap & whole-sentence style, wraps partial words cleanly', () {
      // Whole-sentence italic should NOT emit <i> tags
      const wholeSentence = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'I must stay calm.',
        inlines: [EpubInline(text: 'I must stay calm.', italic: true)],
      );
      final wholeRes = injectInlineFormatTags(
        text: wholeSentence.text,
        inlines: wholeSentence.inlines,
      );
      expect(wholeRes.hasItalicTags, isFalse);
      expect(wholeRes.invertItalic, isFalse);
      expect(wholeRes.taggedText, 'I must stay calm.');

      // Drop-cap bold + partial italic + bold word
      const partialBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'She really must warn StarClan now.',
        inlines: [
          EpubInline(
            text: 'S',
            bold: true,
            isFirstLetter: true,
            firstLetterBold: true,
          ),
          EpubInline(text: 'he '),
          EpubInline(text: 'really', italic: true),
          EpubInline(text: ' must warn '),
          EpubInline(text: 'StarClan', bold: true),
          EpubInline(text: ' now.'),
        ],
      );
      final partialRes = injectInlineFormatTags(
        text: partialBlock.text,
        inlines: partialBlock.inlines,
      );
      expect(partialRes.hasItalicTags, isTrue);
      expect(partialRes.hasBoldTags, isTrue);
      expect(partialRes.invertItalic, isFalse);
      expect(
        partialRes.taggedText,
        'She 「really」 must warn 『StarClan』 now.',
      );
    });

    test('injectInlineFormatTags uses single-token corner brackets, collision guard, and inverted-italic folding', () {
      // 1. Mostly italic sentence with one upright emphasis word -> invert to 1 pair
      final inverted = injectInlineFormatTags(
        text: 'I never wanted to hurt you!',
        inlines: const [
          EpubInline(text: 'I ', italic: true),
          EpubInline(text: 'never'),
          EpubInline(text: ' wanted to hurt you!', italic: true),
        ],
      );
      expect(inverted.hasItalicTags, isTrue);
      expect(inverted.invertItalic, isTrue);
      expect(inverted.taggedText, 'I 「never」 wanted to hurt you!');

      // Decode wire response & reconstruct inverted canonical <i>...</i>
      final decodedInverted = validateAndNormalizeInlineTags(
        translated: '我「从未」想过伤害你！',
        expectItalic: true,
        expectBold: false,
        invertItalic: true,
      );
      expect(decodedInverted.valid, isTrue);
      expect(decodedInverted.text, '<i>我</i>从未<i>想过伤害你！</i>');

      // Rich layout must keep 从未 upright even when source block is mostly italic
      final invLayout = buildTranslationRichLayout(
        rawTranslationText: decodedInverted.text,
        sourceBlock: const EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'I never wanted to hurt you!',
          inlines: [
            EpubInline(text: 'I ', italic: true),
            EpubInline(text: 'never'),
            EpubInline(text: ' wanted to hurt you!', italic: true),
          ],
        ),
        sourceSliceStart: 0,
        sourceSliceEnd: 'I never wanted to hurt you!'.length,
      );
      expect(invLayout.plainText, '我从未想过伤害你！');
      final neverSeg = invLayout.segments.firstWhere(
        (s) => invLayout.plainText.substring(s.start, s.end) == '从未',
      );
      expect(neverSeg.flags.italic, isFalse);
      final leadSeg = invLayout.segments.firstWhere(
        (s) => invLayout.plainText.substring(s.start, s.end) == '我',
      );
      expect(leadSeg.flags.italic, isTrue);

      // 2. Edge-start upright word in mostly italic sentence
      final edgeStart = injectInlineFormatTags(
        text: 'Never had she seen such a storm before!',
        inlines: const [
          EpubInline(text: 'Never'),
          EpubInline(text: ' had she seen such a storm before!', italic: true),
        ],
      );
      expect(edgeStart.invertItalic, isTrue);
      expect(edgeStart.taggedText, '「Never」 had she seen such a storm before!');
      final decodedEdge = validateAndNormalizeInlineTags(
        translated: '「绝不」会这样！',
        expectItalic: true,
        expectBold: false,
        invertItalic: true,
      );
      expect(decodedEdge.text, '绝不<i>会这样！</i>');

      // 3. Balanced/mixed sentence does NOT invert
      final mixed = injectInlineFormatTags(
        text: 'She paused. How did I get here?',
        inlines: const [
          EpubInline(text: 'She paused. '),
          EpubInline(text: 'How did I get here?', italic: true),
        ],
      );
      expect(mixed.invertItalic, isFalse);
      expect(mixed.taggedText, 'She paused. 「How did I get here?」');

      // 4. Inverted fallback when model drops markers -> whole sentence italic
      final dropped = validateAndNormalizeInlineTags(
        translated: '我从未想过伤害你！',
        expectItalic: true,
        expectBold: false,
        invertItalic: true,
      );
      expect(dropped.valid, isFalse);
      expect(dropped.hadTags, isTrue);
      expect(dropped.text, '<i>我从未想过伤害你！</i>');

      // 5. Collision guard when source already contains corner brackets
      final collided = injectInlineFormatTags(
        text: 'She read 「really」 aloud.',
        inlines: const [
          EpubInline(text: 'She read '),
          EpubInline(text: '「really」', italic: true),
          EpubInline(text: ' aloud.'),
        ],
      );
      expect(collided.hasItalicTags, isFalse);
      expect(collided.taggedText, 'She read 「really」 aloud.');

      // 6. Nested bold + italic wire markers round-trip to canonical <b><i>
      final nested = validateAndNormalizeInlineTags(
        translated: '『「重要」』提醒',
        expectItalic: true,
        expectBold: true,
      );
      expect(nested.valid, isTrue);
      expect(nested.text, '<b><i>重要</i></b>提醒');
    });

    test('postprocessor & validator strip malformed/hallucinated tags and echoed wrapper lines', () {
      final post = TranslationPostprocessor();
      final term = _makeTerm(id: '1', source: 'Frostpaw', target: '霜爪');

      // Valid tag preserved & normalized to lowercase
      final valid = post.apply(
        translated: '参考下面的翻译：\nFrostpaw 翻译成 霜爪\n霜爪<I>真的</I>害怕了。',
        matchedTerms: [term],
        variantsByTerm: const {},
        expectItalicTags: true,
      );
      expect(valid.text, '霜爪<i>真的</i>害怕了。');

      // Unclosed tag stripped completely
      final broken = validateAndNormalizeInlineTags(
        translated: '她<i>真的害怕了。',
        expectItalic: true,
        expectBold: false,
      );
      expect(broken.valid, isFalse);
      expect(broken.text, '她真的害怕了。');

      // Hallucinated <b> when expectBold is false stripped completely
      final hallucinated = validateAndNormalizeInlineTags(
        translated: '她<b>真的</b>害怕了。',
        expectItalic: false,
        expectBold: false,
      );
      expect(hallucinated.valid, isFalse);
      expect(hallucinated.text, '她真的害怕了。');
    });

    test('buildTranslationRichLayout merges inline tags with P2.2 styles and glossary highlights', () {
      const sourceBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'First sentence. Frostpaw really trembled.',
        inlines: [
          EpubInline(text: 'First sentence. '),
          EpubInline(text: 'Frostpaw '),
          EpubInline(text: 'really', italic: true),
          EpubInline(text: ' trembled.'),
        ],
      );
      final term = _makeTerm(id: '1', source: 'Frostpaw', target: '霜爪');
      final layout = buildTranslationRichLayout(
        rawTranslationText: '霜爪<i>真的</i>发抖了。',
        sourceBlock: sourceBlock,
        activeTerms: [term],
        sourceSliceStart: 'First sentence. '.length,
        sourceSliceEnd: sourceBlock.text.length,
      );

      expect(layout.plainText, '霜爪真的发抖了。');
      expect(
        layout.segments.any(
          (s) =>
              s.term?.id == '1' &&
              layout.plainText.substring(s.start, s.end) == '霜爪',
        ),
        isTrue,
      );
      expect(
        layout.segments.any(
          (s) =>
              s.flags.italic &&
              layout.plainText.substring(s.start, s.end) == '真的',
        ),
        isTrue,
      );
    });
  });

  group('P2.6 AutoTranslateScope', () {
    test('includes paragraph/quote/listItem/tableRow text cells and excludes headings/images/pre/dividers', () {
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.paragraph, text: 'Hello world.'),
        ),
        isTrue,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.quote, text: 'May StarClan light your path.'),
        ),
        isTrue,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.listItem, text: 'First patrol route'),
        ),
        isTrue,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(
            type: EpubBlockType.tableRow,
            text: '',
            cells: [
              [EpubInline(text: '12')],
              [EpubInline(text: 'Firestar')],
            ],
          ),
        ),
        isTrue,
      );
      expect(isAutoTranslatableTableCell('12'), isFalse);
      expect(isAutoTranslatableTableCell('Firestar'), isTrue);

      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.heading, text: 'Chapter 1'),
        ),
        isFalse,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.image, text: ''),
        ),
        isFalse,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.pre, text: 'code line'),
        ),
        isFalse,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.paragraph, text: '* * *', centered: true),
        ),
        isFalse,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(type: EpubBlockType.paragraph, text: 'Part I', centered: true),
        ),
        isFalse,
      );
      expect(
        isAutoTranslatableBlock(
          const EpubBlock(
            type: EpubBlockType.paragraph,
            text: 'May StarClan guide every step they take across the lonely moor.',
            centered: true,
          ),
        ),
        isTrue,
      );
    });
  });

  group('P2.6 TranslationService Progressive, Cancellation & DB v9 Cache', () {
    late AppDatabase db;
    late Directory tempDir;
    late File modelFile;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      tempDir = await Directory.systemTemp.createTemp('anchor_p26_test_');
      modelFile = File('${tempDir.path}/Hy-MT3-1.8B-Q8_0.gguf');
      await modelFile.writeAsString('stub-gguf');
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-1',
          title: 'Book',
          filePath: '/tmp/book.epub',
          fileSha256: 'sha',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 14),
        ),
      );
    });

    tearDown(() async {
      await db.close();
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('streams per-sentence progress, saves sentenceTargets on completion, and skips model load on cache hit', () async {
      final glossary = GlossaryRepository(db);
      final translations = TranslationRepository(db);
      final engine = _SequenceEngine((idx, _) async {
        return idx == 0 ? '第一句完成了。' : '第二句也好了。';
      });
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: glossary,
        translations: translations,
        engine: engine,
        systemStatusService: _MutableThermalService(),
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(cooldownMs: 0),
        initialOptionsConfig: const TranslationOptionsConfig(
          sentenceMergeMode: SentenceMergeMode.fine,
        ),
      );

      final events = <({String partial, List<String> sents, int done, int total})>[];
      final res = await service.translateBlocks(
        bookId: 'book-1',
        blocks: const ['First sentence ended. Second sentence finished.'],
        cfiStart: 'canvas:0:1',
        manual: true,
        onSentenceProgress: (_, partial, sents, done, total) {
          events.add((partial: partial, sents: sents, done: done, total: total));
        },
      );

      expect(res.single.fromCache, isFalse);
      expect(res.single.sentenceTargets, const ['第一句完成了。', '第二句也好了。']);
      expect(res.single.targetText, '第一句完成了。第二句也好了。');
      expect(events.length, 2);
      expect(events[0].done, 1);
      expect(events[0].total, 2);
      expect(events[0].partial, '第一句完成了。');
      expect(events[1].done, 2);
      expect(events[1].partial, '第一句完成了。第二句也好了。');
      expect(engine.loadCount, 1);

      // Unload engine and verify cache hit loads sentenceTargets WITHOUT reloading model.
      await service.unloadModel();
      expect(service.isModelLoaded, isFalse);
      final cached = await service.translateBlocks(
        bookId: 'book-1',
        blocks: const ['First sentence ended. Second sentence finished.'],
        cfiStart: 'canvas:0:1',
        manual: true,
      );
      expect(cached.single.fromCache, isTrue);
      expect(cached.single.sentenceTargets, const ['第一句完成了。', '第二句也好了。']);
      expect(engine.loadCount, 1);
      await service.dispose();
    });

    test('mid-paragraph cancellation leaves zero dirty cache rows', () async {
      final glossary = GlossaryRepository(db);
      final translations = TranslationRepository(db);
      final gate = Completer<void>();
      late TranslationService service;
      final engine = _SequenceEngine((idx, _) async {
        if (idx == 0) return '首句已译。';
        await gate.future;
        return '不会落库。';
      });
      service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: glossary,
        translations: translations,
        engine: engine,
        systemStatusService: _MutableThermalService(),
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(cooldownMs: 0),
        initialOptionsConfig: const TranslationOptionsConfig(
          sentenceMergeMode: SentenceMergeMode.fine,
        ),
      );

      final future = service.translateBlocks(
        bookId: 'book-1',
        blocks: const ['Sentence one finished. Sentence two started.'],
        cfiStart: 'canvas:0:2',
        taskKey: 'canvas:0:2',
        manual: false,
        onSentenceProgress: (_, _, _, done, _) {
          if (done == 1) {
            service.cancelTasksWhere(
              ({required key, required manual, required isActive}) =>
                  key == 'canvas:0:2',
            );
            if (!gate.isCompleted) gate.complete();
          }
        },
      );

      await expectLater(future, throwsA(isA<TranslationCancelled>()));
      final rows = await db.select(db.translations).get();
      expect(rows, isEmpty);
      await service.dispose();
    });

    test('checks thermal status before each sentence during auto translation', () async {
      final glossary = GlossaryRepository(db);
      final translations = TranslationRepository(db);
      final thermal = _MutableThermalService();
      var fakeClock = DateTime(2026, 12, 14, 10, 0, 0);
      final engine = _SequenceEngine((idx, _) async {
        fakeClock = fakeClock.add(const Duration(seconds: 6));
        thermal.snapshot = const ThermalSnapshot(
          level: ThermalLevel.severe,
          batteryTempC: 45.0,
        );
        return '第一句。';
      });
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: glossary,
        translations: translations,
        engine: engine,
        systemStatusService: thermal,
        clock: () => fakeClock,
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(
          cooldownMs: 0,
          thermalProtection: true,
        ),
        initialOptionsConfig: const TranslationOptionsConfig(
          sentenceMergeMode: SentenceMergeMode.fine,
        ),
      );

      await expectLater(
        service.translateBlocks(
          bookId: 'book-1',
          blocks: const ['First sentence ends. Second sentence heats up.'],
          cfiStart: 'canvas:0:3',
          manual: false,
        ),
        throwsA(isA<ThermalThrottledException>()),
      );
      expect(engine.translateCount, 1);
      await service.dispose();
    });
  });

  group('P2.6 ChapterPaginator Sentence Interleaving & Legacy Alignment', () {
    test('resolveSentenceInterleaveItems pairs exact sentenceTargets and aligns legacy bilingual strings', () {
      final exact = resolveSentenceInterleaveItems(
        sourceText: 'First sentence. Second sentence.',
        fullTranslation: '第一句。第二句。',
        sentenceTargets: const ['第一句。', '第二句。'],
        mergeMode: SentenceMergeMode.fine,
      );
      expect(exact, isNotNull);
      expect(exact!.length, 2);
      expect(exact[0].translation, '第一句。');
      expect(exact[1].translation, '第二句。');

      final legacy = resolveSentenceInterleaveItems(
        sourceText: 'First sentence. Second sentence.',
        fullTranslation: '旧缓存第一句！旧缓存第二句。',
        mergeMode: SentenceMergeMode.fine,
      );
      expect(legacy, isNotNull);
      expect(legacy!.length, 2);
      expect(legacy[0].translation, '旧缓存第一句！');
      expect(legacy[1].translation, '旧缓存第二句。');

      // Single Chinese sentence for multi-sentence English falls back safely to null.
      expect(
        resolveSentenceInterleaveItems(
          sourceText: 'First sentence. Second sentence.',
          fullTranslation: '整合成一句的旧译文。',
          mergeMode: SentenceMergeMode.fine,
        ),
        isNull,
      );
    });

    test('ChapterPaginator interleaveSentences keeps sentence-0 indent and exact startOffset per sentence', () {
      const paginator = ChapterPaginator();
      const text = 'Beneath the silent oak trees, mist rolled. '
          'Frostpaw listened carefully for distant paws.';
      const blocks = [
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: text,
          inlines: [
            EpubInline(
              text: 'B',
              isFirstLetter: true,
              firstLetterBold: true,
              firstLetterScale: 1.5,
            ),
            EpubInline(text: 'eneath the silent oak trees, mist rolled. '),
            EpubInline(text: 'Frostpaw listened carefully for distant paws.'),
          ],
        ),
      ];
      final pages = paginator.paginate(
        blocks: blocks,
        translations: const {0: '在寂静的橡树林下，薄雾翻涌。霜爪竖起耳朵倾听远处的脚步声。'},
        sentenceTranslations: const {
          0: ['在寂静的橡树林下，薄雾翻涌。', '霜爪竖起耳朵倾听远处的脚步声。'],
        },
        interleaveSentences: true,
        sentenceMergeMode: SentenceMergeMode.fine,
        styleFor: (_) => const TextStyle(fontSize: 16, height: 1.5),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 320,
        height: 600,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (_) => 8.0,
      );

      expect(pages, isNotEmpty);
      final allEntries = [for (final p in pages) ...p.entries];
      final trEntries = allEntries.where((e) => e.translation).toList();
      expect(trEntries.length, 2);
      expect(trEntries[0].sentenceIndex, 0);
      expect(trEntries[1].sentenceIndex, 1);
      expect(trEntries[1].sourceSliceStart, greaterThan(20));

      // Sentence 0 source starts at 0 with startsParagraph=true; sentence 1 has startsParagraph=false.
      final srcSent0 = allEntries.firstWhere((e) => !e.translation && e.startOffset == 0);
      expect(srcSent0.startsParagraph, isTrue);
      final srcSent1 = allEntries.firstWhere(
        (e) => !e.translation && e.startOffset == trEntries[1].sourceSliceStart,
      );
      expect(srcSent1.startsParagraph, isFalse);
      expect(
        text.substring(trEntries[1].sourceSliceStart!, trEntries[1].sourceSliceEnd!),
        'Frostpaw listened carefully for distant paws.',
      );
    });
  });

  group('P2.6 DB v8 -> v9 Migration & Settings Controls', () {
    test('migrates v8 Translations table to v9 adding nullable sentence_targets without data loss', () async {
      final raw = sq.sqlite3.openInMemory();
      raw.execute('''
        CREATE TABLE books (
          id TEXT NOT NULL PRIMARY KEY,
          title TEXT NOT NULL,
          author TEXT NOT NULL DEFAULT '',
          file_path TEXT NOT NULL,
          file_sha256 TEXT NOT NULL,
          file_size INTEGER NOT NULL,
          added_at INTEGER NOT NULL,
          collection_id TEXT,
          cover_path TEXT,
          last_opened_at INTEGER
        );
      ''');
      raw.execute('''
        CREATE TABLE glossary_terms (
          id TEXT NOT NULL PRIMARY KEY,
          book_id TEXT,
          collection_id TEXT,
          source TEXT NOT NULL,
          target TEXT NOT NULL,
          type TEXT NOT NULL,
          note TEXT NOT NULL DEFAULT '',
          priority INTEGER NOT NULL DEFAULT 0,
          active INTEGER NOT NULL DEFAULT 1,
          case_sensitive INTEGER NOT NULL DEFAULT 0,
          attributes TEXT NOT NULL DEFAULT '{}',
          source_aliases TEXT NOT NULL DEFAULT '[]',
          gender TEXT,
          species TEXT,
          is_nonhuman INTEGER NOT NULL DEFAULT 0,
          region TEXT,
          org_kind TEXT,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      raw.execute('''
        CREATE TABLE translations (
          id TEXT NOT NULL PRIMARY KEY,
          book_id TEXT NOT NULL REFERENCES books(id) ON DELETE CASCADE,
          source_hash TEXT NOT NULL,
          source_text TEXT NOT NULL,
          target_text TEXT NOT NULL,
          cfi_start TEXT,
          cfi_end TEXT,
          paragraph_index INTEGER NOT NULL DEFAULT 0,
          glossary_fingerprint TEXT NOT NULL,
          prompt_version TEXT NOT NULL,
          model_id TEXT NOT NULL,
          status TEXT NOT NULL DEFAULT 'machine',
          user_edited INTEGER NOT NULL DEFAULT 0 CHECK (user_edited IN (0, 1)),
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        );
      ''');
      final ts = DateTime(2026, 12, 14).millisecondsSinceEpoch ~/ 1000;
      raw.execute(
        "INSERT INTO books (id, title, file_path, file_sha256, file_size, added_at) "
        "VALUES ('b1', 'Old Book', '/tmp/a.epub', 'abc', 10, $ts)",
      );
      raw.execute(
        "INSERT INTO translations (id, book_id, source_hash, source_text, target_text, glossary_fingerprint, prompt_version, model_id, created_at, updated_at) "
        "VALUES ('tr1', 'b1', 'h', 'Hello.', '你好。', 'fp', 'v3', 'm', $ts, $ts)",
      );
      raw.execute('PRAGMA user_version = 8;');

      final migrated = AppDatabase.forTesting(NativeDatabase.opened(raw));
      final repo = TranslationRepository(migrated);
      final existing = await repo.byId('tr1');
      expect(existing, isNotNull);
      expect(existing!.targetText, '你好。');
      expect(existing.sentenceTargets, isNull);

      await repo.save(
        id: 'tr2',
        bookId: 'b1',
        sourceHash: 'h2',
        sourceText: 'One. Two.',
        targetText: '一。二。',
        sentenceTargets: const ['一。', '二。'],
        cfiStart: null,
        cfiEnd: null,
        paragraphIndex: 1,
        glossaryFingerprint: 'fp',
        promptVersion: 'p0.2-v3',
        modelId: 'm',
        fromCache: false,
      );
      final added = await repo.byId('tr2');
      expect(
        TranslationRepository.decodeSentenceTargets(added?.sentenceTargets),
        const ['一。', '二。'],
      );
      await migrated.close();
    });

    testWidgets('ReaderTranslationSettingsSection exposes and updates all P2.6 controls', (tester) async {
      TranslationOptionsConfig latest = TranslationOptionsConfig.defaults;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(extensions: [AnchorColors.light]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReaderTranslationSettingsSection(
                showDisplayAndFormat: true,
                translationMode: true,
                onTranslationModeChanged: (_) {},
                hideTranslations: false,
                onHideTranslationsChanged: (_) {},
                doubleTapAction: 'translate',
                onDoubleTapActionChanged: (_) {},
                translationTypography: TranslationTypographyConfig.defaults,
                onTranslationTypographyChanged: (_) {},
                translationOptions: latest,
                onTranslationOptionsChanged: (next) => latest = next,
              ),
            ),
          ),
        ),
      );

      expect(find.text('译文块按句展开'), findsOneWidget);
      expect(find.text('句内局部格式保留'), findsOneWidget);
      expect(find.text('译风预设'), findsOneWidget);
      expect(find.text('按句拆分与渐进翻译'), findsNothing);
      expect(find.textContaining('单句术语上限'), findsNothing);
      expect(find.text('注入术语属性'), findsNothing);
      expect(find.text('注入术语备注'), findsNothing);

      await tester.ensureVisible(find.text('译文块按句展开'));
      await tester.tap(find.text('译文块按句展开'));
      await tester.pumpAndSettle();
      expect(latest.sentenceInterleaveDisplay, isTrue);

      await tester.ensureVisible(find.text('句内局部格式保留'));
      await tester.tap(find.text('句内局部格式保留'));
      await tester.pumpAndSettle();
      expect(latest.preserveInlineFormatTags, isFalse);
    });
  });
}
