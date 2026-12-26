import 'dart:io';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/reader/typography/font_config.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:drift/native.dart';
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

class _CapturingEngine extends LlamaTranslationEngine {
  final List<String> prompts = <String>[];
  bool loaded = true;

  @override
  bool get isLoaded => loaded;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    loaded = true;
  }

  @override
  Future<String> translate({required String user, double temp = 0.0}) async {
    prompts.add(user);
    return '译文。';
  }

  @override
  void cancelGeneration() {}

  @override
  Future<void> dispose() async {
    loaded = false;
  }
}

void main() {
  group('P3.3 #2/#12 SlidingContextMode', () {
    test('defaults to sourceOnly, migrates legacy boolean, encodes & round-trips', () {
      expect(
        TranslationOptionsConfig.defaults.slidingContextMode,
        SlidingContextMode.sourceOnly,
      );
      expect(TranslationOptionsConfig.defaults.slidingContextEnabled, isTrue);

      final legacyOff = TranslationOptionsConfig.parse('{"slidingContextEnabled":false}');
      expect(legacyOff.slidingContextMode, SlidingContextMode.off);
      expect(legacyOff.slidingContextEnabled, isFalse);

      final legacyOn = TranslationOptionsConfig.parse('{"slidingContextEnabled":true}');
      expect(legacyOn.slidingContextMode, SlidingContextMode.sourceOnly);

      final bilingual = TranslationOptionsConfig.defaults.copyWith(
        slidingContextMode: SlidingContextMode.sourceAndTarget,
      );
      expect(bilingual.slidingContextMode, SlidingContextMode.sourceOnly);
      expect(bilingual.slidingContextEnabled, isTrue);

      final legacyBilingual = TranslationOptionsConfig.parse(
        '{"slidingContextMode":"source_and_target","slidingContextSentences":3}',
      );
      expect(legacyBilingual.slidingContextMode, SlidingContextMode.sourceOnly);
      expect(legacyBilingual.slidingContextEnabled, isTrue);
      expect(legacyBilingual.slidingContextSentences, 3);
    });

    test('sliding context always injects source only even when target is provided', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final tmp = Directory.systemTemp.createTempSync('anchor_p33_ctx_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final modelFile = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')
        ..writeAsBytesSync([1]);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-ctx',
          title: 'Ctx Book',
          filePath: '/tmp/ctx.epub',
          fileSha256: 'sha-ctx',
          fileSize: 10,
          addedAt: DateTime(2026, 12, 23),
        ),
      );

      final engine = _CapturingEngine();
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: GlossaryRepository(db, NoteRepository(db)),
        translations: TranslationRepository(db),
        engine: engine,
        initialOptionsConfig: const TranslationOptionsConfig(
          sentenceSplitEnabled: false,
          slidingContextMode: SlidingContextMode.sourceOnly,
        ),
      );
      addTearDown(service.debugLog.dispose);

      await service.translateBlocks(
        bookId: 'book-ctx',
        blocks: const ['He walked slowly onward.'],
        precedingContext: const [
          ContextSentenceEntry(
            source: 'Earlier the river froze.',
            target: '错误的上文译文。',
          ),
        ],
        manual: true,
      );
      expect(engine.prompts.single, contains('Earlier the river froze.'));
      expect(engine.prompts.single, isNot(contains('错误的上文译文。')));

      service.updateOptionsConfig(
        service.optionsConfig.copyWith(slidingContextEnabled: false),
      );
      await service.translateBlocks(
        bookId: 'book-ctx',
        blocks: const ['He walked slowly onward.'],
        precedingContext: const [
          ContextSentenceEntry(
            source: 'Earlier the river froze.',
            target: '此前河水结冰了。',
          ),
        ],
        manual: true,
      );
      expect(engine.prompts.length, 2);
      expect(engine.prompts.last, isNot(contains('Earlier the river froze.')));
      expect(engine.prompts.last, isNot(contains('此前河水结冰了。')));
    });
  });

  group('P3.3 #28 Serif upright bold switch contrast for Chinese italics', () {
    test('TranslationTypographyConfig persists serifUprightBold (default true=600) and migrates legacy weight', () {
      const defaults = TranslationTypographyConfig.defaults;
      expect(defaults.serifUprightBold, isTrue);
      expect(defaults.serifUprightFontWeight, 600);

      final modified = defaults.copyWith(
        italicMode: TranslationItalicMode.fontSwitch,
        serifUprightBold: false,
      );
      final parsed = TranslationTypographyConfig.parse(modified.encode());
      expect(parsed, modified);
      expect(parsed.serifUprightBold, isFalse);
      expect(parsed.serifUprightFontWeight, 400);

      // Legacy numeric weight migration: <=400 -> false, >400 -> true.
      expect(
        TranslationTypographyConfig.parse('{"serifUprightFontWeight":400}')
            .serifUprightBold,
        isFalse,
      );
      expect(
        TranslationTypographyConfig.parse('{"serifUprightFontWeight":500}')
            .serifUprightBold,
        isTrue,
      );
      expect(
        TranslationTypographyConfig.parse('{"serifUprightFontWeight":600}')
            .serifUprightBold,
        isTrue,
      );
    });

    test('applyTranslationUprightStyle boosts serif upright to w600 only when fontSwitch + bold switch enabled while italic stays w400', () {
      const base = TextStyle(fontSize: 20, fontWeight: FontWeight.w400);

      expect(
        AppFontCatalog.isSerifTranslationFont(AppFontCatalog.systemSerifId, const []),
        isTrue,
      );
      expect(
        AppFontCatalog.isSerifTranslationFont(AppFontCatalog.literataId, const []),
        isTrue,
      );
      expect(
        AppFontCatalog.isSerifTranslationFont(AppFontCatalog.systemSansId, const []),
        isFalse,
      );
      expect(
        AppFontCatalog.isSerifTranslationFont(AppFontCatalog.interId, const []),
        isFalse,
      );

      // Normal mode leaves serif upright weight untouched.
      final normalUpright = AppFontCatalog.applyTranslationUprightStyle(
        base,
        italicMode: TranslationItalicMode.normal,
        effectiveTranslationFontId: AppFontCatalog.systemSerifId,
        customFonts: const [],
        serifUprightBold: true,
      );
      expect(normalUpright.fontWeight, FontWeight.w400);

      // fontSwitch + serif + bold=true bumps upright text to w600.
      final serifUpright = AppFontCatalog.applyTranslationUprightStyle(
        base,
        italicMode: TranslationItalicMode.fontSwitch,
        effectiveTranslationFontId: AppFontCatalog.systemSerifId,
        customFonts: const [],
        serifUprightBold: true,
      );
      expect(serifUpright.fontWeight, FontWeight.w600);

      // fontSwitch + serif + bold=false keeps upright text at w400.
      final serifUnbold = AppFontCatalog.applyTranslationUprightStyle(
        base,
        italicMode: TranslationItalicMode.fontSwitch,
        effectiveTranslationFontId: AppFontCatalog.systemSerifId,
        customFonts: const [],
        serifUprightBold: false,
      );
      expect(serifUnbold.fontWeight, FontWeight.w400);

      // fontSwitch + sans skips upright boost.
      final sansUpright = AppFontCatalog.applyTranslationUprightStyle(
        base,
        italicMode: TranslationItalicMode.fontSwitch,
        effectiveTranslationFontId: AppFontCatalog.systemSansId,
        customFonts: const [],
        serifUprightBold: true,
      );
      expect(sansUpright.fontWeight, FontWeight.w400);

      // fontSwitch italic stays w400 Kai for clear contrast against bold upright serif.
      final switchedItalic = AppFontCatalog.applyTranslationItalicStyle(
        serifUpright,
        italicMode: TranslationItalicMode.fontSwitch,
        effectiveTranslationFontId: AppFontCatalog.systemSerifId,
        customFonts: const [],
      );
      expect(switchedItalic.fontStyle, FontStyle.normal);
      expect(switchedItalic.fontFamily, AppFontCatalog.lxgwWenKaiFamily);
      expect(switchedItalic.fontWeight, FontWeight.w400);
    });

    testWidgets('settings section renders single sliding context switch and serif upright bold toggle', (tester) async {
      var opts = TranslationOptionsConfig.defaults;
      var typo = TranslationTypographyConfig.defaults;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SingleChildScrollView(
                child: ReaderTranslationSettingsSection(
                  showDisplayAndFormat: true,
                  advancedMode: true,
                  translationMode: true,
                  onTranslationModeChanged: (_) {},
                  hideTranslations: false,
                  onHideTranslationsChanged: (_) {},
                  doubleTapAction: 'translate',
                  onDoubleTapActionChanged: (_) {},
                  bodyFontId: AppFontCatalog.systemSerifId,
                  translationOptions: opts,
                  onTranslationOptionsChanged: (n) => setState(() => opts = n),
                  translationTypography: typo,
                  onTranslationTypographyChanged: (n) => setState(() => typo = n),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('滑动上下文'), findsOneWidget);
      expect(find.text('原文 + 译文'), findsNothing);
      expect(find.textContaining('译文预览：'), findsOneWidget);
      expect(find.textContaining('对照样张：'), findsNothing);
      expect(find.text('加粗衬线译文正体'), findsNothing);

      await tester.ensureVisible(find.text('译文斜体样式以字体区别'));
      await tester.tap(find.text('译文斜体样式以字体区别'));
      await tester.pumpAndSettle();
      expect(find.text('加粗衬线译文正体'), findsOneWidget);
      expect(find.textContaining('衬线译文正体字重：'), findsNothing);

      await tester.ensureVisible(find.text('加粗衬线译文正体'));
      await tester.tap(find.text('加粗衬线译文正体'));
      await tester.pumpAndSettle();
      expect(typo.serifUprightBold, isFalse);

      await tester.ensureVisible(find.text('滑动上下文'));
      await tester.tap(find.text('滑动上下文'));
      await tester.pumpAndSettle();
      expect(opts.slidingContextEnabled, isFalse);
      expect(opts.slidingContextMode, SlidingContextMode.off);
    });
  });
}
