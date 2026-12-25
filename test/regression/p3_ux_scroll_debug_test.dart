import 'dart:async';
import 'dart:io';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/core/widgets/smooth_scroll_behavior.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/translation/translation_queue.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/library/shelf_sort.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/translation_debug_log.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:anchor_reader/features/settings/settings_page.dart';
import 'package:anchor_reader/features/settings/translation_debug_log_page.dart';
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

class _QuickEngine extends LlamaTranslationEngine {
  int calls = 0;

  @override
  bool get isLoaded => true;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {}

  @override
  Future<String> translate({required String user, double temp = 0.0}) async {
    calls++;
    return '译文$calls。';
  }

  @override
  void cancelGeneration() {}

  @override
  Future<void> dispose() async {}
}

TranslationDebugRecord _record({
  required int id,
  required DateTime timestamp,
  String blockKey = 'canvas:0:0',
}) =>
    TranslationDebugRecord(
      id: id,
      timestamp: timestamp,
      bookId: 'b1',
      blockKey: blockKey,
      sentenceIndex: 0,
      sentenceTotal: 1,
      sourceText: 'Source $id',
      taggedSourceText: 'Source $id',
      promptUser: 'Prompt $id',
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
      elapsedMs: 10,
      rawOutput: 'Output $id',
      finalOutput: 'Output $id',
    );

void main() {
  test('TranslationDebugLog sorts strictly newest-first by timestamp then id desc', () {
    final log = TranslationDebugLog();
    addTearDown(log.dispose);
    log.add(_record(id: 1, timestamp: DateTime(2026, 12, 25, 10, 0, 1)));
    log.add(_record(id: 2, timestamp: DateTime(2026, 12, 25, 10, 0, 5)));
    log.add(_record(id: 3, timestamp: DateTime(2026, 12, 25, 10, 0, 3)));
    log.add(_record(id: 4, timestamp: DateTime(2026, 12, 25, 10, 0, 5)));

    expect(log.records.map((r) => r.id).toList(), [4, 2, 3, 1]);
    expect(log.recordsForBlock('canvas:0:0').map((r) => r.id).toList(), [4, 2, 3, 1]);
  });

  testWidgets('TranslationDebugLogPage exposes Prompt template shortcut button', (tester) async {
    final log = TranslationDebugLog();
    addTearDown(log.dispose);
    var opened = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAnchorTheme(),
        home: TranslationDebugLogPage(
          debugLog: log,
          onOpenPromptTemplate: () => opened++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('自定义 Prompt 模板'));
    await tester.pump();
    expect(opened, 1);
  });

  test('ReaderPreferences.translationDebugButton round-trips through BookRepository', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = BookRepository(db);

    expect(await repo.getTranslationDebugButton(), isFalse);
    await repo.setTranslationDebugButton(true);
    expect(await repo.getTranslationDebugButton(), isTrue);

    final prefs = ReaderPreferences.fromSettingsMap(const {
      ReaderPreferences.advancedModeKey: '1',
      ReaderPreferences.translationDebugButtonKey: '1',
    });
    expect(prefs.advancedMode, isTrue);
    expect(prefs.translationDebugButton, isTrue);
  });

  testWidgets('AnchorScrollBehavior returns SmoothScrollPhysics', (tester) async {
    late ScrollPhysics physics;
    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const AnchorScrollBehavior(),
        home: Builder(
          builder: (context) {
            physics = ScrollConfiguration.of(context).getScrollPhysics(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(physics, isA<SmoothScrollPhysics>());
  });

  test('TranslationService pauses auto translation and yields while scrolling', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final tmp = Directory.systemTemp.createTempSync('anchor_yield_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final modelFile = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')
      ..writeAsBytesSync([1]);
    await db.insertBook(
      BooksCompanion.insert(
        id: 'book-y',
        title: 'Yield Book',
        filePath: '/tmp/y.epub',
        fileSha256: 'sha-y',
        fileSize: 10,
        addedAt: DateTime(2026, 12, 25),
      ),
    );

    final sleeps = <Duration>[];
    final engine = _QuickEngine();
    final service = TranslationService(
      modelManager: _FakeModelManager(db, modelFile),
      glossary: GlossaryRepository(db, NoteRepository(db)),
      translations: TranslationRepository(db),
      engine: engine,
      initialOptionsConfig: const TranslationOptionsConfig(
        sentenceSplitEnabled: false,
      ),
      sleeper: (d) async => sleeps.add(d),
    );
    addTearDown(service.dispose);

    // Paused cancels non-manual auto translation.
    service.setAutoTranslationPaused(true);
    await expectLater(
      service.translateBlocks(
        bookId: 'book-y',
        blocks: const ['Hello world.'],
        manual: false,
      ),
      throwsA(isA<TranslationCancelled>()),
    );
    expect(engine.calls, 0);

    // Manual requests still execute while auto-translation is paused.
    final manualRes = await service.translateBlocks(
      bookId: 'book-y',
      blocks: const ['Hello manual.'],
      manual: true,
    );
    expect(manualRes.single.targetText, '译文1。');

    // Resume and verify UI-scrolling yields (capped via sleeper).
    service.setAutoTranslationPaused(false);
    service.setUiScrolling(true);
    final autoRes = await service.translateBlocks(
      bookId: 'book-y',
      blocks: const ['Hello scroll.'],
      manual: false,
    );
    expect(autoRes.single.targetText, '译文2。');
    expect(sleeps, isNotEmpty);
    service.setUiScrolling(false);
  });

  testWidgets('SettingsPage 高级 tab places 高级模式 at top with 翻译调试 sub-toggle', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = BookRepository(db);
    final prefsController = StreamController<ReaderPreferences>.broadcast();
    addTearDown(prefsController.close);

    try {
      final prefsAdv = ReaderPreferences.defaults.copyWith(
        advancedMode: true,
        translationDebugButton: true,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
            readerPreferencesProvider.overrideWith((ref) async* {
              yield prefsAdv;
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

      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();

      expect(find.text('高级模式'), findsOneWidget);
      expect(find.text('翻译调试'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('高级模式')).dy,
        lessThan(tester.getTopLeft(find.text('翻译调试')).dy),
      );
      expect(
        tester.getTopLeft(find.text('翻译调试')).dy,
        lessThan(tester.getTopLeft(find.text('开发与数据导出')).dy),
      );
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    }
  });

  testWidgets('SettingsPage defers body mount on first frame for smooth animation', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = BookRepository(db);
    final prefsController = StreamController<ReaderPreferences>.broadcast();
    addTearDown(prefsController.close);

    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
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

      // First frame renders only the TabBar so transitions never drop frames.
      expect(find.text('阅读'), findsOneWidget);
      expect(find.text('界面字体'), findsNothing);

      // After animation settles, tab 0 body mounts cleanly.
      await tester.pumpAndSettle();
      expect(find.text('界面字体'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    }
  });

  testWidgets('LibraryPage keeps SettingsPage alive across home tab switches', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = BookRepository(db);
    final prefsController = StreamController<ReaderPreferences>.broadcast();
    addTearDown(prefsController.close);

    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
            readerPreferencesProvider.overrideWith((ref) async* {
              yield ReaderPreferences.defaults;
              yield* prefsController.stream;
            }),
            shelfSortProvider.overrideWith(
              (ref) => Stream<ShelfSortConfig>.value(ShelfSortConfig.defaults),
            ),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const LibraryPage(seedSample: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Settings -> select 排版 tab.
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('排版'));
      await tester.pumpAndSettle();
      expect(find.text('正文字体'), findsAtLeastNWidgets(1));

      // Switch back to 书架 then back to 设置 -> 排版 stays active (kept alive).
      await tester.tap(find.byIcon(Icons.library_books_outlined).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
      expect(find.text('正文字体'), findsAtLeastNWidgets(1));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    }
  });
}
