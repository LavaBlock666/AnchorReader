import 'dart:async';

import 'package:anchor_reader/app/app.dart';
import 'package:anchor_reader/app/palette.dart';
import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/core/widgets/app_toast.dart';
import 'package:anchor_reader/data/models/shelf_book.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/reader/translation/translation_block_style.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/domain/theme/app_theme_config.dart';
import 'package:anchor_reader/domain/translation/translation_cache_key.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:anchor_reader/features/settings/custom_theme_editor_page.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('AppThemeConfig & normalization', () {
    test('normalizeThemeId maps legacy sepia to warm and falls back safely', () {
      expect(normalizeThemeId(null), defaultThemeId);
      expect(normalizeThemeId(''), defaultThemeId);
      expect(normalizeThemeId('sepia'), 'warm');
      expect(normalizeThemeId('warm'), 'warm');
      expect(normalizeThemeId('paper'), 'paper');
      expect(normalizeThemeId('green'), 'green');
      expect(normalizeThemeId('night'), 'night');
      expect(normalizeThemeId('custom'), 'custom');
      expect(normalizeThemeId('unknown-id'), defaultThemeId);
    });

    test('CustomThemeConfig round-trips JSON, enforces opaque alpha and clamps radius', () {
      const config = CustomThemeConfig(
        background: 0x112233, // transparent alpha in input
        ink: 0x00AABBCC,
        translation: 0x80DDEEFF,
        brand: 0x00FF8800,
        cardRadius: 14.0,
      );
      final encoded = config.encode();
      final decoded = CustomThemeConfig.parse(encoded);
      expect(decoded.background, 0xFF112233);
      expect(decoded.ink, 0xFFAABBCC);
      expect(decoded.translation, 0xFFDDEEFF);
      expect(decoded.brand, 0xFFFF8800);
      expect(decoded.cardRadius, 14.0);

      final clamped = CustomThemeConfig.parse(
        '{"bg": 16777215, "ink": 0, "translation": 0, "brand": 0, "radius": 99}',
      );
      expect(clamped.cardRadius, CustomThemeConfig.maxCardRadius);

      final minClamped = CustomThemeConfig.parse(
        '{"bg": 16777215, "ink": 0, "translation": 0, "brand": 0, "radius": 1}',
      );
      expect(minClamped.cardRadius, CustomThemeConfig.minCardRadius);

      expect(CustomThemeConfig.parse('{bad-json'), CustomThemeConfig.defaults);

      final nightPreset =
          appThemePresets.firstWhere((item) => item.id == 'night');
      final fromNight = CustomThemeConfig.fromPreset(nightPreset);
      expect(fromNight.background, nightPreset.background);
      expect(fromNight.toPreset().id, customThemeId);
      expect(fromNight.toPreset().isDark, isTrue);
    });

    test('AnchorColors and buildAnchorTheme detect brightness and propagate radius', () {
      for (final id in ['warm', 'paper', 'green']) {
        final preset = appThemePresets.firstWhere((item) => item.id == id);
        expect(preset.isDark, isFalse);
        final colors = AnchorColors.fromPreset(preset);
        final theme = buildAnchorTheme(colors: colors);
        expect(theme.brightness, Brightness.light);
        expect(colors.topBar, preset.brandColor);
        expect(
          (theme.cardTheme.shape as RoundedRectangleBorder).borderRadius,
          BorderRadius.circular(preset.cardRadius),
        );
      }

      final night = appThemePresets.firstWhere((item) => item.id == 'night');
      expect(night.isDark, isTrue);
      final nightColors = AnchorColors.fromPreset(night);
      final nightTheme = buildAnchorTheme(colors: nightColors);
      expect(nightTheme.brightness, Brightness.dark);
      expect(nightColors.topBar, isNot(nightColors.brand));
      expect(nightColors.topBar, isNot(nightColors.paper));
      expect(
        (nightTheme.dialogTheme.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(night.cardRadius),
      );

      // Contrast guard falls back to ink when publisher CSS text is invisible on dark bg.
      final guarded = adaptTextColorForBackground(
        const Color(0xFF15181C),
        const Color(0xFF15181C),
        night.inkColor,
      );
      expect(guarded, night.inkColor);
    });
  });

  group('TranslationBlockStyle', () {
    test('parses IDs, builds 5 distinct visual styles, and never alters cache keys', () {
      expect(TranslationBlockStyle.fromId(null), TranslationBlockStyle.quote);
      expect(TranslationBlockStyle.fromId('unknown'), TranslationBlockStyle.quote);
      for (final style in TranslationBlockStyle.values) {
        expect(TranslationBlockStyle.fromId(style.id), style);
      }

      final lightColors = AnchorColors.fromPreset(
        appThemePresets.firstWhere((item) => item.id == 'warm'),
      );
      final lightTheme = buildAnchorTheme(colors: lightColors);
      final darkColors = AnchorColors.fromPreset(
        appThemePresets.firstWhere((item) => item.id == 'night'),
      );
      final darkTheme = buildAnchorTheme(colors: darkColors);

      final decorations = <BoxDecoration>[
        for (final style in TranslationBlockStyle.values)
          buildTranslationBlockDecoration(
            style: style,
            theme: lightTheme,
            colors: lightColors,
          ),
      ];
      expect(decorations.toSet().length, TranslationBlockStyle.values.length);

      for (final style in TranslationBlockStyle.values) {
        final textStyle = buildTranslationTextStyle(
          style: style,
          baseStyle: const TextStyle(fontSize: 16, height: 1.6),
          colors: darkColors,
        );
        expect(textStyle.fontSize, 16);
        expect(textStyle.height, 1.6);
        final darkDeco = buildTranslationBlockDecoration(
          style: style,
          theme: darkTheme,
          colors: darkColors,
        );
        expect(darkDeco, isA<BoxDecoration>());
      }

      // Cache key depends only on LLM TranslationStyle, never TranslationBlockStyle.
      final keyA = TranslationCacheKey.build(
        bookId: 'b1',
        sourceHash: 'h1',
        glossaryFingerprint: 'g1',
        promptVersion: 'v1',
        modelId: 'm1',
        styleId: TranslationStyle.literary.id,
      );
      final keyB = TranslationCacheKey.build(
        bookId: 'b1',
        sourceHash: 'h1',
        glossaryFingerprint: 'g1',
        promptVersion: 'v1',
        modelId: 'm1',
        styleId: TranslationStyle.literary.id,
      );
      expect(keyA, keyB);
    });
  });

  group('BookRepository & preferences sync', () {
    test('persists themeId, customTheme, and translationBlockStyle across stream', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      addTearDown(db.close);

      final emissions = <ReaderPreferences>[];
      final sub = repo.watchReaderPreferences().listen(emissions.add);
      addTearDown(sub.cancel);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(emissions.last.themeId, defaultThemeId);
      expect(
        emissions.last.translationBlockStyle,
        TranslationBlockStyle.quote,
      );

      const custom = CustomThemeConfig(
        background: 0xFF102030,
        ink: 0xFFEFEFEF,
        translation: 0xFFAACCEE,
        brand: 0xFF5599FF,
        cardRadius: 10.0,
      );
      await repo.setCustomTheme(custom);
      await repo.setThemeId(customThemeId);
      await repo.setTranslationBlockStyle(TranslationBlockStyle.highContrast);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(emissions.last.themeId, customThemeId);
      expect(emissions.last.customTheme, custom);
      expect(
        emissions.last.translationBlockStyle,
        TranslationBlockStyle.highContrast,
      );
      expect(await repo.getThemeId(), customThemeId);
      expect(await repo.getCustomTheme(), custom);
      expect(
        await repo.getTranslationBlockStyle(),
        TranslationBlockStyle.highContrast,
      );

      await repo.resetCustomTheme();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await repo.getCustomTheme(), CustomThemeConfig.defaults);
    });
  });

  group('Theme & Settings widgets', () {
    testWidgets('AnchorReaderApp updates MaterialApp theme live on DB changes', (tester) async {
      final prefsController = StreamController<ReaderPreferences>.broadcast();
      addTearDown(prefsController.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            readerPreferencesProvider.overrideWith(
              (ref) => prefsController.stream,
            ),
            shelfProvider.overrideWith(
              (ref) => Stream<List<ShelfBook>>.value(const <ShelfBook>[]),
            ),
            collectionsProvider.overrideWith(
              (ref) => Stream<List<CollectionRow>>.value(
                const <CollectionRow>[],
              ),
            ),
          ],
          child: const AnchorReaderApp(seedSample: false),
        ),
      );
      prefsController.add(ReaderPreferences.defaults);
      await tester.pumpAndSettle();

      var materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.theme!.brightness, Brightness.light);
      expect(materialApp.theme!.scaffoldBackgroundColor, const Color(0xFFF6F0E4));

      prefsController.add(
        ReaderPreferences.defaults.copyWith(themeId: 'night'),
      );
      await tester.pumpAndSettle();
      materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.theme!.brightness, Brightness.dark);
      expect(materialApp.theme!.scaffoldBackgroundColor, const Color(0xFF15181C));

      prefsController.add(
        ReaderPreferences.defaults.copyWith(
          themeId: customThemeId,
          customTheme: const CustomThemeConfig(
            background: 0xFFFAFAFA,
            ink: 0xFF111111,
            translation: 0xFF334455,
            brand: 0xFF2266AA,
            cardRadius: 8.0,
          ),
        ),
      );
      await tester.pumpAndSettle();
      materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.theme!.brightness, Brightness.light);
      expect(materialApp.theme!.scaffoldBackgroundColor, const Color(0xFFFAFAFA));
      expect(
        (materialApp.theme!.cardTheme.shape as RoundedRectangleBorder)
            .borderRadius,
        BorderRadius.circular(8.0),
      );
    });

    testWidgets('settings sections expose 4 presets + custom and 5 translation block presets', (tester) async {
      var editCustomTapped = 0;
      var selectedBlockStyle = TranslationBlockStyle.quote;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => Column(
                  children: [
                    ReaderReadingSettingsSection(
                      themeId: 'warm',
                      onThemeChanged: (_) {},
                      onEditCustomTheme: () => editCustomTapped++,
                      typography: TypographySettings.defaults,
                      onTypographyChanged: (_) {},
                      fontSize: 18,
                      onFontSizeChanged: (_) {},
                      brightness: -1,
                      onBrightnessChanged: (_) {},
                      verticalScroll: false,
                      onVerticalScrollChanged: (_) {},
                      volumePaging: true,
                      onVolumePagingChanged: (_) {},
                      edgePaging: true,
                      onEdgePagingChanged: (_) {},
                      edgeLeftNext: false,
                      onEdgeLeftNextChanged: (_) {},
                      toolbarHideSeconds: 3,
                      onToolbarHideSecondsChanged: (_) {},
                    ),
                    ReaderTranslationSettingsSection(
                      translationMode: false,
                      onTranslationModeChanged: (_) {},
                      hideTranslations: false,
                      onHideTranslationsChanged: (_) {},
                      doubleTapAction: 'translate',
                      onDoubleTapActionChanged: (_) {},
                      translationBlockStyle: selectedBlockStyle,
                      onTranslationBlockStyleChanged: (style) =>
                          setState(() => selectedBlockStyle = style),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final preset in appThemePresets) {
        expect(find.text(preset.name), findsOneWidget);
      }
      expect(find.text('自定义'), findsOneWidget);
      expect(find.text('自定义…'), findsOneWidget);
      await tester.tap(find.text('自定义…'));
      expect(editCustomTapped, 1);

      expect(find.text('译文样式'), findsOneWidget);
      expect(find.text('译文样式预览：叫我以实玛利，风轻声吹过。'), findsOneWidget);
      for (final style in TranslationBlockStyle.values) {
        expect(find.text(style.label), findsOneWidget);
      }
      await tester.ensureVisible(find.text('卡片'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('卡片'));
      await tester.pumpAndSettle();
      expect(selectedBlockStyle, TranslationBlockStyle.card);
    });

    testWidgets('CustomThemeEditorPage supports preset init, HEX input, reset, and save', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      CustomThemeConfig? savedConfig;
      var resetCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: CustomThemeEditorPage(
            initialConfig: CustomThemeConfig.defaults,
            translationBlockStyle: TranslationBlockStyle.card,
            onSave: (config) async {
              savedConfig = config;
            },
            onReset: () async {
              resetCount++;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('自动识别：浅色模式'), findsOneWidget);

      // Initialize from built-in 夜间 preset -> dark mode auto-detected.
      await tester.tap(find.text('夜间'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('自动识别：深色模式'), findsOneWidget);

      // Update background via HEX input back to bright white -> light mode + low contrast warning if needed.
      await tester.enterText(find.byType(TextField), '#FFFFFF');
      await tester.pumpAndSettle();
      expect(find.text('自动识别：浅色模式'), findsOneWidget);
      expect(find.textContaining('对比度偏低'), findsOneWidget);

      // Reset to default clears low-contrast warning.
      await tester.tap(find.text('恢复默认'));
      await tester.pumpAndSettle();
      expect(resetCount, 1);
      expect(find.textContaining('对比度偏低'), findsNothing);

      // Initialize from 护眼绿 and save.
      await tester.tap(find.text('护眼绿'), warnIfMissed: false);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存并应用'));
      await tester.pumpAndSettle();

      expect(savedConfig, isNotNull);
      expect(savedConfig!.background, 0xFFE8F1E4);

      dismissAppToast();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 3));
    });
  });
}
