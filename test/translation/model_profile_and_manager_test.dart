import 'dart:io';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/domain/translation/model_profile.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ModelProfile', () {
    test('detects families accurately across GGUF naming patterns', () {
      expect(
        ModelProfile.detectFamilyFromModelKey('Hy-MT3-1.8B-Q8_0.gguf'),
        ModelFamily.hyMt,
      );
      expect(
        ModelProfile.detectFamilyFromModelKey('Hunyuan-MT-7B-Q4_K_M.gguf'),
        ModelFamily.hyMt,
      );
      expect(
        ModelProfile.detectFamilyFromModelKey('Qwen3-4B-Instruct-Q4_K_M.gguf'),
        ModelFamily.generalChat,
      );
      expect(
        ModelProfile.detectFamilyFromModelKey('gemma-3-4b-it.gguf'),
        ModelFamily.generalChat,
      );
      expect(
        ModelProfile.detectFamilyFromModelKey('Sakura-1.5B-Qwen2.5-v1.0.gguf'),
        ModelFamily.sakura,
      );

      // Manual override wins over filename auto-detection.
      final overridden = ModelProfile.resolve(
        modelKey: 'Hy-MT3-1.8B-Q8_0.gguf',
        familyOverride: ModelFamily.generalChat,
      );
      expect(overridden.family, ModelFamily.generalChat);
      expect(overridden.supportsSystemPrompt, isTrue);
      expect(overridden.stripThinkingTags, isTrue);
    });

    test('PromptBuilder emits system prompt only for chat/sakura families and isolates fingerprint', () {
      final builder = PromptBuilder();
      final hyMt = builder.build(
        sourceText: 'Hello world.',
        matches: const [],
        modelProfile: ModelProfile.hyMt,
      );
      final qwen = builder.build(
        sourceText: 'Hello world.',
        matches: const [],
        modelProfile: ModelProfile.generalChat,
      );
      final sakura = builder.build(
        sourceText: 'Hello world.',
        matches: const [],
        modelProfile: ModelProfile.sakura,
      );

      expect(hyMt.system, isEmpty);
      expect(qwen.system, isNotEmpty);
      expect(sakura.system, isNotEmpty);
      expect(qwen.fingerprint, isNot(hyMt.fingerprint));
      expect(sakura.fingerprint, isNot(qwen.fingerprint));
      expect(qwen.report.systemChars, qwen.system.length);
    });

    test('stripThinkingBlocks and TranslationPostprocessor remove reasoning tags cleanly', () {
      expect(
        stripThinkingBlocks('<think>\n先分析语境……\n</think>\n你好，世界。'),
        '你好，世界。',
      );
      expect(
        stripThinkingBlocks('<think>未闭合思考内容……', stripUnclosed: true),
        isEmpty,
      );
      final post = TranslationPostprocessor().apply(
        translated: '<think>reasoning...</think>她推开了门。',
        matchedTerms: const [],
        variantsByTerm: const {},
        stripThinking: true,
      );
      expect(post.text, '她推开了门。');
    });

    test('TranslationOptionsConfig round-trips modelFamilyOverrides and contextChoices includes 8192', () {
      expect(ModelRuntimeConfig.contextChoices, contains(8192));
      const base = TranslationOptionsConfig();
      final updated = base.withFamilyOverrideForModel(
        'custom-4b.gguf',
        ModelFamily.sakura,
      );
      final reparsed = TranslationOptionsConfig.parse(updated.encode());
      expect(
        reparsed.familyOverrideForModel('custom-4b.gguf'),
        ModelFamily.sakura,
      );
      expect(reparsed.familyOverrideForModel('other.gguf'), isNull);
    });
  });

  group('ModelManager multi-GGUF support', () {
    test('lists multiple local GGUF files, switches active model, and sanitizes filenames', () async {
      final tmp = Directory.systemTemp.createTempSync('anchor_models_p37_');
      const pathProviderChannel = MethodChannel(
        'plugins.flutter.io/path_provider',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProviderChannel, (call) async => tmp.path);
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProviderChannel, null);
        await db.close();
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      final modelsDir = Directory('${tmp.path}/models')..createSync(recursive: true);
      final m1 = File('${modelsDir.path}/Hy-MT3-1.8B-Q8_0.gguf')
        ..writeAsBytesSync(List<int>.filled(64, 1));
      final m2 = File('${modelsDir.path}/Qwen3-4B-Instruct-Q4_K_M.gguf')
        ..writeAsBytesSync(List<int>.filled(128, 2));

      final manager = ModelManager(db);
      final initial = await manager.listModels();
      expect(initial, hasLength(2));
      expect(initial.first.key, 'Hy-MT3-1.8B-Q8_0.gguf');
      expect(initial.first.isActive, isTrue);
      expect(initial.last.detectedFamily, ModelFamily.generalChat);

      await manager.selectModel(m2);
      final switched = await manager.listModels();
      expect(switched.first.key, 'Qwen3-4B-Instruct-Q4_K_M.gguf');
      expect(switched.first.isActive, isTrue);
      expect((await manager.resolveModelFile())?.path, m2.path);

      // Deleting the active model clears config and falls back to the remaining model.
      await manager.deleteModel(m2);
      expect((await manager.resolveModelFile())?.path, m1.path);

      expect(
        ModelManager.sanitizeModelFileName('dir/sub:My Model.GGUF'),
        'sub_My Model.GGUF',
      );
      expect(
        ModelManager.sanitizeModelFileName('dir/sub/My Model.GGUF'),
        'My Model.GGUF',
      );
      expect(
        ModelManager.sanitizeModelFileName('custom_model'),
        'custom_model.gguf',
      );
    });
  });
}
