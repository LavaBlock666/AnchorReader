import 'dart:io';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/model_manager.dart';
import 'package:anchor_reader/data/services/translation_service.dart';
import 'package:anchor_reader/domain/reader/font_config.dart';
import 'package:anchor_reader/domain/reader/translation_typography.dart';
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
      final decoded = TranslationOptionsConfig.parse(bilingual.encode());
      expect(decoded.slidingContextMode, SlidingContextMode.sourceAndTarget);
      expect(decoded.slidingContextEnabled, isTrue);
    });

    test('sourceOnly strips target from prompt while sourceAndTarget keeps it', () async {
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
        service.optionsConfig.copyWith(
          slidingContextMode: SlidingContextMode.sourceAndTarget,
        ),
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
      expect(engine.prompts.last, contains('Earlier the river froze. —— 此前河水结冰了。'));
    });
  });

  group('P3.3 #28 Chinese italic contrast enhancements', () {
    test('TranslationTypographyConfig persists italicAccentColor & italicEmphasisBoost', () {
      const defaults = TranslationTypographyConfig.defaults;
      expect(defaults.italicAccentColor, isFalse);
      expect(defaults.italicEmphasisBoost, isFalse);

      final modified = defaults.copyWith(
        italicMode: TranslationItalicMode.fontSwitch,
        italicAccentColor: true,
        italicEmphasisBoost: true,
      );
      final parsed = TranslationTypographyConfig.parse(modified.encode());
      expect(parsed, modified);
      expect(parsed.italicAccentColor, isTrue);
      expect(parsed.italicEmphasisBoost, isTrue);
    });

    test('applyTranslationItalicStyle only applies accent & +0.04em boost under fontSwitch', () {
      const base = TextStyle(fontSize: 20, fontWeight: FontWeight.w400);
      const accent = Color(0xFFB3261E);

      final normalStyled = AppFontCatalog.applyTranslationItalicStyle(
        base,
        italicMode: TranslationItalicMode.normal,
        effectiveTranslationFontId: AppFontCatalog.systemSerifId,
        customFonts: const [],
        italicAccentColor: true,
        italicEmphasisBoost: true,
        accentColor: accent,
      );
      expect(normalStyled.fontStyle, FontStyle.italic);
      expect(normalStyled.color, isNull);
      expect(normalStyled.fontSize, 20);

      final switched = AppFontCatalog.applyTranslationItalicStyle(
        base,
        italicMode: TranslationItalicMode.fontSwitch,
        effectiveTranslationFontId: AppFontCatalog.systemSerifId,
        customFonts: const [],
        italicAccentColor: true,
        italicEmphasisBoost: true,
        accentColor: accent,
      );
      expect(switched.fontStyle, FontStyle.normal);
      expect(switched.fontFamily, AppFontCatalog.lxgwWenKaiFamily);
      expect(switched.color, accent);
      expect(switched.fontSize, closeTo(20.8, 1e-6));
      expect(switched.fontWeight, FontWeight.w500);
    });

    testWidgets('settings section renders 3-tier sliding context and fontSwitch sub-toggles + swatch', (tester) async {
      var opts = TranslationOptionsConfig.defaults;
      var typo = TranslationTypographyConfig.defaults;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SingleChildScrollView(
                child: ReaderTranslationSettingsSection(
                  translationMode: true,
                  onTranslationModeChanged: (_) {},
                  hideTranslations: false,
                  onHideTranslationsChanged: (_) {},
                  doubleTapAction: 'translate',
                  onDoubleTapActionChanged: (_) {},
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

      expect(find.text('仅原文'), findsOneWidget);
      expect(find.text('原文 + 译文'), findsOneWidget);
      expect(find.text('关闭'), findsAtLeastNWidgets(2));
      expect(find.textContaining('对照样张：'), findsOneWidget);
      expect(find.text('斜体叠加主题强调色'), findsNothing);

      await tester.ensureVisible(find.text('字体区别'));
      await tester.tap(find.text('字体区别'));
      await tester.pumpAndSettle();
      expect(find.text('斜体叠加主题强调色'), findsOneWidget);
      expect(find.text('斜体微调字重/字号（+0.04em）'), findsOneWidget);

      await tester.ensureVisible(find.text('斜体叠加主题强调色'));
      await tester.tap(find.text('斜体叠加主题强调色'));
      await tester.pumpAndSettle();
      expect(typo.italicAccentColor, isTrue);

      await tester.ensureVisible(find.text('原文 + 译文'));
      await tester.tap(find.text('原文 + 译文'));
      await tester.pumpAndSettle();
      expect(opts.slidingContextMode, SlidingContextMode.sourceAndTarget);
    });
  });
}
