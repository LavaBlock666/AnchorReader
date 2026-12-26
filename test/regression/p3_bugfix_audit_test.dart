import 'dart:async';
import 'dart:io';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/reader/navigation/reader_annotations.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/reader/typography/visible_hyphenation.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_debug_log.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:anchor_reader/features/reader/selection_action_bar.dart';
import 'package:anchor_reader/features/settings/settings_page.dart';
import 'package:anchor_reader/features/settings/translation_debug_log_page.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _NoopEngine extends LlamaTranslationEngine {
  @override
  bool get isLoaded => false;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double fraction)? onProgress,
  }) async {}

  @override
  Future<String> translate({required String user, double temp = 0.0}) async =>
      '';
}

void main() {
  test('TranslationService.dispose disposes owned debugLog only', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    try {
      final notes = NoteRepository(db);
      final ownedService = TranslationService(
        modelManager: ModelManager(db),
        glossary: GlossaryRepository(db, notes),
        translations: TranslationRepository(db),
        engine: _NoopEngine(),
      );
      await ownedService.dispose();
      // Disposing an internally owned TranslationDebugLog closes its notifier.
      expect(
        () => ownedService.debugLog.clear(),
        returnsNormally,
      );
      expect(
        () => ownedService.debugLog.revision.addListener(() {}),
        throwsFlutterError,
      );

      final externalLog = TranslationDebugLog();
      final borrowedService = TranslationService(
        modelManager: ModelManager(db),
        glossary: GlossaryRepository(db, notes),
        translations: TranslationRepository(db),
        engine: _NoopEngine(),
        debugLog: externalLog,
      );
      await borrowedService.dispose();
      // External owner must still be able to listen and add records.
      var notified = 0;
      externalLog.revision.addListener(() => notified++);
      externalLog.add(
        TranslationDebugRecord(
          id: externalLog.allocateId(),
          timestamp: DateTime(2026, 12, 23),
          bookId: 'b',
          blockKey: 'canvas:0:0',
          sentenceIndex: 0,
          sentenceTotal: 1,
          sourceText: 'Hello.',
          taggedSourceText: 'Hello.',
          promptUser: 'prompt',
          matchedFixedTerms: const [],
          matchedGuidanceTerms: const [],
          contextEntries: const [],
          styleId: 'balanced',
          temperature: 0.0,
          topP: 0.9,
          topK: 20,
          penalty: 1.0,
          maxTokens: 256,
          contextSize: 2048,
          elapsedMs: 12,
          rawOutput: '你好。',
          finalOutput: '你好。',
        ),
      );
      expect(notified, 1);
      externalLog.dispose();
    } finally {
      await db.close();
    }
  });

  test('TranslationPostprocessor preserves multiple separate quote pairs in middleInside', () {
    final post = TranslationPostprocessor();

    final separatePairs = post.apply(
      translated: '“甲”和“乙”',
      matchedTerms: const [],
      variantsByTerm: const {},
      quotePosition: QuoteContinuationPosition.middleInside,
    );
    expect(separatePairs.text, '“甲”和“乙”');

    final nestedOuterWrapper = post.apply(
      translated: '“他说“快走”然后停下。”',
      matchedTerms: const [],
      variantsByTerm: const {},
      quotePosition: QuoteContinuationPosition.middleInside,
    );
    expect(nestedOuterWrapper.text, '他说“快走”然后停下。');
  });

  test('SentenceSplitter invariants hold on edge-case inputs across all merge modes', () {
    final inputs = <String>[
      '',
      '   \n\t  ',
      '...?!—',
      '“Unclosed outer quote with a very long sentence ' * 15,
      'Supercalifragilisticexpialidocious ' * 20,
      'Alpha Beta. Gamma Delta. Epsilon Zeta.',
      '“Hello,” she said. “Wait,” he replied, “don’t leave!”',
    ];
    for (final text in inputs) {
      for (final mode in SentenceMergeMode.values) {
        final spans = mode == SentenceMergeMode.fine
            ? const <({int start, int end})>[]
            : const <({int start, int end})>[
                (start: 0, end: 5),
                (start: 6, end: 10),
              ];
        final slices = SentenceSplitter.split(
          text,
          mergeMode: mode,
          fixedTermSpans: text.length > 15 ? spans : const [],
        );
        var prevEnd = 0;
        for (final s in slices) {
          expect(s.start, greaterThanOrEqualTo(prevEnd));
          expect(s.end, greaterThanOrEqualTo(s.start));
          expect(s.end, lessThanOrEqualTo(text.length));
          expect(text.substring(s.start, s.end), s.text);
          prevEnd = s.end;
        }
      }
    }
  });

  test('materializeVisibleHyphens handles edge cases with textScaler > 1 without throwing', () {
    const style = TextStyle(fontSize: 16, height: 1.5);
    expect(
      materializeVisibleHyphens(
        origText: '',
        candidateText: '',
        style: style,
        maxWidth: 120,
        textScaler: const TextScaler.linear(1.4),
      ),
      '',
    );
    const longNoHyphen =
        'Antidisestablishmentarianismwithoutanysofthyphensatall';
    final resultLong = materializeVisibleHyphens(
      origText: longNoHyphen,
      candidateText: longNoHyphen,
      style: style,
      maxWidth: 120,
      textScaler: const TextScaler.linear(1.3),
    );
    expect(resultLong, longNoHyphen);

    const candidate = 'in\u00ADter\u00ADna\u00ADtion\u00ADal\u00ADi\u00ADza\u00ADtion';
    final result = materializeVisibleHyphens(
      origText: 'internationalization',
      candidateText: candidate,
      style: style,
      maxWidth: 90,
      textScaler: const TextScaler.linear(1.3),
    );
    expect(result.contains('\u00AD'), isFalse);
  });

  testWidgets('narrow 360x640 viewport renders Library, Settings 4 tabs, DebugLog, and HighlightActionBar with zero overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = BookRepository(db);
    final debugLog = TranslationDebugLog();
    try {
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: 'A Very Long Sample Title For Narrow Screen Testing',
          filePath: '/tmp/a.epub',
          fileSha256: 'sha-a',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 1),
        ),
      );
      // 1. LibraryPage (including active title search + clear icon on 360px)
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const LibraryPage(seedSample: false),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'narrow');
      await tester.pumpAndSettle();
      expect(find.byTooltip('清空搜索'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. SettingsPage (all 4 tabs + ghost switch absent on Tab 1)
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final prefsController = StreamController<ReaderPreferences>.broadcast();
      addTearDown(prefsController.close);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
            readerPreferencesProvider.overrideWith(
              (ref) async* {
                yield ReaderPreferences.defaults;
                yield* prefsController.stream;
              },
            ),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (final tab in const ['排版', '翻译', '高级', '阅读']) {
        await tester.tap(find.text(tab).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'overflow on tab $tab');
      }

      // Ensure 句内局部格式保留 lives in Tab 1 (排版) under 继承原文样式, not Tab 2 (翻译).
      await tester.tap(find.text('排版').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('句内局部格式保留'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('句内局部格式保留'), findsOneWidget);

      await tester.tap(find.text('翻译').first);
      await tester.pumpAndSettle();
      expect(find.text('句内局部格式保留'), findsNothing);

      // 3. TranslationDebugLogPage (empty guard + populated expanded card)
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: TranslationDebugLogPage(debugLog: debugLog),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('复制全部 JSON'));
      await tester.pump();
      expect(find.text('当前无记录可复制'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));

      await tester.tap(find.byTooltip('清空记录'));
      await tester.pump();
      expect(find.text('当前无记录可清空'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));

      debugLog.add(
        TranslationDebugRecord(
          id: debugLog.allocateId(),
          timestamp: DateTime(2026, 12, 23, 12, 0),
          bookId: 'b1',
          blockKey: 'canvas:0:1',
          sentenceIndex: 0,
          sentenceTotal: 2,
          sourceText: 'He looked across the quiet clearing.',
          taggedSourceText: 'He looked across the quiet clearing.',
          promptUser: 'Prompt content ' * 30,
          matchedFixedTerms: const ['clearing => 空地'],
          matchedGuidanceTerms: const ['Clan => 群/族'],
          contextEntries: const ['Prev sentence.'],
          styleId: 'balanced',
          temperature: 0.2,
          topP: 0.9,
          topK: 20,
          penalty: 1.05,
          maxTokens: 256,
          contextSize: 2048,
          promptTokens: 88,
          cachedPromptTokens: 40,
          outputTokens: 22,
          elapsedMs: 412,
          foreignScriptRetried: true,
          rawOutput: '他望向寂静的空地。',
          finalOutput: '他望向寂静的空地。',
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('查看完整 Prompt 与详情'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // 4. HighlightActionBar at 360px
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: Center(
              child: HighlightActionBar(
                activeColor: HighlightColor.amber,
                colorDropdownOpen: false,
                onCopy: () {},
                onEdit: () {},
                onToggleColors: () {},
                onDelete: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    } finally {
      debugLog.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    }
  });
}
