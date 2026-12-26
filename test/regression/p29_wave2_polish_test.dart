import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/post_replace_repository.dart';
import 'package:anchor_reader/data/repositories/translation_preferences_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/repositories/worldbook_repository.dart';
import 'package:anchor_reader/data/services/epub/epub_document_cache.dart';
import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/translation/translation_rich_text.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/domain/translation/translation_preference.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:anchor_reader/features/glossary/glossary_page.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

GlossaryTerm _term({
  required String id,
  required String source,
  required String target,
  bool caseSensitive = false,
  List<String> aliases = const <String>[],
}) {
  final now = DateTime(2026, 12, 15);
  return GlossaryTerm(
    id: id,
    bookId: 'book-1',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'character',
    typeLabel: termTypeLabelFor('character'),
    note: '',
    priority: 0,
    active: true,
    caseSensitive: caseSensitive,
    sourceAliases: aliases,
    attributes: const <String, String>{},
    createdAt: now,
    updatedAt: now,
  );
}

class _FakeModelManager extends ModelManager {
  _FakeModelManager(super.db, this._file);

  final File _file;

  @override
  Future<File?> resolveModelFile() async => _file;
}

class _FakeThermalService extends SystemStatusService {
  @override
  Future<ThermalSnapshot> readThermalStatus() async => const ThermalSnapshot(
    level: ThermalLevel.none,
    batteryTempC: 31.0,
  );
}

class _SequenceScriptedEngine extends LlamaTranslationEngine {
  _SequenceScriptedEngine(this._handler);

  final Future<String> Function(int index, String user, double temp) _handler;
  final List<({String user, double temp})> calls = [];

  @override
  bool get isLoaded => true;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double fraction)? onProgress,
  }) async {}

  @override
  Future<String> translate({
    required String user,
    double temp = 0.0,
  }) async {
    final idx = calls.length;
    calls.add((user: user, temp: temp));
    return _handler(idx, user, temp);
  }
}

Uint8List _buildMinimalEpubBytes(String xhtmlBody) {
  final archive = Archive();
  void addText(String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addText('mimetype', 'application/epub+zip');
  addText(
    'META-INF/container.xml',
    '<?xml version="1.0"?>'
    '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
    '</container>',
  );
  addText(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
    '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
    '<dc:title>Test EPUB</dc:title>'
    '</metadata>'
    '<manifest>'
    '<item id="ch0" href="ch0.xhtml" media-type="application/xhtml+xml"/>'
    '</manifest>'
    '<spine><itemref idref="ch0"/></spine>'
    '</package>',
  );
  addText(
    'OEBPS/ch0.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Ch1</title></head>'
    '<body>$xhtmlBody</body></html>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('Wave 2: EPUB sanitization & coalescing', () {
    test('sanitizeEpubText normalizes unusual whitespace and strips invisible/control/private chars', () {
      const raw = 'How\u00A0did\u2009I\u200Bget\u0007here?\uFEFF\uE001';
      final clean = sanitizeEpubText(raw, preserveWhitespace: false);
      expect(clean, 'How did Igethere?');

      const preserveRaw = 'Line\u2002one\r\nLine\u00A0two\u200B';
      expect(
        sanitizeEpubText(preserveRaw, preserveWhitespace: true),
        'Line one\nLine two',
      );
    });

    test('EpubParserService coalesces <i>How</i> <i>did I get here?</i> and bumps cacheVersion', () async {
      expect(EpubDocumentCache.cacheVersion, 3);
      final bytes = _buildMinimalEpubBytes(
        '<p>She paused. <i>How</i> <i>did I get here? </i></p>'
        '<p>What\u00A0.\u2009.\u00A0. ? \u200BNext\u0008line</p>',
      );
      final doc = await EpubParserService().parseBytes(bytes);
      final blocks = doc.chapters.single.blocks;
      expect(blocks[0].text, 'She paused. How did I get here?');
      // `How`, isolated space, and `did I get here?` coalesced into a single italic run!
      final italicRuns = blocks[0].inlines.where((r) => r.italic).toList();
      expect(italicRuns, hasLength(1));
      expect(italicRuns.single.text, 'How did I get here?');
      expect(blocks[0].inlines.map((r) => r.text).join(), blocks[0].text);

      expect(blocks[1].text, 'What . . . ? Nextline');
    });
  });

  group('Wave 2: - / \' preservation & term-emphasis stacking', () {
    test('resolveTranslationFormatSpans and findTranslationTermMatches respect hyphen & curly apostrophe', () {
      final shadowKing = _term(id: '1', source: 'Shadow-King', target: '暗影王');
      final obrien = _term(id: '2', source: "O'Brien", target: '奥布莱恩');
      const block = EpubBlock(
        type: EpubBlockType.paragraph,
        text: '“<i>O\u2019Brien</i> met <i>Shadow\u2011King</i> today.”',
        inlines: [
          EpubInline(text: '“'),
          EpubInline(text: 'O\u2019Brien', italic: true),
          EpubInline(text: ' met '),
          EpubInline(text: 'Shadow\u2011King', italic: true),
          EpubInline(text: ' today.”'),
        ],
      );
      final layout = buildTranslationRichLayout(
        rawTranslationText: '“奥布莱恩今天见到了暗影王。”',
        sourceBlock: block,
        activeTerms: [shadowKing, obrien],
        inheritSourceFormat: true,
        highlightTerms: true,
      );
      final obrienSeg = layout.segments.firstWhere(
        (s) => layout.plainText.substring(s.start, s.end) == '奥布莱恩',
      );
      final shadowSeg = layout.segments.firstWhere(
        (s) => layout.plainText.substring(s.start, s.end) == '暗影王',
      );
      expect(obrienSeg.term?.id, '2');
      expect(obrienSeg.flags.italic, isTrue);
      expect(shadowSeg.term?.id, '1');
      expect(shadowSeg.flags.italic, isTrue);

      // Postprocessor normalizes hyphen/apostrophe variants on variantsByTerm replacement.
      final post = TranslationPostprocessor().apply(
        translated: '“奥‑布莱恩”说道。',
        matchedTerms: [obrien],
        variantsByTerm: {
          obrien.id: ['奥-布莱恩'],
        },
      );
      expect(post.text, '“奥布莱恩”说道。');
      expect(post.repairs, hasLength(1));
    });

    test('GlossaryHighlightStyle.accent preserves >= w600 bold weights and interleave preserves <i>/<b> tags', () {
      const boldBase = TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        fontStyle: FontStyle.italic,
      );
      final styled = buildGlossaryHighlightTextStyle(
        highlightStyle: GlossaryHighlightStyle.accent,
        baseStyle: boldBase,
        brandColor: const Color(0xFF123456),
        isDark: false,
      );
      expect(styled.fontWeight, FontWeight.w800);
      expect(styled.fontStyle, FontStyle.italic);
      expect(styled.color, const Color(0xFF123456));

      final items = resolveSentenceInterleaveItems(
        sourceText: 'He <i>really</i> tried. She smiled.',
        fullTranslation: '他<i>真的</i>尽力了。她笑了。',
        mergeMode: SentenceMergeMode.fine,
      );
      expect(items, isNotNull);
      expect(items!, hasLength(2));
      expect(items[0].translation, '他<i>真的</i>尽力了。');
      expect(items[1].translation, '她笑了。');
    });
  });

  group('Wave 2: Overlong quotes & paired punctuation', () {
    test('protects parentheses, brackets, and balanced em-dash asides up to 480 chars', () {
      const sample =
          'He stepped forward (Wait! Could she hear him?) quietly. '
          'Then she paused—no, wait! Was it true?—before nodding. '
          '[Note one. Note two!] Done.';
      final slices = SentenceSplitter.split(
        sample,
        mergeMode: SentenceMergeMode.fine,
      );
      expect(slices.length, 3);
      expect(slices[0].text, 'He stepped forward (Wait! Could she hear him?) quietly.');
      expect(slices[1].text, 'Then she paused—no, wait! Was it true?—before nodding.');
      expect(slices[2].text, '[Note one. Note two!] Done.');
    });

    test('splits overlong quotes (>480 chars) cleanly and strips hallucinated balancing quotes', () {
      final qPart1 =
          '“${'First long sentence inside dialogue about ancient clans and gathering storms. ' * 4}';
      final qPart2 =
          'Second long sentence inside the very same speech without closing early. ' * 4;
      final qPart3 =
          '${'Third closing thought of this long speech. ' * 4}”';
      final full = '$qPart1$qPart2$qPart3';
      expect(full.length, greaterThan(480));

      final slices = SentenceSplitter.split(
        full,
        mergeMode: SentenceMergeMode.fine,
      );
      expect(slices.length, greaterThanOrEqualTo(3));

      final pos0 = SentenceSplitter.classifyQuotePosition(full, slices.first.start, slices.first.end);
      final posMid = SentenceSplitter.classifyQuotePosition(full, slices[1].start, slices[1].end);
      final posLast = SentenceSplitter.classifyQuotePosition(full, slices.last.start, slices.last.end);
      expect(pos0, QuoteContinuationPosition.opensUnclosed);
      expect(posMid, QuoteContinuationPosition.middleInside);
      expect(posLast, QuoteContinuationPosition.closesOpened);

      final post = TranslationPostprocessor();
      final p0 = post.apply(
        translated: '“第一段长台词的内容。”',
        matchedTerms: const [],
        variantsByTerm: const {},
        quotePosition: QuoteContinuationPosition.opensUnclosed,
      );
      expect(p0.text, '“第一段长台词的内容。');

      final pMid = post.apply(
        translated: '“中间继续的台词。”',
        matchedTerms: const [],
        variantsByTerm: const {},
        quotePosition: QuoteContinuationPosition.middleInside,
      );
      expect(pMid.text, '中间继续的台词。');

      final pLast = post.apply(
        translated: '“最后收尾的台词。”',
        matchedTerms: const [],
        variantsByTerm: const {},
        quotePosition: QuoteContinuationPosition.closesOpened,
      );
      expect(pLast.text, '最后收尾的台词。”');
    });
  });

  group('Wave 2: Hy-MT3 Prompt, Translation Preferences & Drift Retry', () {
    test('omits all empty sections and injects non-empty preferences in 【翻译任务】', () {
      final minimal = PromptBuilder().build(
        sourceText: 'Hello.',
        matches: const [],
      );
      expect(
        minimal.user,
        '将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：\n\nHello.',
      );
      expect(minimal.user, isNot(contains('【背景信息】')));
      expect(minimal.user, isNot(contains('参考下面的翻译：')));
      expect(minimal.user, isNot(contains('【翻译任务】')));

      final withPrefsAndStyle = PromptBuilder().build(
        sourceText: '“Move <i>fast</i>,” he muttered.',
        matches: const [],
        style: TranslationStyle.colloquial,
        preferences: const ['人物对话自然口语化', '英文习语尽量意译'],
        hasItalicTags: true,
      );
      expect(withPrefsAndStyle.user, isNot(contains('【背景信息】')));
      expect(withPrefsAndStyle.user, contains('【翻译任务】'));
      expect(withPrefsAndStyle.user, contains('1、注意翻译的风格要严格符合【轻快口语】'));
      expect(withPrefsAndStyle.user, contains('2、人物对话自然口语化'));
      expect(withPrefsAndStyle.user, contains('3、英文习语尽量意译'));
      expect(withPrefsAndStyle.user, contains('4、原文中的「」为格式分隔符'));
      expect(withPrefsAndStyle.user, contains('5、将【待翻译文本】翻译为中文'));
      expect(withPrefsAndStyle.user, contains('【待翻译文本】\n“Move <i>fast</i>,” he muttered.'));
      // Verify 【待翻译文本】 appears before post-source 【翻译任务】.
      expect(
        withPrefsAndStyle.user.indexOf('【待翻译文本】'),
        lessThan(withPrefsAndStyle.user.indexOf('【翻译任务】')),
      );
    });

    test('TranslationService retries once at temp=0 when unexpected Japanese/Korean appears', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final tmp = Directory.systemTemp.createTempSync('anchor_wave2_drift_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final modelFile = File('${tmp.path}/model.gguf')..writeAsBytesSync([1]);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-drift',
          title: 'Drift',
          filePath: '/tmp/drift.epub',
          fileSha256: 'sha-drift',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 15),
        ),
      );
      final prefsRepo = TranslationPreferencesRepository(db);
      await prefsRepo.upsertItem(
        scope: TranslationPreferenceScope.global,
        text: '保持句意自然流畅',
      );

      final engine = _SequenceScriptedEngine((idx, user, temp) async {
        if (idx == 0) {
          return '这是一个한국어或ひらがな混入结果。';
        }
        return '这是一个纯净中文结果。';
      });
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        translationPreferences: prefsRepo,
        engine: engine,
        systemStatusService: _FakeThermalService(),
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(cooldownMs: 0),
        initialOptionsConfig: const TranslationOptionsConfig(
          temperature: 0.7,
        ),
      );

      final result = await service.translateBlocks(
        bookId: 'book-drift',
        blocks: const ['Look ahead.'],
        manual: true,
      );
      expect(engine.calls, hasLength(2));
      expect(engine.calls[0].user, contains('保持句意自然流畅'));
      expect(engine.calls[0].temp, closeTo(0.7, 1e-6));
      expect(engine.calls[1].temp, closeTo(0.0, 1e-6));
      expect(result.single.targetText, '这是一个纯净中文结果。');
      expect(hasUnexpectedJapaneseOrKorean('Hello', 'こんにちは'), isTrue);
      expect(hasUnexpectedJapaneseOrKorean('こんにちは', 'こんにちは'), isFalse);
      await service.dispose();
    });

    testWidgets('GlossaryPage renders 3 top tabs (术语库 / 世界书 / 译文替换) and manages post-replace rules', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final notes = NoteRepository(db);
      final glossary = GlossaryRepository(db, notes);
      final books = BookRepository(db);
      final worldbook = WorldbookRepository(db);
      final prefsRepo = TranslationPreferencesRepository(db);
      final postReplaceRepo = PostReplaceRepository(db);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-tab',
          title: 'Tab Book',
          filePath: '/tmp/tab.epub',
          fileSha256: 'sha-tab',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 15),
        ),
      );
      final col = await books.createCollection('Tab Col');
      await books.moveBook('book-tab', col.id);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bookRepositoryProvider.overrideWithValue(books),
            glossaryRepositoryProvider.overrideWithValue(glossary),
            worldbookRepositoryProvider.overrideWithValue(worldbook),
            translationPreferencesRepositoryProvider.overrideWithValue(prefsRepo),
            postReplaceRepositoryProvider.overrideWithValue(postReplaceRepo),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: GlossaryPage(
              bookId: 'book-tab',
              bookTitle: 'Tab Book',
              collectionId: col.id,
              collectionName: col.name,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('术语库'), findsOneWidget);
      expect(find.text('世界书'), findsOneWidget);
      expect(find.text('译文替换'), findsOneWidget);

      await tester.tap(find.text('世界书'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '本书世界书'), findsOneWidget);

      await tester.tap(find.text('译文替换'));
      await tester.pumpAndSettle();
      expect(find.text('原文排除词（选填，整句保护）'), findsOneWidget);

      await tester.tap(find.byTooltip('新增译文替换'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, '原词（支持 | 合并多词）'),
        '其他人',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '替换为（留空表示删除该词）'),
        '其他同伴',
      );
      await tester.tap(find.widgetWithText(FilledButton, '保存').last);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));

      final loaded = await postReplaceRepo.loadForBook('book-tab');
      expect(loaded.book.rules, hasLength(1));
      expect(loaded.book.rules.single.from, '其他人');
      expect(loaded.book.rules.single.to, '其他同伴');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });
  });
}
