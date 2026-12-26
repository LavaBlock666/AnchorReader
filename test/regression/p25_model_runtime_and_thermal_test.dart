import 'dart:async';
import 'dart:io';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/dictionary/lookup_token_rules_store.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_queue.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/notes/unified_note.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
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

  @override
  Future<ModelStatus> status() async => ModelStatus(
        file: _file,
        exists: true,
        sizeBytes: 1800000000,
      );
}

class _ControllableEngine extends LlamaTranslationEngine {
  bool _loaded = false;
  int loadCount = 0;
  int disposeCount = 0;
  ModelRuntimeConfig? lastConfig;
  Completer<void>? pendingDelay;

  @override
  bool get isLoaded => _loaded;

  @override
  ModelRuntimeConfig? get loadedConfig => lastConfig;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    loadCount++;
    lastConfig = config;
    _loaded = true;
  }

  @override
  Future<String> translate({required String user, double temp = 0.0}) async {
    final gate = pendingDelay;
    if (gate != null) {
      await gate.future;
    }
    return '测试译文';
  }

  @override
  Future<void> dispose() async {
    if (_loaded) disposeCount++;
    _loaded = false;
  }
}

class _FakeThermalService extends SystemStatusService {
  ThermalSnapshot snapshot = const ThermalSnapshot(
    level: ThermalLevel.none,
    batteryTempC: 31.0,
  );

  @override
  Future<ThermalSnapshot> readThermalStatus() async => snapshot;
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

Future<void> _seedBook(AppDatabase db) async {
  await db.insertBook(
    BooksCompanion.insert(
      id: 'b-p25',
      title: 'P2.5 Book',
      filePath: '/tmp/p25.epub',
      fileSha256: 'sha-p25',
      fileSize: 123,
      addedAt: DateTime(2026, 12, 14),
    ),
  );
}

void main() {
  group('P2.5 ModelRuntimeConfig & persistence', () {
    test('presets, KV cache FlashAttention coupling, signature & JSON round-trip', () {
      final power = ModelRuntimeConfig.forPreset(
        TranslationPerformancePreset.powerSaver,
      );
      expect(power.threads, 2);
      expect(power.contextSize, 2048);
      expect(power.batchSize, 128);
      expect(power.cooldownMs, 400);
      expect(power.recommendedQueueSize, 2);

      final perf = ModelRuntimeConfig.forPreset(
        TranslationPerformancePreset.performance,
      );
      expect(perf.threads, 4);
      expect(perf.contextSize, 4096);
      expect(perf.batchSize, 256);
      expect(perf.cooldownMs, 0);
      expect(perf.recommendedQueueSize, 6);

      // Q8_0 KV forces effectiveFlashAttention true even if flashAttention was false
      final forced = perf.copyWith(
        flashAttention: false,
        kvCacheQuantized: true,
      );
      expect(forced.effectiveFlashAttention, isTrue);

      final parsed = ModelRuntimeConfig.parse(
        perf.copyWith(
          experimentalVulkanGpu: true,
          loadPolicy: ModelLoadPolicy.onReaderEnter,
          unloadPolicy: ModelUnloadPolicy.immediateOnExit,
        ).encode(),
      );
      expect(parsed.preset, TranslationPerformancePreset.performance);
      expect(parsed.experimentalVulkanGpu, isTrue);
      expect(parsed.loadPolicy, ModelLoadPolicy.onReaderEnter);
      expect(parsed.unloadPolicy, ModelUnloadPolicy.immediateOnExit);
      expect(parsed.engineSignature, isNot(equals(power.engineSignature)));
    });

    test('BookRepository persists ModelRuntimeConfig and syncs preset queue size', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      addTearDown(db.close);

      final initial = await repo.getReaderPreferences();
      expect(initial.modelRuntimeConfig, ModelRuntimeConfig.defaults);

      await repo.applyModelPerformancePreset(
        TranslationPerformancePreset.powerSaver,
      );
      final updated = await repo.getReaderPreferences();
      expect(
        updated.modelRuntimeConfig.preset,
        TranslationPerformancePreset.powerSaver,
      );
      expect(updated.translationQueueSize, 2);
    });
  });

  group('P2.5 TranslationService thermal, cooldown, background & lifecycle', () {
    late AppDatabase db;
    late Directory tmp;
    late File fakeModel;
    late _ControllableEngine engine;
    late _FakeThermalService thermal;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await _seedBook(db);
      tmp = Directory.systemTemp.createTempSync('anchor_p25_srv_');
      fakeModel = File('${tmp.path}/fake_hy_mt3.gguf');
      fakeModel.writeAsBytesSync(List<int>.filled(64, 9));
      engine = _ControllableEngine();
      thermal = _FakeThermalService();
    });

    tearDown(() async {
      await db.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('applies normal cooldown & 2x/500ms floor on ThermalLevel.moderate', () async {
      var now = DateTime.utc(2026, 12, 14, 12, 0, 0);
      final sleeps = <Duration>[];
      final service = TranslationService(
        modelManager: _FakeModelManager(db, fakeModel),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: thermal,
        clock: () => now,
        sleeper: (d) async {
          sleeps.add(d);
          now = now.add(d);
        },
      );

      // Balanced default cooldownMs = 180
      await service.translateBlocks(
        bookId: 'b-p25',
        blocks: const ['Sentence one.', 'Sentence two.'],
        manual: false,
      );
      expect(sleeps.length, 1);
      expect(sleeps.single, const Duration(milliseconds: 180));

      // Advance >5s so 5s thermal cache refreshes, then run 2 sentences under moderate thermal
      now = now.add(const Duration(seconds: 6));
      thermal.snapshot = const ThermalSnapshot(
        level: ThermalLevel.moderate,
        batteryTempC: 42.5,
      );
      await service.translateBlocks(
        bookId: 'b-p25',
        blocks: const ['Sentence three.', 'Sentence four.'],
        manual: false,
      );
      expect(sleeps.last, const Duration(milliseconds: 500));
    });

    test('pauses auto-pretranslate on ThermalLevel.severe while allowing manual translate', () async {
      thermal.snapshot = const ThermalSnapshot(
        level: ThermalLevel.severe,
        batteryTempC: 47.0,
      );
      final service = TranslationService(
        modelManager: _FakeModelManager(db, fakeModel),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: thermal,
      );

      await expectLater(
        () => service.translateBlocks(
          bookId: 'b-p25',
          blocks: const ['Blocked auto sentence.'],
          manual: false,
        ),
        throwsA(isA<ThermalThrottledException>()),
      );

      final manualRes = await service.translateBlocks(
        bookId: 'b-p25',
        blocks: const ['Allowed manual sentence.'],
        manual: true,
      );
      expect(manualRes.single.targetText, '测试译文');
    });

    test('backgrounded cancels auto-pretranslate & lifecycle honours load/unload policies', () async {
      final service = TranslationService(
        modelManager: _FakeModelManager(db, fakeModel),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: thermal,
        initialRuntimeConfig: const ModelRuntimeConfig(
          loadPolicy: ModelLoadPolicy.onReaderEnter,
          unloadPolicy: ModelUnloadPolicy.immediateOnExit,
        ),
      );

      service.onReaderEntered();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.isLoaded, isTrue);
      expect(engine.loadCount, 1);

      service.onReaderExited();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(engine.isLoaded, isFalse);
      expect(engine.disposeCount, 1);

      // Manual load policy: cache miss auto skips, manual fails cleanly, cache hit works
      service.updateRuntimeConfig(
        const ModelRuntimeConfig(loadPolicy: ModelLoadPolicy.manual),
      );
      await expectLater(
        () => service.translateBlocks(
          bookId: 'b-p25',
          blocks: const ['Uncached sentence.'],
          manual: false,
        ),
        throwsA(isA<TranslationCancelled>()),
      );
      await expectLater(
        () => service.translateBlocks(
          bookId: 'b-p25',
          blocks: const ['Uncached sentence.'],
          manual: true,
        ),
        throwsA(isA<ModelNotLoadedException>()),
      );

      // Background immediately cancels pending non-manual tasks
      service.updateRuntimeConfig(ModelRuntimeConfig.defaults);
      engine.pendingDelay = Completer<void>();
      final autoFuture = service.translateBlocks(
        bookId: 'b-p25',
        blocks: const ['Backgrounded sentence.'],
        manual: false,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      service.setAppBackgrounded(true);
      engine.pendingDelay!.complete();
      await expectLater(autoFuture, throwsA(isA<TranslationCancelled>()));
    });
  });

  group('P2.5 SettingsPage runtime & advanced benchmark gating', () {
    testWidgets('shows 模型与温控 section and gates 运行基准测试 behind advancedMode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 3600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tmp = Directory.systemTemp.createTempSync('anchor_settings_p25_');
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
      final fakeEngine = _ControllableEngine();
      final fakeService = TranslationService(
        modelManager: fakeManager,
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: fakeEngine,
        systemStatusService: _FakeThermalService(),
      );
      final fakeRulesStore = _FakeLookupTokenRulesStore(fakeRulesFile);
      final prefsController = StreamController<ReaderPreferences>.broadcast();
      var currentPrefs = ReaderPreferences.defaults;
      addTearDown(() async {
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
              yield currentPrefs;
              yield* prefsController.stream;
            }),
          ],
          child: const MaterialApp(
            home: SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to 「翻译」 tab
      await tester.tap(find.text('翻译'));
      await tester.pumpAndSettle();

      expect(find.text('模型与温控'), findsOneWidget);
      expect(find.text('低温省电'), findsOneWidget);
      expect(find.text('均衡'), findsOneWidget);
      expect(find.text('性能优先'), findsOneWidget);
      expect(find.text('自定义推理参数'), findsNothing);

      expect(find.text('本地模型'), findsOneWidget);
      expect(find.text('检查中…'), findsNothing);
      expect(find.text('未找到'), findsNothing);
      expect(find.text('导入 GGUF 模型'), findsOneWidget);
      expect(find.text('运行基准测试'), findsNothing);
      expect(find.text('实验性 Vulkan GPU 卸载'), findsNothing);

      currentPrefs = currentPrefs.copyWith(advancedMode: true);
      prefsController.add(currentPrefs);
      await tester.pumpAndSettle();

      expect(find.text('运行基准测试'), findsNothing);
      expect(find.text('翻译调试记录'), findsOneWidget);
      expect(find.text('实验性 Vulkan GPU 卸载'), findsOneWidget);
      expect(find.text('上下文长度（Context Size）'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await prefsController.close();
      await fakeService.dispose();
      await fakeEngine.shutdown();
      await tester.runAsync(() => db.close());
    });
  });
}
