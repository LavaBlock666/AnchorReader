import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_benchmark_service.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Run real-device P2.5 Hy-MT3-1.8B 20-sentence benchmark', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final modelManager = ModelManager(db);
    final engine = LlamaTranslationEngine();
    const sysStatus = SystemStatusService();
    final benchmark = ModelBenchmarkService(
      modelManager: modelManager,
      engine: engine,
      systemStatusService: sysStatus,
    );

    try {
      final report = await benchmark.runFullBenchmark(
        isCancelled: () => false,
        onProgress: (p) {
          debugPrint(
            '[BENCHMARK] ${p.completedSteps}/${p.totalSteps} ${p.message}',
          );
        },
      );
      debugPrint('===P25_BENCHMARK_MARKDOWN_BEGIN===');
      for (final line in report.markdown.split('\n')) {
        debugPrint(line);
      }
      debugPrint('===P25_BENCHMARK_MARKDOWN_END===');
      debugPrint('SAVED_PATH=${report.savedMarkdownPath}');
      expect(report.prefixModes.length, 2);
      expect(report.temperatureModes.length, 3);
      expect(report.tagModes.length, 2);
      expect(report.runtimeProbes.length, 3);
    } finally {
      await engine.shutdown();
      await db.close();
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  testWidgets('Run real-device P2.6 term attribute and note injection evaluation', (
    tester,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final modelManager = ModelManager(db);
    final engine = LlamaTranslationEngine();
    const sysStatus = SystemStatusService();
    final benchmark = ModelBenchmarkService(
      modelManager: modelManager,
      engine: engine,
      systemStatusService: sysStatus,
    );

    try {
      final report = await benchmark.runAttributeInjectionEvaluation(
        onProgress: (p) {
          debugPrint(
            '[P26_EVAL] ${p.completedSteps}/${p.totalSteps} ${p.message}',
          );
        },
      );
      debugPrint('===P26_EVAL_MARKDOWN_BEGIN===');
      for (final line in report.markdown.split('\n')) {
        debugPrint(line);
      }
      debugPrint('===P26_EVAL_MARKDOWN_END===');
      debugPrint('SAVED_PATH=${report.savedMarkdownPath}');
      expect(report.modes.length, 3);
    } finally {
      await engine.shutdown();
      await db.close();
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
