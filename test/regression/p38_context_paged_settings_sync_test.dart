import 'dart:async';
import 'dart:io';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/navigation/reader_annotations.dart';
import 'package:anchor_reader/domain/reader/navigation/reading_locator.dart';
import 'package:anchor_reader/domain/reader/translation/translation_block_style.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/reader/typography/font_config.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/domain/theme/app_theme_config.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:anchor_reader/features/settings/settings_page.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
        batteryTempC: 30.0,
      );
}

class _CapturePromptEngine extends LlamaTranslationEngine {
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
    prompts.add(user);
    return '测试译文。';
  }
}

void main() {
  group('Strict N-sentence sliding context', () {
    test('splitFineSentences never merges adjacent short sentences', () {
      const text = 'One. Two. Three. Four.';
      final fine = SentenceSplitter.splitFineSentences(text);
      expect(fine.map((s) => s.text).toList(), const [
        'One.',
        'Two.',
        'Three.',
        'Four.',
      ]);
    });

    test('TranslationService packs newest whole sentences within slidingContextMaxChars across merged blocks', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final dir = await Directory.systemTemp.createTemp('anchor_ctx_strict_');
      addTearDown(() => dir.delete(recursive: true));
      final modelFile = File('${dir.path}/model.gguf')..writeAsBytesSync([1]);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'b-ctx',
          title: 'Context Book',
          filePath: '/tmp/ctx.epub',
          fileSha256: 'sha-ctx',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 26),
        ),
      );

      final engine = _CapturePromptEngine();
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: GlossaryRepository(db, NoteRepository(db)),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: _FakeThermalService(),
        initialOptionsConfig: const TranslationOptionsConfig(
          sentenceMergeMode: SentenceMergeMode.longChunk,
          slidingContextMode: SlidingContextMode.sourceOnly,
          slidingContextMaxChars: 100,
        ),
      );

      const s1 = 'Seed sentence one carries plenty of earlier detail.';
      const s2 = 'Seed sentence two follows closely behind it.';
      const s3 = 'Seed sentence three ends the opening block.';
      const b1s1 = 'First alpha clause sets up the quiet room outside.';
      const b1s2 = 'Second beta clause pauses beside the wooden door.';
      const b1s3 = 'Third gamma clause listens for a soft footstep.';

      await service.translateBlocks(
        bookId: 'b-ctx',
        blocks: const [
          '$b1s1 $b1s2 $b1s3',
          'Target epsilon.',
        ],
        precedingContext: const [
          ContextSentenceEntry(source: '$s1 $s2 $s3'),
        ],
      );

      expect(engine.prompts.length, 2);
      final firstPrompt = engine.prompts[0];
      expect(firstPrompt, contains(s2));
      expect(firstPrompt, contains(s3));
      expect(firstPrompt, isNot(contains(s1)));

      final secondPrompt = engine.prompts[1];
      expect(secondPrompt, contains(b1s2));
      expect(secondPrompt, contains(b1s3));
      expect(secondPrompt, isNot(contains(b1s1)));
    });
  });

  group('Scroll->Paged locator & translation overhead compatibility', () {
    test('captureVisiblePagedLocator respects custom translation overheads and paginator forwards merge options', () {
      const paginator = ChapterPaginator();
      const blocks = <EpubBlock>[
        EpubBlock(type: EpubBlockType.paragraph, text: 'Alpha sentence. Beta sentence.'),
        EpubBlock(type: EpubBlockType.paragraph, text: 'Gamma target sentence.'),
      ];
      final pages = paginator.paginate(
        blocks: blocks,
        translations: const {0: '甲句。乙句。', 1: '丙句。'},
        styleFor: (_) => const TextStyle(fontSize: 18, height: 1.5),
        translationStyle: const TextStyle(fontSize: 16, height: 1.5),
        width: 320,
        height: 800,
        gap: 0,
        indentEmFor: (_) => 0,
        paragraphSpacingFor: (_) => 8,
        interleaveSentences: true,
        sentenceMergeMode: SentenceMergeMode.fine,
        maxTermsPerChunk: 4,
        preserveInlineFormatTags: false,
      );
      expect(pages, isNotEmpty);

      final loc = captureVisiblePagedLocator(
        page: pages.first,
        chapterIndex: 0,
        pageWidth: 320,
        visibleTopInPage: 0,
        visibleBottomInPage: 800,
        styleFor: (_) => const TextStyle(fontSize: 18, height: 1.5),
        translationStyle: const TextStyle(fontSize: 16, height: 1.5),
        indentEmFor: (_) => 0,
        textAlignFor: (_) => TextAlign.start,
        displayTextFor: (b) => b.text,
        boldFontWeight: FontWeight.w700,
        translationHorizontalOverhead: 48,
        translationVerticalOverhead: 44,
      );
      expect(loc.chapter, 0);
      expect(loc.block, 0);
    });
  });

  group('uiFontScale persistence & scoped section resets', () {
    test('uiFontScale clamps and persists across ReaderPreferences and BookRepository', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(db);

      expect(await repo.getUiFontScale(), 1.0);
      await repo.setUiFontScale(2.5);
      expect(await repo.getUiFontScale(), ReaderPreferences.maxUiFontScale);
      await repo.setUiFontScale(0.2);
      expect(await repo.getUiFontScale(), ReaderPreferences.minUiFontScale);
      await repo.setUiFontScale(1.15);
      final prefs = await repo.getReaderPreferences();
      expect(prefs.uiFontScale, 1.15);
    });

    test('resetReadingSettings, resetTypographySettings, and resetTranslationSettings isolate tabs and preserve user assets', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(db);

      const savedTheme = CustomThemeConfig(
        background: 0xFF123456,
        ink: 0xFFFFFFFF,
        translation: 0xFFCCCCCC,
        brand: 0xFFFF9900,
        cardRadius: 12,
      );
      await repo.setCustomTheme(savedTheme);
      await db.setSetting(
        ReaderPreferences.customFontsKey,
        CustomFontEntry.encodeList(const [
          CustomFontEntry(
            id: 'cf1',
            displayName: 'UserFont',
            fileName: 'cf1.ttf',
            familyName: 'AnchorCustomFont_cf1',
            addedAt: 1,
          ),
        ]),
      );

      // Mutate options on all 3 tabs
      await repo.setThemeId('night');
      await repo.setUiFontId(AppFontCatalog.literataId);
      await repo.setUiFontScale(1.2);
      await repo.setFontSize(26.0);
      await repo.setVerticalScroll(true);
      await repo.setDefaultHighlightColor(HighlightColor.rose);
      await repo.setTypography(
        TypographySettings.defaults.copyWith(
          fontId: AppFontCatalog.systemSerifId,
          fontWeight: 600,
          lineHeight: 2.5,
        ),
      );
      await repo.setKeepTranslationTogether(false);
      await repo.setTranslationBlockStyle(TranslationBlockStyle.card);
      await repo.setTranslationTypography(
        TranslationTypographyConfig.defaults.copyWith(
          fontId: AppFontCatalog.systemSansId,
          fontSizeScale: 1.15,
          serifUprightBold: false,
        ),
      );
      await repo.setTranslationOptions(
        const TranslationOptionsConfig(
          sentenceMergeMode: SentenceMergeMode.longChunk,
          sentenceInterleaveDisplay: true,
          retranslateSingleSentence: true,
          preserveInlineFormatTags: false,
          temperature: 0.4,
          customPromptTemplate: 'MY_TEMPLATE {{source}}',
        ),
      );
      await repo.setDoubleTapAction('lookup');
      await repo.setHideTranslations(true);
      await repo.setGlobalTranslationMode(true);
      await repo.setTranslationQueueSize(9);
      await repo.setModelRuntimeConfig(
        ModelRuntimeConfig.defaults.copyWith(contextSize: 4096),
      );

      // 1) Reset 阅读 -> preserves custom theme, custom fonts, layout, and translation tab.
      await repo.resetReadingSettings();
      var prefs = await repo.getReaderPreferences();
      expect(prefs.themeId, defaultThemeId);
      expect(prefs.customTheme, savedTheme);
      expect(prefs.customFonts.length, 1);
      expect(prefs.uiFontId, AppFontCatalog.systemId);
      expect(prefs.uiFontScale, 1.0);
      expect(prefs.fontSize, BookRepository.defaultFontSize);
      expect(prefs.verticalScroll, isFalse);
      expect(prefs.defaultHighlightColor, HighlightColor.amber);
      expect(prefs.typography.fontId, TypographySettings.defaults.fontId);
      expect(prefs.typography.lineHeight, 2.5); // owned by 排版
      expect(prefs.translationTypography.fontId, TranslationTypographyConfig.defaults.fontId);
      expect(prefs.translationTypography.fontSizeScale, 1.15); // owned by 排版
      expect(prefs.doubleTapAction, 'lookup'); // owned by 翻译

      // Re-set font choices so we can verify 排版 reset preserves them.
      await repo.setTypography(
        prefs.typography.copyWith(
          fontId: AppFontCatalog.systemSerifId,
          fontWeight: 600,
        ),
      );
      await repo.setTranslationTypography(
        prefs.translationTypography.copyWith(
          fontId: AppFontCatalog.systemSansId,
        ),
      );

      // 2) Reset 排版 -> preserves font choices & 翻译 tab options.
      await repo.resetTypographySettings();
      prefs = await repo.getReaderPreferences();
      expect(prefs.typography.lineHeight, TypographySettings.defaults.lineHeight);
      expect(prefs.typography.fontId, AppFontCatalog.systemSerifId);
      expect(prefs.typography.fontWeight, 600);
      expect(prefs.keepTranslationTogether, isTrue);
      expect(prefs.translationBlockStyle, TranslationBlockStyle.quote);
      expect(prefs.translationTypography.fontId, AppFontCatalog.systemSansId);
      expect(prefs.translationTypography.fontSizeScale, TranslationTypographyConfig.defaults.fontSizeScale);
      expect(prefs.translationTypography.serifUprightBold, isTrue);
      expect(prefs.translationOptions.sentenceInterleaveDisplay, isFalse);
      expect(prefs.translationOptions.retranslateSingleSentence, isFalse);
      expect(prefs.translationOptions.preserveInlineFormatTags, isTrue);
      expect(prefs.translationOptions.temperature, 0.4); // owned by 翻译
      expect(prefs.translationOptions.sentenceMergeMode, SentenceMergeMode.longChunk);

      // 3) Reset 翻译 -> preserves custom prompt template & 排版 options.
      await repo.setTranslationOptions(
        prefs.translationOptions.copyWith(sentenceInterleaveDisplay: true),
      );
      await repo.resetTranslationSettings();
      prefs = await repo.getReaderPreferences();
      expect(prefs.translationMode, isFalse);
      expect(prefs.hideTranslations, isFalse);
      expect(prefs.doubleTapAction, 'translate');
      expect(prefs.translationQueueSize, ReaderPreferences.defaultTranslationQueueSize);
      expect(prefs.modelRuntimeConfig, ModelRuntimeConfig.defaults);
      expect(prefs.translationOptions.sentenceMergeMode, SentenceMergeMode.balanced);
      expect(prefs.translationOptions.temperature, TranslationOptionsConfig.defaultTemperature);
      expect(prefs.translationOptions.customPromptTemplate, 'MY_TEMPLATE {{source}}');
      expect(prefs.translationOptions.sentenceInterleaveDisplay, isTrue);
    });
  });

  group('Settings IA layout parity', () {
    testWidgets('places all 3 fonts + UI font scale in 阅读, gates italic switch by advancedMode in 排版, restores merge mode and drops 注入预算 in 翻译, with bottom 恢复默认 on all 3 tabs', (tester) async {
      tester.view.physicalSize = const Size(1080, 4200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      final prefsController = StreamController<ReaderPreferences>.broadcast();
      addTearDown(prefsController.close);

      try {
        final advPrefs = ReaderPreferences.defaults.copyWith(advancedMode: true);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              bookRepositoryProvider.overrideWithValue(repo),
              readerPreferencesProvider.overrideWith((ref) async* {
                yield advPrefs;
                yield* prefsController.stream;
              }),
            ],
            child: MaterialApp(
              theme: buildAnchorTheme(),
              home: const SettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tab 0: 阅读
        expect(find.text('界面字体'), findsOneWidget);
        expect(find.textContaining('界面字体大小：'), findsOneWidget);
        expect(find.text('正文字体'), findsOneWidget);
        expect(find.text('译文字体'), findsOneWidget);
        expect(find.text('导入本地字体…'), findsOneWidget);
        expect(find.text('屏蔽过短文内链接'), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('reset_section_阅读')), findsOneWidget);

        // Verify all 3 font pickers + import button precede the sliders.
        final yUiFont = tester.getTopLeft(find.text('界面字体')).dy;
        final yBodyFont = tester.getTopLeft(find.text('正文字体')).dy;
        final yTransFont = tester.getTopLeft(find.text('译文字体')).dy;
        final yImportFont = tester.getTopLeft(find.text('导入本地字体…')).dy;
        final yUiScale = tester.getTopLeft(find.textContaining('界面字体大小：')).dy;
        final yFontSize = tester.getTopLeft(find.textContaining('字号：')).dy;
        expect(yUiFont, lessThan(yBodyFont));
        expect(yBodyFont, lessThan(yTransFont));
        expect(yTransFont, lessThan(yImportFont));
        expect(yImportFont, lessThan(yUiScale));
        expect(yUiScale, lessThan(yFontSize));

        // Verify 亮度跟随系统 sits above 亮度： slider label.
        final yFollowBrightness = tester.getTopLeft(find.text('亮度跟随系统')).dy;
        final yBrightnessLabel = tester.getTopLeft(find.textContaining('亮度：')).dy;
        expect(yFollowBrightness, lessThan(yBrightnessLabel));

        // Tab 1: 排版
        await tester.tap(find.text('排版').first);
        await tester.pumpAndSettle();
        expect(find.text('正文字体'), findsNothing);
        expect(find.text('译文字体'), findsNothing);
        expect(find.text('导入本地字体…'), findsNothing);
        final yHighlight = tester.getTopLeft(find.text('译文术语高亮')).dy;
        final yItalic = tester.getTopLeft(find.text('译文斜体样式以字体区别')).dy;
        expect(yHighlight, lessThan(yItalic));
        expect(find.textContaining('对照样张：'), findsNothing);
        expect(find.byKey(const ValueKey<String>('reset_section_排版')), findsOneWidget);

        // Tab 2: 翻译
        await tester.tap(find.text('翻译').first);
        await tester.pumpAndSettle();
        expect(find.text('通用'), findsOneWidget);
        expect(find.text('模式与范围'), findsNothing);
        expect(find.text('段落合并策略'), findsOneWidget);
        expect(find.text('上下文长度（Context Size）'), findsOneWidget);
        expect(
          find.textContaining('前文上下文上限：300 字符'),
          findsOneWidget,
        );
        expect(find.text('注入预算（硬限制）'), findsNothing);
        expect(find.byKey(const ValueKey<String>('reset_section_翻译')), findsOneWidget);

        // Confirm dialog triggers reset safely
        await tester.ensureVisible(find.byKey(const ValueKey<String>('reset_section_翻译')));
        await tester.tap(find.byKey(const ValueKey<String>('reset_section_翻译')));
        await tester.pumpAndSettle();
        expect(find.text('恢复「翻译」默认设置'), findsOneWidget);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('恢复「翻译」默认设置'), findsNothing);

        // Non-advanced mode hides 屏蔽过短文内链接.
        prefsController.add(ReaderPreferences.defaults.copyWith(advancedMode: false));
        await tester.pumpAndSettle();
        await tester.tap(find.text('阅读').first);
        await tester.pumpAndSettle();
        expect(find.text('屏蔽过短文内链接'), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
      }
    });
  });

  group('Context char-budget truncation (v1.1.0)', () {
    test('selectContextByCharBudget packs newest whole sentences in chronological order', () {
      const entries = [
        ContextSentenceEntry(source: 'First older sentence is here.'),
        ContextSentenceEntry(source: 'Second middle sentence.'),
        ContextSentenceEntry(source: 'Third newest sentence.'),
      ];
      // Budget fits only last two sentences (23 + 1 + 22 = 46 <= 55).
      final picked = selectContextByCharBudget(entries, maxChars: 55);
      expect(picked.map((e) => e.source).toList(), [
        'Second middle sentence.',
        'Third newest sentence.',
      ]);
      // Very small or zero maxChars returns empty.
      expect(selectContextByCharBudget(entries, maxChars: 0), isEmpty);
      expect(selectContextByCharBudget(const [], maxChars: 300), isEmpty);
    });

    test('selectContextByCharBudget honors 1.35x soft cap and tail-trims at word boundary beyond it', () {
      final softSentence = 'alpha ' * 10 + 'end.'; // 64 chars <= 50 * 1.35 (67.5 -> 68)
      final softPicked = selectContextByCharBudget(
        [ContextSentenceEntry(source: softSentence)],
        maxChars: 50,
      );
      expect(softPicked, hasLength(1));
      expect(softPicked.single.source, softSentence.trim());

      final hugeSentence =
          'start one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen.';
      final trimmed = selectContextByCharBudget(
        [ContextSentenceEntry(source: hugeSentence)],
        maxChars: 40,
      );
      expect(trimmed, hasLength(1));
      expect(trimmed.single.source.length, lessThanOrEqualTo(40));
      expect(trimmed.single.source.endsWith('sixteen.'), isTrue);
      expect(hugeSentence.contains(trimmed.single.source), isTrue);
    });

    test('TranslationOptionsConfig migrates legacy slidingContextSentences and round-trips slidingContextMaxChars', () {
      final migrated = TranslationOptionsConfig.parse(
        '{"slidingContextSentences": 3}',
      );
      expect(migrated.slidingContextMaxChars, 450);

      final clampedHigh = TranslationOptionsConfig.parse(
        '{"slidingContextMaxChars": 2000}',
      );
      expect(clampedHigh.slidingContextMaxChars, 800);

      final clampedLow = TranslationOptionsConfig.parse(
        '{"slidingContextMaxChars": 20}',
      );
      expect(clampedLow.slidingContextMaxChars, 100);

      const explicit = TranslationOptionsConfig(slidingContextMaxChars: 500);
      final reparsed = TranslationOptionsConfig.parse(explicit.encode());
      expect(reparsed.slidingContextMaxChars, 500);
    });
  });
}
