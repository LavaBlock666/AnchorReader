import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/app/palette.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/core/widgets/fixed_viewport.dart';
import 'package:anchor_reader/core/widgets/keyboard_inset_padding.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/system/custom_font_service.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_codec.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_view_filter.dart';
import 'package:anchor_reader/domain/glossary/glossary_xlsx_codec.dart';
import 'package:anchor_reader/domain/reader/typography/font_config.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/domain/translation/post_replace_rules.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_preference.dart';
import 'package:anchor_reader/domain/translation/worldbook_config.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NoopEngine extends LlamaTranslationEngine {
  @override
  Future<String> translate({required String user, double temp = 0.0}) async =>
      '译文';
}

class _DummyThermalService extends SystemStatusService {
  const _DummyThermalService();

  @override
  Future<ThermalSnapshot> readThermalStatus() async => const ThermalSnapshot(
    level: ThermalLevel.none,
    batteryTempC: 30.0,
  );
}

class _DummyModelManager extends ModelManager {
  _DummyModelManager(super.db);
}

void main() {
  group('P2.13 IME rebuild isolation', () {
    testWidgets('KeyboardInsetPadding and FixedViewport isolate child from viewInsets frames', (tester) async {
      var childBuilds = 0;
      var fixedChildBuilds = 0;
      double? frozenBottomInsideFixed;
      final insetNotifier = ValueNotifier<double>(0.0);
      addTearDown(insetNotifier.dispose);

      final childWidget = Column(
        children: [
          KeyboardInsetPadding(
            child: Builder(
              builder: (_) {
                childBuilds++;
                return const SizedBox(height: 20, width: 20);
              },
            ),
          ),
          FixedViewport(
            child: Builder(
              builder: (ctx) {
                fixedChildBuilds++;
                frozenBottomInsideFixed = MediaQuery.of(ctx).viewInsets.bottom;
                return const SizedBox(height: 20, width: 20);
              },
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        ValueListenableBuilder<double>(
          valueListenable: insetNotifier,
          builder: (_, bottom, _) => MediaQuery(
            data: MediaQueryData(
              size: const Size(400, 800),
              viewInsets: EdgeInsets.only(bottom: bottom),
            ),
            child: MaterialApp(
              theme: buildAnchorTheme(),
              home: childWidget,
            ),
          ),
        ),
      );
      expect(childBuilds, 1);
      expect(fixedChildBuilds, 1);
      expect(frozenBottomInsideFixed, 0.0);

      // Simulate multiple 120Hz keyboard animation frames changing viewInsets.bottom.
      for (final inset in [80.0, 160.0, 260.0, 320.0]) {
        insetNotifier.value = inset;
        await tester.pump();
      }
      expect(childBuilds, 1);
      expect(fixedChildBuilds, 1);
      expect(frozenBottomInsideFixed, 0.0);
    });
  });

  group('P2.13 Prompt optimization & inheritSourceFormat gating', () {
    test('PromptBuilder puts 【背景信息】 top, 【待翻译文本】 middle, and official 【翻译任务】 at end with conditional delimiter', () {
      final builder = PromptBuilder();
      final resWithTag = builder.build(
        sourceText: 'He whispered <i>quietly</i>.',
        matches: const [],
        hasItalicTags: true,
        worldbookText: '猫武士设定',
        preferences: const ['对话口语化', '禁用翻译腔'],
      );
      final bgIdx = resWithTag.user.indexOf('【背景信息】');
      final srcIdx = resWithTag.user.indexOf('【待翻译文本】');
      final taskIdx = resWithTag.user.indexOf('【翻译任务】');
      expect(bgIdx, 0);
      expect(bgIdx, lessThan(srcIdx));
      expect(srcIdx, lessThan(taskIdx));
      expect(
        resWithTag.user,
        contains('你必须在译文中保留等量的分隔符，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。'),
      );
      expect(resWithTag.user, contains('1、对话口语化'));
      expect(resWithTag.user, contains('2、禁用翻译腔'));
      expect(resWithTag.user, contains('4、将【待翻译文本】翻译为中文，注意只需要输出翻译后的结果，不要额外解释。'));

      final resWithoutTag = builder.build(
        sourceText: 'He whispered quietly.',
        matches: const [],
        hasItalicTags: false,
        hasBoldTags: false,
        worldbookText: '猫武士设定',
        preferences: const ['对话口语化'],
      );
      expect(resWithoutTag.user, isNot(contains('格式分隔符')));
      expect(resWithoutTag.user, contains('【翻译任务】'));
    });

    test('TranslationService gates inline tags by inheritSourceFormat while preserving saved sub-switch', () {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final service = TranslationService(
        modelManager: _DummyModelManager(db),
        glossary: GlossaryRepository(db, NoteRepository(db)),
        translations: TranslationRepository(db),
        engine: _NoopEngine(),
        systemStatusService: const _DummyThermalService(),
        initialOptionsConfig: const TranslationOptionsConfig(
          preserveInlineFormatTags: true,
        ),
        initialInheritSourceFormat: false,
      );
      expect(service.optionsConfig.preserveInlineFormatTags, isTrue);
      expect(service.effectivePreserveInlineFormatTags, isFalse);

      service.updateInheritSourceFormat(true);
      expect(service.effectivePreserveInlineFormatTags, isTrue);
    });

    testWidgets('ReaderTranslationSettingsSection nests 句内局部格式保留 and 译文斜体样式 under 继承原文样式', (tester) async {
      var typo = TranslationTypographyConfig.defaults;
      var opts = TranslationOptionsConfig.defaults;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => ReaderTranslationSettingsSection(
                  translationMode: false,
                  onTranslationModeChanged: (_) {},
                  hideTranslations: false,
                  onHideTranslationsChanged: (_) {},
                  doubleTapAction: 'translate',
                  onDoubleTapActionChanged: (_) {},
                  translationTypography: typo,
                  onTranslationTypographyChanged: (next) =>
                      setState(() => typo = next),
                  translationOptions: opts,
                  onTranslationOptionsChanged: (next) =>
                      setState(() => opts = next),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('句内局部格式保留'), findsOneWidget);
      expect(find.text('译文斜体样式'), findsOneWidget);
      expect(find.text('字体区别'), findsOneWidget);

      await tester.ensureVisible(find.text('字体区别'));
      await tester.tap(find.text('字体区别'));
      await tester.pumpAndSettle();
      expect(typo.italicMode, TranslationItalicMode.fontSwitch);

      await tester.ensureVisible(find.text('继承原文样式'));
      await tester.tap(find.text('继承原文样式'));
      await tester.pumpAndSettle();
      expect(typo.inheritSourceFormat, isFalse);
      expect(find.text('句内局部格式保留'), findsNothing);
      expect(find.text('译文斜体样式'), findsNothing);
    });
  });

  group('P2.13 3-tier fonts, CTeX Chinese italic, and custom font import', () {
    test('3-tier font resolution, legacy JSON migration, and CTeX smart italic pairing', () {
      const customKai = CustomFontEntry(
        id: 'c1',
        displayName: '方正新楷体',
        fileName: 'c1.ttf',
        familyName: 'AnchorCustomFont_c1',
        addedAt: 1,
      );
      const customSong = CustomFontEntry(
        id: 'c2',
        displayName: '思源宋体',
        fileName: 'c2.ttf',
        familyName: 'AnchorCustomFont_c2',
        addedAt: 2,
      );

      // Legacy enum JSON -> canonical fontId
      final legacyBody = TypographySettings.parse('{"fontFamily":"serif"}');
      expect(legacyBody.fontId, AppFontCatalog.systemSerifId);
      expect(legacyBody.fontFamily, ReaderFontFamily.serif);

      final legacyTr = TranslationTypographyConfig.parse('{"fontFamily":"followBody"}');
      expect(legacyTr.fontId, AppFontCatalog.followBodyId);
      expect(legacyTr.italicMode, TranslationItalicMode.normal);

      // 3-tier cascade: UI -> Body -> Translation
      expect(
        AppFontCatalog.resolveTranslationFontFamily(
          AppFontCatalog.followBodyId,
          AppFontCatalog.followUiId,
          AppFontCatalog.literataId,
          const [],
        ),
        'Literata',
      );
      expect(
        AppFontCatalog.resolveTranslationFontFamily(
          AppFontCatalog.followUiId,
          AppFontCatalog.ebGaramondId,
          AppFontCatalog.interId,
          const [],
        ),
        'Inter',
      );

      // CTeX Chinese italic smart pairing
      expect(
        AppFontCatalog.resolveChineseItalicFontFamily(
          AppFontCatalog.systemSerifId,
          const [customKai, customSong],
        ),
        AppFontCatalog.lxgwWenKaiFamily,
      );
      expect(
        AppFontCatalog.resolveChineseItalicFontFamily(
          AppFontCatalog.lxgwWenKaiId,
          const [customKai, customSong],
        ),
        AppFontCatalog.zhuqueFangsongFamily,
      );
      expect(
        AppFontCatalog.resolveChineseItalicFontFamily(
          customKai.fontId,
          const [customKai, customSong],
        ),
        AppFontCatalog.zhuqueFangsongFamily,
      );
      expect(
        AppFontCatalog.resolveChineseItalicFontFamily(
          customSong.fontId,
          const [customKai, customSong],
        ),
        AppFontCatalog.lxgwWenKaiFamily,
      );

      final switchedStyle = AppFontCatalog.applyTranslationItalicStyle(
        const TextStyle(fontSize: 16, fontFamily: 'serif'),
        italicMode: TranslationItalicMode.fontSwitch,
        effectiveTranslationFontId: AppFontCatalog.systemSerifId,
        customFonts: const [],
      );
      expect(switchedStyle.fontStyle, FontStyle.normal);
      expect(switchedStyle.fontFamily, AppFontCatalog.lxgwWenKaiFamily);
    });

    test('CustomFontService validates magic bytes, persists, registers, and resets references on delete', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final docsDir = await Directory.systemTemp.createTemp('anchor_fonts_test_');
      addTearDown(() => docsDir.delete(recursive: true));

      final loadedFamilies = <String>[];
      final service = CustomFontService(
        db,
        documentsDirProvider: () async => docsDir,
        fontRegistrar: (family, bytes) async {
          loadedFamilies.add(family);
        },
      );

      // Rejects invalid bytes
      await expectLater(
        () => service.importFontBytes(
          originalFileName: 'bad.ttf',
          bytes: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]),
        ),
        throwsFormatException,
      );

      final fakeTtf = Uint8List.fromList(<int>[
        0x00, 0x01, 0x00, 0x00, 0x00, 0x0F, 0x00, 0x80, 0x00, 0x03, 0x00, 0x70,
        ...List<int>.filled(32, 0x41),
      ]);
      final entry = await service.importFontBytes(
        originalFileName: 'My_Reader_Serif.ttf',
        bytes: fakeTtf,
      );
      expect(entry.displayName, 'My Reader Serif');
      expect(loadedFamilies, contains(entry.familyName));

      final repo = BookRepository(db);
      await repo.setUiFontId(entry.fontId);
      await repo.setTypography(TypographySettings(fontId: entry.fontId));
      await repo.setTranslationTypography(
        TranslationTypographyConfig(fontId: entry.fontId),
      );

      await service.deleteCustomFont(entry.id);
      expect(await service.listCustomFonts(), isEmpty);
      expect(await repo.getUiFontId(), AppFontCatalog.systemId);
      expect((await repo.getTypography()).fontId, AppFontCatalog.systemId);
      expect(
        (await repo.getTranslationTypography()).fontId,
        AppFontCatalog.followBodyId,
      );
    });
  });

  group('P2.13 Glossary 3-in-1 multi-sheet Chinese XLSX, CSV & order preservation', () {
    test('XLSX uses Chinese headers + 2 sheets and round-trips terms, guidance mode, group, worldbook & preferences', () {
      final now = DateTime(2026, 12, 17, 10, 0);
      final terms = [
        GlossaryTerm(
          id: '1',
          bookId: 'b1',
          collectionId: null,
          source: 'Zebra',
          target: '斑马',
          typeKey: 'term',
          typeLabel: '专名',
          mode: GlossaryTermMode.fixed,
          groupName: '动物',
          note: '备注A',
          priority: 5,
          active: true,
          caseSensitive: false,
          attributes: const {'科目': '哺乳'},
          createdAt: now,
          updatedAt: now,
        ),
        GlossaryTerm(
          id: '2',
          bookId: 'b1',
          collectionId: null,
          source: 'padded',
          target: '轻步走过',
          typeKey: 'term',
          typeLabel: '专名',
          mode: GlossaryTermMode.guidance,
          groupName: '动作',
          note: '',
          priority: 5,
          active: true,
          caseSensitive: false,
          attributes: const {},
          createdAt: now,
          updatedAt: now,
        ),
      ];
      const extras = GlossaryExtrasSnapshot(
        worldbook: WorldbookData(
          collectionText: '合集背景',
          bookText: '本书背景',
          enabledForBook: false,
        ),
        preferences: [
          GlossaryPreferenceRecord(
            scope: TranslationPreferenceScope.global,
            enabled: true,
            text: '对话自然口语化',
          ),
          GlossaryPreferenceRecord(
            scope: TranslationPreferenceScope.book,
            enabled: false,
            text: '保留短句节奏',
          ),
        ],
        postReplaceRules: [
          PostReplaceRule(
            id: 'r1',
            from: '其他人',
            to: '其他同伴',
            scope: PostReplaceScope.book,
            enabled: true,
          ),
        ],
        bookExcludeSourceWords: ['human', 'person'],
        bookSubjectPack: SubjectReplacePack(
          enabled: true,
          noun: '狐',
          classifier: '只',
          disabledKeys: ['people'],
        ),
      );

      final xlsxBytes = encodeGlossaryXlsx(terms, extras: extras);
      // Verify Chinese sheet names & Chinese header columns in sheet1.xml
      final archive = ZipDecoder().decodeBytes(xlsxBytes);
      final wbXml = utf8.decode(
        archive.files.firstWhere((f) => f.name == 'xl/workbook.xml').content,
      );
      expect(wbXml, contains('name="术语表"'));
      expect(wbXml, contains('name="世界书与译文替换"'));
      final sheet1Xml = utf8.decode(
        archive.files.firstWhere((f) => f.name == 'xl/worksheets/sheet1.xml').content,
      );
      expect(sheet1Xml, contains('原文'));
      expect(sheet1Xml, contains('条目模式'));
      expect(sheet1Xml, contains('译法建议'));

      final parsed = parseGlossaryXlsx(
        xlsxBytes,
        defaultScope: GlossaryScope.book,
      );
      expect(parsed.entries, hasLength(2));
      expect(parsed.entries[0].draft.groupName, '动物');
      expect(parsed.entries[0].draft.mode, GlossaryTermMode.fixed);
      expect(parsed.entries[1].draft.groupName, '动作');
      expect(parsed.entries[1].draft.mode, GlossaryTermMode.guidance);
      expect(parsed.extras?.worldbook?.collectionText, '合集背景');
      expect(parsed.extras?.worldbook?.bookText, '本书背景');
      expect(parsed.extras?.worldbook?.enabledForBook, isFalse);
      expect(parsed.extras?.preferences, hasLength(2));
      expect(parsed.extras?.preferences[0].scope, TranslationPreferenceScope.global);
      expect(parsed.extras?.preferences[1].enabled, isFalse);
      expect(parsed.extras?.postReplaceRules, hasLength(1));
      expect(parsed.extras?.postReplaceRules.single.from, '其他人');
      expect(parsed.extras?.postReplaceRules.single.to, '其他同伴');
      expect(parsed.extras?.bookExcludeSourceWords, ['human', 'person']);
      expect(parsed.extras?.bookSubjectPack?.noun, '狐');
      expect(parsed.extras?.bookSubjectPack?.effectiveClassifier, '只');
      expect(parsed.extras?.bookSubjectPack?.enabled, isTrue);

      // CSV 3-in-1 parity
      final csv = encodeGlossaryCsv(terms, extras: extras, includeBom: false);
      final csvParsed = parseGlossaryImport(
        csv,
        defaultScope: GlossaryScope.book,
      );
      expect(csvParsed.entries[1].draft.mode, GlossaryTermMode.guidance);
      expect(csvParsed.extras?.worldbook?.bookText, '本书背景');
      expect(csvParsed.extras?.preferences, hasLength(2));
      expect(csvParsed.extras?.postReplaceRules, hasLength(1));
      expect(csvParsed.extras?.bookExcludeSourceWords, ['human', 'person']);
      expect(csvParsed.extras?.bookSubjectPack?.noun, '狐');
    });

    test('importDrafts preserves guidance mode and keeps exact file row order under updatedDesc', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-order',
          title: 'Order Book',
          filePath: '/tmp/o.epub',
          fileSha256: 'sha-o',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 17),
        ),
      );

      final repo = GlossaryRepository(db, NoteRepository(db));
      // Intentionally reverse-alphabetical order: Zebra, Middle, Alpha
      await repo.importDrafts(
        bookId: 'book-order',
        entries: const [
          GlossaryImportEntry(
            draft: GlossaryTermDraft(
              source: 'Zebra',
              target: '斑马',
              typeKey: 'term',
              typeLabel: '专名',
              scope: GlossaryScope.book,
              groupName: 'G1',
              mode: GlossaryTermMode.fixed,
            ),
          ),
          GlossaryImportEntry(
            draft: GlossaryTermDraft(
              source: 'Middle',
              target: '尽量按语境意译',
              typeKey: 'term',
              typeLabel: '专名',
              scope: GlossaryScope.book,
              groupName: 'G2',
              mode: GlossaryTermMode.guidance,
            ),
          ),
          GlossaryImportEntry(
            draft: GlossaryTermDraft(
              source: 'Alpha',
              target: '阿尔法',
              typeKey: 'term',
              typeLabel: '专名',
              scope: GlossaryScope.book,
              mode: GlossaryTermMode.fixed,
            ),
          ),
        ],
        defaultScope: GlossaryScope.book,
      );

      final stored = await repo.termsForBook('book-order');
      final sortedByTime = filterAndSortGlossaryTerms(
        stored,
        const GlossaryViewFilter(
          sortOrder: GlossarySortOrder.updatedDesc,
          ascending: false,
        ),
      );
      expect(
        sortedByTime.map((t) => t.source).toList(),
        const <String>['Zebra', 'Middle', 'Alpha'],
      );
      expect(sortedByTime[1].mode, GlossaryTermMode.guidance);
      expect(sortedByTime[1].groupName, 'G2');
    });
  });

  test('buildAnchorTheme applies UI fontFamily cleanly', () {
    final t = buildAnchorTheme(
      colors: AnchorColors.light,
      fontFamily: 'Literata',
    );
    expect(t.textTheme.bodyMedium?.fontFamily, 'Literata');
  });
}
