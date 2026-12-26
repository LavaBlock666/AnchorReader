import 'dart:async';
import 'dart:io';

import 'package:anchor_reader/app/palette.dart';
import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/repositories/worldbook_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/dictionary/lookup_token_rules_store.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/notes/unified_note.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/prompt_template.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:anchor_reader/domain/translation/worldbook_config.dart';
import 'package:anchor_reader/features/glossary/worldbook_editor_sheet.dart';
import 'package:anchor_reader/features/settings/prompt_template_editor_page.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:anchor_reader/features/settings/settings_page.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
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

class _RecordingEngine extends LlamaTranslationEngine {
  _RecordingEngine(this.handler);

  final Future<String> Function(int idx, String userPrompt) handler;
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
    return handler(idx, user);
  }
}

class _FakeThermalService extends SystemStatusService {
  @override
  Future<ThermalSnapshot> readThermalStatus() async => const ThermalSnapshot(
    level: ThermalLevel.none,
    batteryTempC: 31.0,
  );
}

class _FakeLookupTokenRulesStore extends LookupTokenRulesStore {
  _FakeLookupTokenRulesStore(this._file);

  final File _file;

  @override
  Future<LookupTokenRulesStatus> load({bool forceReload = false}) async {
    return LookupTokenRulesStatus(
      file: _file,
      rules: LookupTokenRules.defaults,
      rawJson: '{}',
      exists: true,
    );
  }
}

GlossaryTerm _term({
  required String id,
  required String source,
  required String target,
}) {
  final now = DateTime(2026, 12, 14);
  return GlossaryTerm(
    id: id,
    bookId: 'book-p27',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'location',
    typeLabel: termTypeLabelFor('location'),
    note: '',
    priority: 0,
    active: true,
    caseSensitive: false,
    attributes: const <String, String>{},
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('P2.7 Worldbook domain & repository', () {
    test('composeWorldbookText stacks collection before book and truncates at budget', () {
      final stacked = composeWorldbookText(
        collectionText: '合集设定：四族猫群。',
        bookText: '本书设定：第一人称视角。',
        maxChars: 600,
      );
      expect(stacked.truncated, isFalse);
      expect(stacked.text, '合集设定：四族猫群。\n\n本书设定：第一人称视角。');

      final longText = '设' * 850;
      final clipped = composeWorldbookText(
        collectionText: longText,
        bookText: '后半部分' * 60,
        maxChars: 1200,
      );
      expect(clipped.truncated, isTrue);
      expect(clipped.text.length, fixedWorldbookMaxChars);

      final defaultCapped = composeWorldbookText(
        collectionText: '设' * 1100,
        bookText: '',
      );
      expect(defaultCapped.truncated, isTrue);
      expect(defaultCapped.text.length, fixedWorldbookMaxChars);
    });

    test('WorldbookRepository persists settings and cleans up on deleteBook / deleteCollection', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final books = BookRepository(db);
      final worldbook = WorldbookRepository(db);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-wb',
          title: 'WB Book',
          filePath: '/tmp/wb.epub',
          fileSha256: 'sha-wb',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 14),
        ),
      );
      final col = await books.createCollection('Warriors');
      await books.moveBook('book-wb', col.id);

      await worldbook.saveCollectionText(col.id, 'Clans share StarClan.');
      await worldbook.saveBookText('book-wb', 'ThunderClan POV.');
      await worldbook.setEnabledForBook('book-wb', false);

      final data = await worldbook.loadForBook('book-wb');
      expect(data.collectionText, 'Clans share StarClan.');
      expect(data.bookText, 'ThunderClan POV.');
      expect(data.enabledForBook, isFalse);

      await books.deleteBook('book-wb');
      expect(await db.setting(WorldbookRepository.bookKey('book-wb')), isNull);
      expect(
        await db.setting(WorldbookRepository.enabledKey('book-wb')),
        isNull,
      );
      expect(
        await db.setting(WorldbookRepository.collectionKey(col.id)),
        'Clans share StarClan.',
      );

      await books.deleteCollection(col.id);
      expect(
        await db.setting(WorldbookRepository.collectionKey(col.id)),
        isNull,
      );
    });
  });

  group('P2.7 Options, PromptTemplate, PromptBuilder & Postprocessor', () {
    test('TranslationOptionsConfig round-trips P2.7/P2.9 fields and clamps bounds', () {
      const cfg = TranslationOptionsConfig(
        sentenceMergeMode: SentenceMergeMode.longChunk,
        slidingContextEnabled: false,
        slidingContextSentences: 3,
        translationStyleId: 'colloquial',
        temperature: 0.4,
        customPromptTemplate: '背景：{{worldbook}}\n原文：{{source}}',
      );
      final reparsed = TranslationOptionsConfig.parse(cfg.encode());
      expect(reparsed, cfg);

      final clamped = TranslationOptionsConfig.parse(
        '{"worldbookMaxChars": 5000, "slidingContextSentences": 99, "temperature": 2.5}',
      );
      expect(clamped.worldbookMaxChars, fixedWorldbookMaxChars);
      expect(clamped.slidingContextSentences, 6);
      expect(clamped.temperature, 1.0);
    });

    test('validatePromptTemplate enforces {{source}} and warns on unknown placeholders', () {
      expect(validatePromptTemplate('').isValid, isTrue);
      expect(validatePromptTemplate('   ').isValid, isTrue);

      final missingSource = validatePromptTemplate('只写了 {{glossary}}');
      expect(missingSource.isValid, isFalse);
      expect(missingSource.errorMessage, contains('{{source}}'));

      final unknown = validatePromptTemplate('{{foo}} -> {{source}}');
      expect(unknown.isValid, isTrue);
      expect(unknown.warnings, ['未识别占位符：{{foo}}']);
    });

    test('PromptBuilder puts worldbook at top, formats sliding context <=400 chars, and isolates fingerprints', () {
      final t = _term(id: '1', source: 'Winterfell', target: '临冬城');
      final builder = PromptBuilder();

      final baseline = builder.build(
        sourceText: 'Winterfell grew cold.',
        matches: [
          TermMatch(term: t, start: 0, end: 10, matchedText: 'Winterfell'),
        ],
      );

      final withWorldbookAndCtx = builder.build(
        sourceText: 'Winterfell grew cold.',
        matches: [
          TermMatch(term: t, start: 0, end: 10, matchedText: 'Winterfell'),
        ],
        worldbookText: '第一人称叙事；语气冷峻。',
        worldbookMaxChars: 600,
        contextEntries: const [
          ContextSentenceEntry(
            source: 'He looked north.',
            target: '他望向北方。',
          ),
          ContextSentenceEntry(
            source: 'Snow began to fall.',
          ),
        ],
      );

      expect(withWorldbookAndCtx.system, isEmpty);
      expect(
        withWorldbookAndCtx.user,
        startsWith('【背景信息】\n第一人称叙事；语气冷峻。'),
      );
      final wbPos = withWorldbookAndCtx.user.indexOf('【背景信息】');
      final ctxPos = withWorldbookAndCtx.user.indexOf('前文参考：');
      final glPos = withWorldbookAndCtx.user.indexOf('参考下面的翻译：');
      final srcPos = withWorldbookAndCtx.user.indexOf('Winterfell grew cold.');
      expect(wbPos, lessThan(ctxPos));
      expect(ctxPos, lessThan(glPos));
      expect(glPos, lessThan(srcPos));
      expect(
        withWorldbookAndCtx.user,
        contains('He looked north. —— 他望向北方。\nSnow began to fall.'),
      );
      expect(withWorldbookAndCtx.report.worldbookChars, 12);
      expect(withWorldbookAndCtx.report.contextChars, greaterThan(0));
      expect(withWorldbookAndCtx.fingerprint, isNot(baseline.fingerprint));

      final withTemplate = builder.build(
        sourceText: 'Winterfell grew cold.',
        matches: const [],
        worldbookText: '第一人称叙事',
        customPromptTemplate: '【设定】\n{{worldbook}}\n【正文】\n{{source}}',
      );
      expect(withTemplate.report.usedCustomTemplate, isTrue);
      expect(
        withTemplate.user,
        '【设定】\n【背景信息】\n第一人称叙事\n【正文】\nWinterfell grew cold.',
      );
      expect(withTemplate.fingerprint, isNot(withWorldbookAndCtx.fingerprint));

      // Sliding context respects 800-char cap.
      final cappedCtx = builder.build(
        sourceText: 'Next.',
        matches: const [],
        contextEntries: [
          ContextSentenceEntry(source: 'A' * 300, target: '译' * 200),
          ContextSentenceEntry(source: 'B' * 300, target: '句' * 200),
        ],
      );
      expect(cappedCtx.report.contextChars, lessThanOrEqualTo(800));
      expect(cappedCtx.report.truncated, isTrue);
    });

    test('TranslationPostprocessor strips leaked P2.7 headers/arrows without wiping valid output', () {
      final post = TranslationPostprocessor();

      final leakedMultiLine = post.apply(
        translated:
            '背景设定：第一人称视角\n'
            '前文参考：\nHe opened the door. => 他推开了门。\n'
            '参考下面的翻译：\n'
            'Ghost 翻译成 白灵\n'
            '白灵走进了风雪之中。',
        matchedTerms: const [],
        variantsByTerm: const {},
      );
      expect(leakedMultiLine.text, '白灵走进了风雪之中。');

      final inlinePrefix = post.apply(
        translated: '背景设定：雪花落在屋檐上。',
        matchedTerms: const [],
        variantsByTerm: const {},
      );
      expect(inlinePrefix.text, '雪花落在屋檐上。');
    });
  });

  group('P2.7 TranslationService integration', () {
    test('injects enabled stacked worldbook and rolling sliding context across sentences & blocks', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final notes = NoteRepository(db);
      final glossary = GlossaryRepository(db, notes);
      final translations = TranslationRepository(db);
      final books = BookRepository(db);
      final worldbook = WorldbookRepository(db);

      final dir = await Directory.systemTemp.createTemp('anchor_p27_svc_');
      addTearDown(() => dir.delete(recursive: true));
      final modelFile = File('${dir.path}/model.gguf')..writeAsBytesSync([1]);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-svc',
          title: 'Svc Book',
          filePath: '/tmp/svc.epub',
          fileSha256: 'sha-svc',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 14),
        ),
      );
      final col = await books.createCollection('Svc Col');
      await books.moveBook('book-svc', col.id);
      await worldbook.saveCollectionText(col.id, '合集世界观。');
      await worldbook.saveBookText('book-svc', '单书视角设定。');

      final engine = _RecordingEngine((idx, prompt) async => '译句${idx + 1}。');
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: glossary,
        translations: translations,
        worldbook: worldbook,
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

      await service.translateBlocks(
        bookId: 'book-svc',
        blocks: const ['First sentence. Second sentence.'],
        precedingContext: const [
          ContextSentenceEntry(source: 'Zero sentence.', target: '第零句。'),
        ],
      );

      expect(engine.prompts, hasLength(2));
      expect(
        engine.prompts[0],
        startsWith('【背景信息】\n合集世界观。\n\n单书视角设定。'),
      );
      expect(engine.prompts[0], contains('Zero sentence.'));
      expect(engine.prompts[0], isNot(contains('第零句。')));

      // Sentence 2 sees preceding source-only sentences without prior target text.
      expect(engine.prompts[1], contains('Zero sentence.'));
      expect(engine.prompts[1], contains('First sentence.'));
      expect(engine.prompts[1], isNot(contains('译句1。')));

      // Disabling worldbook omits it cleanly from prompts.
      await worldbook.setEnabledForBook('book-svc', false);
      await service.translateBlocks(
        bookId: 'book-svc',
        blocks: const ['Third sentence.'],
      );
      expect(engine.prompts, hasLength(3));
      expect(engine.prompts[2], isNot(contains('合集世界观')));
    });
  });

  group('P2.7 Widgets & 5-Section Settings', () {
    testWidgets('WorldbookEditorSheet loads, validates char count, and saves collection + book text', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final books = BookRepository(db);
      final worldbook = WorldbookRepository(db);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-sheet',
          title: 'Sheet Book',
          filePath: '/tmp/sheet.epub',
          fileSha256: 'sha-sheet',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 14),
        ),
      );
      final col = await books.createCollection('Series A');
      await books.moveBook('book-sheet', col.id);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bookRepositoryProvider.overrideWithValue(books),
            worldbookRepositoryProvider.overrideWithValue(worldbook),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => showWorldbookEditorSheet(
                      context,
                      bookId: 'book-sheet',
                      bookTitle: 'Sheet Book',
                      collectionId: col.id,
                      collectionName: col.name,
                      maxChars: 200,
                    ),
                    child: const Text('打开世界书'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开世界书'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, '本书世界书'),
        '第一人称冷硬叙事',
      );
      await tester.enterText(
        find.widgetWithText(TextField, '合集世界书（Series A）'),
        '古代冷兵器设定',
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('当前合计 17 / 200 字'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();

      final saved = await worldbook.loadForBook('book-sheet');
      expect(saved.bookText, '第一人称冷硬叙事');
      expect(saved.collectionText, '古代冷兵器设定');
      expect(saved.enabledForBook, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });

    testWidgets('PromptTemplateEditorPage validates {{source}}, inserts chips, previews live, and resets default', (tester) async {
      String? savedTemplate;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: PromptTemplateEditorPage(
            initialTemplate: '',
            onSave: (tpl) async => savedTemplate = tpl,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('实时渲染预览'), findsOneWidget);
      expect(
        find.textContaining('Winterfell stood quiet beneath the snow.'),
        findsOneWidget,
      );

      final editorFinder = find.widgetWithText(TextField, 'Prompt 模板');
      await tester.enterText(editorFinder, '仅有 {{worldbook}}');
      await tester.pumpAndSettle();
      expect(find.text('模板必须包含 {{source}} 占位符'), findsOneWidget);

      final saveButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, '保存'),
      );
      expect(saveButton.onPressed, isNull);

      await tester.tap(find.widgetWithText(ActionChip, '{{source}}'));
      await tester.pumpAndSettle();
      expect(find.text('模板必须包含 {{source}} 占位符'), findsNothing);

      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await tester.pumpAndSettle();
      expect(savedTemplate, '');
    });

    testWidgets('ReaderTranslationSettingsSection & SettingsPage expose all 5 consolidated sections cleanly', (tester) async {
      tester.view.physicalSize = const Size(1080, 4200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var worldbookTapped = false;
      var latestOptions = TranslationOptionsConfig.defaults;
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
                performancePreset: TranslationPerformancePreset.balanced,
                onPerformancePresetChanged: (_) {},
                translationOptions: latestOptions,
                onTranslationOptionsChanged: (next) => latestOptions = next,
                onOpenWorldbook: () => worldbookTapped = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('通用'), findsOneWidget);
      expect(find.text('模式与范围'), findsNothing);
      expect(find.text('译文样式'), findsOneWidget);
      expect(find.text('段落合并策略'), findsOneWidget);
      expect(find.text('术语与世界书'), findsOneWidget);
      expect(find.text('模型与温控'), findsOneWidget);
      expect(find.text('译风预设'), findsOneWidget);
      expect(find.text('分句合并力度'), findsNothing);
      expect(find.text('注入术语属性'), findsNothing);
      expect(find.textContaining('单句术语上限'), findsNothing);
      expect(find.textContaining('Temperature'), findsNothing);
      expect(find.textContaining('世界书字数上限'), findsNothing);
      expect(find.text('译文首行缩进'), findsNothing);
      for (final style in TranslationStyle.all) {
        expect(find.text(style.label), findsOneWidget);
      }

      await tester.tap(find.text('术语库、世界书与译文替换'));
      await tester.pumpAndSettle();
      expect(worldbookTapped, isTrue);

      // Re-pump with advancedMode: true to verify advanced translation knobs.
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(extensions: [AnchorColors.light]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReaderTranslationSettingsSection(
                advancedMode: true,
                translationMode: true,
                onTranslationModeChanged: (_) {},
                hideTranslations: false,
                onHideTranslationsChanged: (_) {},
                doubleTapAction: 'translate',
                onDoubleTapActionChanged: (_) {},
                performancePreset: TranslationPerformancePreset.balanced,
                onPerformancePresetChanged: (_) {},
                translationOptions: latestOptions,
                onTranslationOptionsChanged: (next) => latestOptions = next,
                onOpenWorldbook: () => worldbookTapped = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('高级翻译与上下文'), findsOneWidget);
      expect(find.textContaining('Temperature（采样温度）：0.0'), findsOneWidget);
      expect(
        find.text('前文上下文上限：300 字符（按整句截断，默认 300）'),
        findsOneWidget,
      );
      expect(find.text('自定义 Prompt 模板'), findsOneWidget);

      await tester.tap(find.text('滑动上下文'));
      await tester.pumpAndSettle();
      expect(latestOptions.slidingContextEnabled, isFalse);

      // Verify SettingsPage puts 词典与查词规则 as the 5th section in 翻译 panel.
      final tmp = Directory.systemTemp.createTempSync('anchor_settings_p27_');
      final fakeModel = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')
        ..writeAsBytesSync(List<int>.filled(16, 1));
      final fakeRulesFile = File('${tmp.path}/lookup_token_rules.json')
        ..writeAsStringSync('{}');
      const pathProviderChannel = MethodChannel(
        'plugins.flutter.io/path_provider',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProviderChannel,
        (call) async => tmp.path,
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final fakeManager = _FakeModelManager(db, fakeModel);
      final fakeEngine = _RecordingEngine((_, _) async => '译');
      final fakeService = TranslationService(
        modelManager: fakeManager,
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: fakeEngine,
        systemStatusService: _FakeThermalService(),
      );
      final fakeRulesStore = _FakeLookupTokenRulesStore(fakeRulesFile);
      final prefsController = StreamController<ReaderPreferences>.broadcast();
      addTearDown(() async {
        await prefsController.close();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathProviderChannel,
          null,
        );
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            modelManagerProvider.overrideWithValue(fakeManager),
            translationServiceProvider.overrideWithValue(fakeService),
            lookupTokenRulesStoreProvider.overrideWithValue(fakeRulesStore),
            noteDeletePolicyProvider.overrideWith(
              (ref) => Stream<NoteDeletePolicy>.value(NoteDeletePolicy.keep),
            ),
            readerPreferencesProvider.overrideWith((ref) async* {
              yield ReaderPreferences.defaults;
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
      await tester.tap(find.text('翻译'));
      await tester.pumpAndSettle();

      final yMode = tester.getTopLeft(find.text('通用')).dy;
      final yThermal = tester.getTopLeft(find.text('模型与温控')).dy;

      expect(yMode, lessThan(yThermal));

      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();
      expect(find.text('词典与查词规则'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });
  });
}
