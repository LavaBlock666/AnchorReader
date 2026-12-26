import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/forced_hyphenation.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/epub/paragraph_repair.dart';
import 'package:anchor_reader/domain/reader/translation/translation_remap.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'dart:io';

class _FakeModelManager extends ModelManager {
  _FakeModelManager(super.db, this._file);

  final File _file;

  @override
  Future<File?> resolveModelFile() async => _file;

  @override
  Future<File> expectedModelFile() async => _file;
}

class _FakeThermalService extends SystemStatusService {
  @override
  Future<ThermalSnapshot> readThermalStatus() async => const ThermalSnapshot(
    level: ThermalLevel.none,
    batteryTempC: 31.0,
  );
}

class _SequenceEngine extends LlamaTranslationEngine {
  _SequenceEngine(this._handler);

  final Future<String> Function(int idx, String user, double temp) _handler;
  final List<String> prompts = <String>[];
  bool _loaded = false;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    _loaded = true;
  }

  @override
  Future<String> translate({required String user, double temp = 0.0}) async {
    final idx = prompts.length;
    prompts.add(user);
    return _handler(idx, user, temp);
  }
}

GlossaryTerm _term({
  required String id,
  required String source,
  required String target,
  Map<String, String> attributes = const <String, String>{},
}) {
  final now = DateTime(2026, 12, 17);
  return GlossaryTerm(
    id: id,
    bookId: 'b-w5',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'character',
    typeLabel: termTypeLabelFor('character'),
    note: '',
    priority: 10,
    active: true,
    caseSensitive: false,
    attributes: attributes,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('Wave 5: Single-sentence retranslate toggle & service', () {
    test('TranslationOptionsConfig defaults retranslateSingleSentence to false and round-trips', () {
      expect(TranslationOptionsConfig.defaults.retranslateSingleSentence, isFalse);
      final encoded = const TranslationOptionsConfig(
        sentenceInterleaveDisplay: true,
        retranslateSingleSentence: true,
      ).encode();
      final decoded = TranslationOptionsConfig.parse(encoded);
      expect(decoded.sentenceInterleaveDisplay, isTrue);
      expect(decoded.retranslateSingleSentence, isTrue);
    });

    testWidgets('ReaderTranslationSettingsSection reveals 点击仅重译单句 only when 按句展开 is enabled', (tester) async {
      var options = const TranslationOptionsConfig(
        sentenceInterleaveDisplay: false,
        retranslateSingleSentence: false,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => ReaderTranslationSettingsSection(
                  showDisplayAndFormat: true,
                  translationMode: false,
                  onTranslationModeChanged: (_) {},
                  hideTranslations: false,
                  onHideTranslationsChanged: (_) {},
                  doubleTapAction: 'translate',
                  onDoubleTapActionChanged: (_) {},
                  translationOptions: options,
                  onTranslationOptionsChanged: (next) =>
                      setState(() => options = next),
                  onTranslationTypographyChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('点击仅重译单句'), findsNothing);
      await tester.ensureVisible(find.text('译文块按句展开'));
      await tester.tap(find.text('译文块按句展开'));
      await tester.pumpAndSettle();

      expect(find.text('点击仅重译单句'), findsOneWidget);
      await tester.ensureVisible(find.text('点击仅重译单句'));
      await tester.tap(find.text('点击仅重译单句'));
      await tester.pumpAndSettle();
      expect(options.retranslateSingleSentence, isTrue);
    });

    test('TranslationService.retranslateSingleSentence updates only target sentence and preserves sibling cache', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final dir = await Directory.systemTemp.createTemp('anchor_w5_sent_');
      addTearDown(() => dir.delete(recursive: true));
      final modelFile = File('${dir.path}/model.gguf')..writeAsBytesSync([1]);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'b-w5-sent',
          title: 'Single Sent',
          filePath: '/tmp/s.epub',
          fileSha256: 'sha-s',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 17),
        ),
      );

      var step = 0;
      final engine = _SequenceEngine((idx, prompt, temp) async {
        step++;
        if (step == 1) return '第一句初译。';
        if (step == 2) return '第二句初译。';
        return '第二句重译版。';
      });
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: GlossaryRepository(db, NoteRepository(db)),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: _FakeThermalService(),
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(cooldownMs: 0),
        initialOptionsConfig: const TranslationOptionsConfig(
          sentenceSplitEnabled: true,
          sentenceMergeMode: SentenceMergeMode.fine,
          slidingContextMode: SlidingContextMode.sourceAndTarget,
          slidingContextSentences: 2,
        ),
      );

      const blockText = 'First sentence ends here. Second sentence follows quickly.';
      final initial = await service.translateBlocks(
        bookId: 'b-w5-sent',
        blocks: const [blockText],
        manual: true,
      );
      expect(initial.single.sentenceTargets, ['第一句初译。', '第二句初译。']);

      final single = await service.retranslateSingleSentence(
        bookId: 'b-w5-sent',
        blockText: blockText,
        sentenceIndex: 1,
        existingSentenceTargets: initial.single.sentenceTargets,
      );
      expect(single, isNotNull);
      expect(single!.sentenceTargets, ['第一句初译。', '第二句重译版。']);
      expect(single.targetText, '第一句初译。第二句重译版。');
      expect(engine.prompts.last, contains('First sentence ends here.'));
      expect(engine.prompts.last, isNot(contains('第一句初译。')));

      // Re-reading without force hits the updated SQLite cache row.
      final promptCountBefore = engine.prompts.length;
      final cached = await service.translateBlocks(
        bookId: 'b-w5-sent',
        blocks: const [blockText],
      );
      expect(engine.prompts.length, promptCountBefore);
      expect(cached.single.fromCache, isTrue);
      expect(cached.single.sentenceTargets, ['第一句初译。', '第二句重译版。']);
      await service.dispose();
    });
  });

  group('Wave 5: Model threads, hyphen caches, paragraph repair & translation remap', () {
    test('ModelRuntimeConfig separates batch prefill threads and bounds microBatchSize', () {
      const power = ModelRuntimeConfig(
        preset: TranslationPerformancePreset.powerSaver,
        threads: 2,
        batchSize: 128,
      );
      expect(power.effectiveBatchThreads, 2);
      expect(power.effectiveMicroBatchSize, 128);

      const balanced = ModelRuntimeConfig(
        preset: TranslationPerformancePreset.balanced,
        threads: 3,
        batchSize: 192,
      );
      expect(balanced.effectiveBatchThreads, 4);
      expect(balanced.effectiveMicroBatchSize, 128);

      const perf = ModelRuntimeConfig(
        preset: TranslationPerformancePreset.performance,
        threads: 4,
        batchSize: 256,
      );
      expect(perf.effectiveBatchThreads, 6);
      expect(perf.effectiveMicroBatchSize, 128);
    });

    test('Hyphenator & insertForcedWordHyphens reuse repeated results identically', () {
      final hyph = Hyphenator.parse('UTF-8\ncom1p2u3t4e\n');
      final first = hyph.hyphenateText('computer computerization');
      final second = hyph.hyphenateText('computer computerization');
      expect(identical(first, second), isTrue);

      const style = TextStyle(fontSize: 18);
      final f1 = insertForcedWordHyphens(
        'supercalifragilisticexpialidocious',
        style: style,
        maxWidth: 80,
      );
      final f2 = insertForcedWordHyphens(
        'supercalifragilisticexpialidocious',
        style: style,
        maxWidth: 80,
      );
      expect(identical(f1, f2), isTrue);
    });

    test('EpubParagraphRepairPass merges whole-quoted non-terminal, lowercase em-dash, and multi-pass chains', () {
      final quotedBlocks = [
        const EpubBlock(type: EpubBlockType.paragraph, text: '“Wait for me,”'),
        const EpubBlock(type: EpubBlockType.paragraph, text: 'Frostpaw called out.'),
        const EpubBlock(type: EpubBlockType.paragraph, text: '“Are you ready?”'),
        const EpubBlock(type: EpubBlockType.paragraph, text: '“Not quite.”'),
        const EpubBlock(type: EpubBlockType.paragraph, text: '“Wait for me.”'),
        const EpubBlock(type: EpubBlockType.paragraph, text: 'Alderheart turned away.'),
      ];
      final res1 = EpubParagraphRepairPass.repairChapterBlocks(quotedBlocks);
      expect(res1.blocks.map((b) => b.text).toList(), [
        '“Wait for me,” Frostpaw called out.',
        '“Are you ready?”',
        '“Not quite.”',
        '“Wait for me.”',
        'Alderheart turned away.',
      ]);

      // Interrupted dash quote only merges with lowercase continuation.
      final dashBlocks = [
        const EpubBlock(type: EpubBlockType.paragraph, text: '“I didn’t mean—”'),
        const EpubBlock(type: EpubBlockType.paragraph, text: 'she started to say.'),
        const EpubBlock(type: EpubBlockType.paragraph, text: '“I didn’t mean—”'),
        const EpubBlock(type: EpubBlockType.paragraph, text: '“Be quiet!”'),
      ];
      final res2 = EpubParagraphRepairPass.repairChapterBlocks(dashBlocks);
      expect(res2.blocks.map((b) => b.text).toList(), [
        '“I didn’t mean—” she started to say.',
        '“I didn’t mean—”',
        '“Be quiet!”',
      ]);

      // Recursive fixed-point: 3-fragment broken quote (`“Hello` + `my` + `friend.”`) requires >1 pass.
      final multiPassBlocks = [
        const EpubBlock(type: EpubBlockType.paragraph, text: '“Wait until'),
        const EpubBlock(type: EpubBlockType.paragraph, text: 'the patrol passes'),
        const EpubBlock(type: EpubBlockType.paragraph, text: 'the ridge.”'),
      ];
      final res3 = EpubParagraphRepairPass.repairChapterBlocks(multiPassBlocks);
      expect(res3.blocks.map((b) => b.text).toList(), [
        '“Wait until the patrol passes the ridge.”',
      ]);
      expect(res3.mergedCount, 2);
    });

    test('remapDocumentTranslationMaps shifts subsequent block keys and drops merged/split stale keys', () {
      const b0 = EpubBlock(type: EpubBlockType.paragraph, text: 'Para 0.');
      const b1 = EpubBlock(type: EpubBlockType.paragraph, text: 'Split part A');
      const b2 = EpubBlock(type: EpubBlockType.paragraph, text: 'part B.');
      const b3 = EpubBlock(type: EpubBlockType.paragraph, text: 'Para 3.');
      const b4 = EpubBlock(
        type: EpubBlockType.tableRow,
        text: 'A | B',
        cells: [
          [EpubInline(text: 'A')],
          [EpubInline(text: 'B')],
        ],
      );
      const merged12 = EpubBlock(type: EpubBlockType.paragraph, text: 'Split part A part B.');

      const oldDoc = EpubDocument(
        title: 'Doc',
        author: 'A',
        toc: <EpubTocEntry>[],
        chapters: [
          EpubChapter(index: 0, href: 'ch0', title: 'Ch0', blocks: [b0, b1, b2, b3, b4]),
          EpubChapter(index: 1, href: 'ch1', title: 'Ch1', blocks: [b0]),
        ],
      );
      const newDoc = EpubDocument(
        title: 'Doc',
        author: 'A',
        toc: <EpubTocEntry>[],
        chapters: [
          EpubChapter(index: 0, href: 'ch0', title: 'Ch0', blocks: [b0, merged12, b3, b4]),
          EpubChapter(index: 1, href: 'ch1', title: 'Ch1', blocks: [b0]),
        ],
      );

      final translations = <String, String>{
        'canvas:0:0': '第0段译文',
        'canvas:0:1': '半截译文A',
        'canvas:0:2': '半截译文B',
        'canvas:0:3': '第3段译文',
        'canvas:0:4:c1': '表格列1译文',
        'canvas:1:0': '第二章0段译文',
      };
      final sentenceTranslations = <String, List<String>>{
        'canvas:0:3': ['第3段译文。'],
      };
      final deferred = <String, String>{
        'canvas:0:3': '延迟3',
      };
      final deferredSent = <String, List<String>>{};

      final changed = remapDocumentTranslationMaps(
        oldDoc: oldDoc,
        newDoc: newDoc,
        translations: translations,
        sentenceTranslations: sentenceTranslations,
        deferredTranslations: deferred,
        deferredSentenceTranslations: deferredSent,
      );

      expect(changed, {0});
      expect(translations, {
        'canvas:0:0': '第0段译文',
        'canvas:0:2': '第3段译文',
        'canvas:0:3:c1': '表格列1译文',
        'canvas:1:0': '第二章0段译文',
      });
      expect(sentenceTranslations, {
        'canvas:0:2': ['第3段译文。'],
      });
      expect(deferred, {'canvas:0:2': '延迟3'});
    });
  });

  group('Wave 5: Postprocessor leaked attributes & static-prefix-first KV cache prompt order', () {
    test('TranslationPostprocessor strips echoed term attribute parentheses without harming normal parens', () {
      final alder = _term(
        id: '1',
        source: 'Alderheart',
        target: '赤杨心',
        attributes: {'gender': '公猫', '性格': '谨慎'},
      );
      final res = TranslationPostprocessor().apply(
        translated: '赤杨心（性别：公猫；性格：谨慎；备注：雷族巫医）转身离开（尽管天色已晚）。',
        matchedTerms: [alder],
        variantsByTerm: const {},
      );
      expect(res.text, '赤杨心转身离开（尽管天色已晚）。');
    });

    test('PromptBuilder emits byte-identical static prefix across consecutive sentences', () {
      final t1 = _term(id: '1', source: 'Frostpaw', target: '霜爪');
      final t2 = _term(id: '2', source: 'Bramblestar', target: '棘星');
      const worldbook = '《猫武士》世界设定。';
      const prefs = ['对话口语化', '保留动作节奏'];

      final builder = PromptBuilder();
      final p1 = builder.build(
        sourceText: 'Frostpaw stepped forward.',
        matches: TermMatcher().match('Frostpaw stepped forward.', [t1, t2]),
        style: TranslationStyle.literary,
        worldbookText: worldbook,
        preferences: prefs,
      );
      final p2 = builder.build(
        sourceText: '<i>Run!</i> Bramblestar yowled.',
        matches: TermMatcher().match('Run! Bramblestar yowled.', [t1, t2]),
        style: TranslationStyle.literary,
        hasItalicTags: true,
        worldbookText: worldbook,
        contextEntries: const [
          ContextSentenceEntry(
            source: 'Frostpaw stepped forward.',
            target: '霜爪向前踏出一步。',
          ),
        ],
        preferences: prefs,
      );

      final ctxMarker = p2.user.indexOf('前文参考：');
      expect(ctxMarker, greaterThan(0));
      final staticPrefix = p2.user.substring(0, ctxMarker);
      expect(p1.user, startsWith(staticPrefix));
      expect(staticPrefix, contains('【背景信息】'));
      expect(
        p2.user.indexOf('【待翻译文本】'),
        lessThan(p2.user.indexOf('【翻译任务】')),
      );
    });
  });
}
