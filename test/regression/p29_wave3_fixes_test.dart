import 'dart:convert';
import 'dart:io';

import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/core/widgets/app_section_tab_bar.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/data/services/epub/epub_document_cache.dart';
import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/reader/epub/book_edit_overlay.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:anchor_reader/domain/reader/interaction/text_selection_range.dart';
import 'package:anchor_reader/domain/translation/inline_format_tags.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/features/favorites/word_favorites_page.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
    batteryTempC: 30.0,
  );
}

class _ScriptedEngine extends LlamaTranslationEngine {
  _ScriptedEngine(this._handler);

  final Future<String> Function(int idx, String user, double temp) _handler;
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

void main() {
  group('Wave 3: EPUB, overlay, inline tags & Chinese spacing cleanup', () {
    test('BookEditOverlay sanitizes/coalesces inlines, injectInlineFormatTags bridges gaps, and Postprocessor removes CJK tag spaces', () {
      expect(EpubDocumentCache.cacheVersion, 3);

      // 1. Saved overlay with stale separated runs and NBSP is cleaned on decode.
      final staleOverlay = BookEditOverlay(
        bookId: 'b1',
        updatedAt: DateTime(2026, 12, 15),
        chapterBlocks: const {},
      );
      expect(staleOverlay.isEmpty, isTrue);

      final parsedOverlay = BookEditOverlay.parse(
        jsonEncode(<String, Object?>{
          'version': 1,
          'bookId': 'b1',
          'updatedAt': '2026-12-15T12:00:00Z',
          'chapters': <String, Object?>{
            '0': <Object?>[
              <String, Object?>{
                'type': 'paragraph',
                'text': 'Warmth. How\u00A0did I get here?',
                'inlines': <Object?>[
                  <String, Object?>{'text': 'Warmth. '},
                  <String, Object?>{'text': 'How', 'italic': true},
                  <String, Object?>{'text': '\u00A0'},
                  <String, Object?>{'text': 'did I get here? ', 'italic': true},
                ],
              },
            ],
          },
        }),
      );
      expect(parsedOverlay, isNotNull);
      final blk = parsedOverlay!.chapterBlocks[0]!.single;
      expect(blk.text, 'Warmth. How did I get here?');
      final italicRuns = blk.inlines.where((r) => r.italic).toList();
      expect(italicRuns, hasLength(1));
      expect(italicRuns.single.text, 'How did I get here?');

      // 2. injectInlineFormatTags bridges isolated whitespace gap between italic spans,
      // and avoids inverting across a sentence boundary.
      final tagged = injectInlineFormatTags(
        text: 'Warmth. How did I get here?',
        inlines: const [
          EpubInline(text: 'Warmth. '),
          EpubInline(text: 'How', italic: true),
          EpubInline(text: ' '),
          EpubInline(text: 'did I get here?', italic: true),
        ],
      );
      expect(tagged.invertItalic, isFalse);
      expect(tagged.taggedText, 'Warmth. 「How did I get here?」');
      final decodedWarmth = validateAndNormalizeInlineTags(
        translated: '暖意。「我怎么会来到这里？」',
        expectItalic: true,
        expectBold: false,
      );
      expect(decodedWarmth.text, '暖意。<i>我怎么会来到这里？</i>');

      // 3. TranslationPostprocessor strips stray spaces around <i>/<b> and Chinese punct.
      final post = TranslationPostprocessor();
      final cleaned = post.apply(
        translated: '……保留住暖意。 <i>我怎么会</i> <i>来到这里？</i> New York 很冷。',
        matchedTerms: const [],
        variantsByTerm: const {},
        expectItalicTags: true,
      );
      expect(cleaned.text, '……保留住暖意。<i>我怎么会</i><i>来到这里？</i> New York 很冷。');

      final cleanedPlain = post.apply(
        translated: '她点点头。 “为什么？”',
        matchedTerms: const [],
        variantsByTerm: const {},
      );
      expect(cleanedPlain.text, '她点点头。“为什么？”');
    });

    test('Thunder EPUB Chapter 4 paragraph 2 parses without unusual spaces or split italic runs', () async {
      final f = File(
        r'D:\lib\~Warriors\Main Edition\M-8 A Starless Clan\8-4 Thunder.epub',
      );
      if (!f.existsSync()) return;
      final doc = await EpubParserService().parseBytes(f.readAsBytesSync());
      final matches = [
        for (final ch in doc.chapters)
          for (final blk in ch.blocks)
            if (blk.text.contains('How did I get here?')) blk,
      ];
      expect(matches, isNotEmpty);
      final target = matches.firstWhere((b) => b.text.contains('holding in her warmth'));
      expect(target.text, contains('holding in her warmth. How did I get here?'));
      final italicHow = target.inlines.where((r) => r.italic && r.text.contains('How')).toList();
      expect(italicHow, hasLength(1));
      expect(italicHow.single.text, 'How did I get here?');
    });
  });

  group('Wave 3: Tap lookup possessive, general script drift & interleaved selection', () {
    test('findBodyWordRangeAtOffset excludes trailing possessive \'s/’s while snapUnitRangeAtOffset keeps whole span', () {
      const text = 'Frostpaw\u2019s cloak brushed O\u2019Brien\'s shadow.';
      final hitFrost = findBodyWordRangeAtOffset(
        text,
        text.indexOf('F'),
        LookupTokenRules.defaults,
      );
      expect(hitFrost, isNotNull);
      expect(text.substring(hitFrost!.start, hitFrost.end), 'Frostpaw');

      final hitOnPossessiveS = findBodyWordRangeAtOffset(
        text,
        text.indexOf('\u2019') + 1,
        LookupTokenRules.defaults,
      );
      expect(hitOnPossessiveS, isNotNull);
      expect(text.substring(hitOnPossessiveS!.start, hitOnPossessiveS.end), 'Frostpaw');

      final hitOBrien = findBodyWordRangeAtOffset(
        text,
        text.indexOf('B'),
        LookupTokenRules.defaults,
      );
      expect(hitOBrien, isNotNull);
      expect(text.substring(hitOBrien!.start, hitOBrien.end), 'O\u2019Brien');

      final longPressSnap = snapUnitRangeAtOffset(
        text,
        text.indexOf('F'),
        LookupTokenRules.defaults,
      );
      expect(longPressSnap, isNotNull);
      expect(text.substring(longPressSnap!.start, longPressSnap.end), 'Frostpaw\u2019s');
    });

    test('hasUnexpectedForeignScript detects Cyrillic, Arabic, Thai, Greek, Japanese & Korean unless in source', () async {
      expect(hasUnexpectedForeignScript('She paused.', '她停下了 привет。'), isTrue);
      expect(hasUnexpectedForeignScript('She paused.', '她停下了 مرحبا。'), isTrue);
      expect(hasUnexpectedForeignScript('She paused.', '她停下了 สวัสดี。'), isTrue);
      expect(hasUnexpectedForeignScript('She paused.', '她停下了 αλφα。'), isTrue);
      expect(hasUnexpectedForeignScript('Drink at the café.', '去 café 喝一杯。'), isFalse);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final tmp = Directory.systemTemp.createTempSync('anchor_wave3_cyrillic_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final modelFile = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')..writeAsBytesSync([1]);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b-cyr',
          title: 'Cyr',
          filePath: '/tmp/cyr.epub',
          fileSha256: 'sha-cyr',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 15),
        ),
      );
      final engine = _ScriptedEngine((idx, user, temp) async {
        return idx == 0 ? '他走进了 дом 里。' : '他走进了屋子里。';
      });
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: _FakeThermalService(),
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(cooldownMs: 0),
        initialOptionsConfig: const TranslationOptionsConfig(temperature: 0.7),
      );

      final res = await service.translateBlocks(
        bookId: 'b-cyr',
        blocks: const ['He walked inside the house.'],
        manual: true,
      );
      expect(engine.calls, hasLength(2));
      expect(res.single.targetText, '他走进了屋子里。');
      await service.dispose();
    });

    test('interleaved sentence SelectableBlockRef slices sharing blockId/order support tap word & cross-sentence note highlights', () {
      const fullText = 'First sentence ends here. Second sentence follows.';
      const slice0 = SelectableBlockRef(
        id: 'ch0_b0_c0',
        order: 0,
        sourceText: fullText,
        sliceStart: 0,
        sliceEnd: 25,
      );
      const slice1 = SelectableBlockRef(
        id: 'ch0_b0_c0',
        order: 0,
        sourceText: fullText,
        sliceStart: 26,
        sliceEnd: 50,
      );

      // Single-tap word highlight on Sentence 1 matches slice1 only.
      const tapSelection = ReaderTextSelection(
        anchor: ReaderSelectionEndpoint(blockId: 'ch0_b0_c0', order: 0, start: 26, end: 32),
        focus: ReaderSelectionEndpoint(blockId: 'ch0_b0_c0', order: 0, start: 26, end: 32),
      );
      expect(tapSelection.rangeForBlock(slice0), isNull);
      expect(tapSelection.rangeForBlock(slice1), (start: 26, end: 32));

      // Multi-sentence persistent note highlight illuminates both slices & extracts full text.
      const noteHighlightSelection = ReaderTextSelection(
        anchor: ReaderSelectionEndpoint(blockId: 'ch0_b0_c0', order: 0, start: 6, end: 14),
        focus: ReaderSelectionEndpoint(blockId: 'ch0_b0_c0', order: 0, start: 33, end: 41),
      );
      expect(noteHighlightSelection.rangeForBlock(slice0), (start: 6, end: 25));
      expect(noteHighlightSelection.rangeForBlock(slice1), (start: 26, end: 41));
      expect(
        noteHighlightSelection.extractSelectedText([slice0, slice1]),
        'sentence ends here. Second sentence',
      );
    });
  });

  group('Wave 3: Unified AppSectionTabBar & per-model prompt templates', () {
    testWidgets('AppSectionTabBar unifies ReaderSettingsSegmentedBar and WordFavoritesPage tabs', (tester) async {
      var selectedSettingTab = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => ReaderSettingsSegmentedBar(
                selected: selectedSettingTab,
                onChanged: (idx) => setState(() => selectedSettingTab = idx),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(AppSectionTabBar), findsOneWidget);
      expect(find.byType(TabBar), findsOneWidget);
      await tester.tap(find.text('翻译'));
      await tester.pumpAndSettle();
      expect(selectedSettingTab, 2);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final favRepo = WordFavoritesRepository(db, NoteRepository(db));
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: WordFavoritesPage(repository: favRepo),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppSectionTabBar), findsOneWidget);
      expect(find.text('已收藏内容'), findsOneWidget);
      expect(find.text('全部笔记'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });

    test('TranslationOptionsConfig stores prompt templates per model and TranslationService uses active model template', () async {
      final cfg0 = TranslationOptionsConfig.defaults
          .withPromptTemplateForModel('Hy-MT3-1.8B-Q8_0.gguf', '【模型A】\n{{source}}')
          .withPromptTemplateForModel('Other-Model-Q4.gguf', '【模型B】\n{{source}}');

      expect(cfg0.promptTemplateForModel('Hy-MT3-1.8B-Q8_0.gguf'), '【模型A】\n{{source}}');
      expect(cfg0.promptTemplateForModel('Other-Model-Q4.gguf'), '【模型B】\n{{source}}');
      expect(cfg0.promptTemplateForModel('Unconfigured.gguf'), '');

      final roundTripped = TranslationOptionsConfig.parse(cfg0.encode());
      expect(roundTripped, cfg0);

      // Legacy migration from bare customPromptTemplate -> defaultModelKey.
      final legacy = TranslationOptionsConfig.parse(
        jsonEncode(<String, Object?>{'customPromptTemplate': '【旧版】\n{{source}}'}),
      );
      expect(
        legacy.promptTemplateForModel(TranslationOptionsConfig.defaultModelKey),
        '【旧版】\n{{source}}',
      );
      expect(legacy.promptTemplateForModel('Other-Model-Q4.gguf'), '');

      // TranslationService picks the file basename of resolveModelFile() as active model key.
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final tmp = Directory.systemTemp.createTempSync('anchor_wave3_model_tpl_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final modelBFile = File('${tmp.path}/Other-Model-Q4.gguf')..writeAsBytesSync([1]);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b-tpl',
          title: 'Tpl',
          filePath: '/tmp/tpl.epub',
          fileSha256: 'sha-tpl',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 15),
        ),
      );
      final engine = _ScriptedEngine((_, _, _) async => '测试译文。');
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelBFile),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: _FakeThermalService(),
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(cooldownMs: 0),
        initialOptionsConfig: cfg0,
      );

      await service.translateBlocks(
        bookId: 'b-tpl',
        blocks: const ['Look carefully.'],
        manual: true,
      );
      expect(engine.calls.single.user, '【模型B】\nLook carefully.');
      await service.dispose();
    });
  });
}
