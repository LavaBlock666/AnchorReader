import 'dart:io';

import 'package:llamadart/llamadart.dart';

class LlamaTranslationEngine {
  LlamaEngine? _engine;
  String? _loadedPath;

  bool get isLoaded => _engine != null;

  Future<void> load(File file, {void Function(double? fraction)? onProgress}) async {
    if (_engine != null && _loadedPath == file.path) return;
    await dispose();

    _engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(file.path)),
      params: ModelParams(
        contextSize: 4096,
        device: ComputeDevice.cpu,
        numberOfThreads: 4,
        batchSize: 256,
        useMmap: true,
      ),
      onProgress: (progress) => onProgress?.call(progress.fraction),
    );
    _loadedPath = file.path;
  }

  Future<String> translate({required String user}) async {
    final engine = _engine;
    if (engine == null) {
      throw StateError('Llama engine is not loaded.');
    }
    // Hy-MT3 has no default system prompt; send the official user-only
    // terminology template as a single message.
    final messages = <LlamaChatMessage>[
      LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user),
    ];
    final completion = await engine
        .create(
          messages,
          params: const GenerationParams(
            temp: 0,
            maxTokens: 768,
            topP: 0.6,
            topK: 20,
            penalty: 1.05,
            stopSequences: <String>['<｜hy_place▁holder▁no▁2｜>'],
          ),
        )
        .collect();
    return completion.text.trim();
  }

  /// 停止当前生成；底层引擎会把未完成的流标记为取消。
  void cancelGeneration() {
    _engine?.cancelGeneration();
  }

  Future<void> dispose() async {
    final engine = _engine;
    _engine = null;
    _loadedPath = null;
    await engine?.dispose();
  }
}
