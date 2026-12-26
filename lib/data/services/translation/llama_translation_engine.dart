import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:llamadart/llamadart.dart';

import '../../../domain/translation/model_profile.dart';
import '../../../domain/translation/model_runtime_config.dart';

enum LlamaEngineState {
  unloaded,
  loading,
  loaded,
  error,
}

class LlamaEngineStatus {
  const LlamaEngineStatus({
    required this.state,
    this.backendLabel = '未加载',
    this.loadProgress,
    this.fallbackNote,
    this.errorMessage,
  });

  final LlamaEngineState state;
  final String backendLabel;
  final double? loadProgress;
  final String? fallbackNote;
  final String? errorMessage;

  String get displayLabel => switch (state) {
        LlamaEngineState.unloaded => '未加载',
        LlamaEngineState.loading => loadProgress != null
            ? '加载中 ${(loadProgress! * 100).clamp(0, 100).round()}%'
            : '加载中…',
        LlamaEngineState.loaded => '已加载 · $backendLabel',
        LlamaEngineState.error => '加载失败',
      };
}

class LlamaInferenceResult {
  const LlamaInferenceResult({
    required this.text,
    this.usage,
    required this.elapsed,
  });

  final String text;
  final LlamaGenerationUsage? usage;
  final Duration elapsed;
}

class LlamaTranslationEngine {
  LlamaEngine? _engine;
  String? _loadedPath;
  ModelRuntimeConfig? _loadedConfig;
  Future<void>? _loadingFuture;
  String? _loadingPath;
  String? _loadingSignature;
  final ValueNotifier<LlamaEngineStatus> _status = ValueNotifier(
    const LlamaEngineStatus(state: LlamaEngineState.unloaded),
  );

  LlamaInferenceResult? _lastInferenceResult;
  ({double temp, double topP, int topK, double penalty, int maxTokens})?
      _lastSamplingParams;

  bool get isLoaded => _engine != null;
  ModelRuntimeConfig? get loadedConfig => _loadedConfig;
  LlamaEngineStatus get status => _status.value;
  ValueListenable<LlamaEngineStatus> get statusListenable => _status;
  LlamaInferenceResult? get lastInferenceResult => _lastInferenceResult;
  ({double temp, double topP, int topK, double penalty, int maxTokens})?
      get lastSamplingParams => _lastSamplingParams;

  void clearLastInferenceResult() {
    _lastInferenceResult = null;
    _lastSamplingParams = null;
  }

  ModelParams _buildParams(
    ModelRuntimeConfig config, {
    required bool tryGpu,
  }) {
    return ModelParams(
      contextSize: config.contextSize,
      device: tryGpu ? ComputeDevice.gpu : ComputeDevice.cpu,
      gpuLayers: tryGpu ? ModelParams.maxGpuLayers : 0,
      numberOfThreads: config.threads,
      numberOfThreadsBatch: config.effectiveBatchThreads,
      batchSize: config.batchSize,
      microBatchSize: config.effectiveMicroBatchSize,
      useMmap: true,
      flashAttention: config.effectiveFlashAttention
          ? FlashAttention.enabled
          : FlashAttention.disabled,
      cacheTypeK: config.kvCacheQuantized ? KvCacheType.q8_0 : KvCacheType.f16,
      cacheTypeV: config.kvCacheQuantized ? KvCacheType.q8_0 : KvCacheType.f16,
    );
  }

  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    if (_engine != null &&
        _loadedPath == file.path &&
        _loadedConfig?.engineSignature == config.engineSignature) {
      return;
    }
    final inFlight = _loadingFuture;
    if (inFlight != null) {
      if (_loadingPath == file.path &&
          _loadingSignature == config.engineSignature) {
        return inFlight;
      }
      await inFlight.catchError((Object _) {});
      if (_engine != null &&
          _loadedPath == file.path &&
          _loadedConfig?.engineSignature == config.engineSignature) {
        return;
      }
    }

    final future = _performLoad(file, config: config, onProgress: onProgress);
    _loadingFuture = future;
    _loadingPath = file.path;
    _loadingSignature = config.engineSignature;
    try {
      await future;
    } finally {
      if (identical(_loadingFuture, future)) {
        _loadingFuture = null;
        _loadingPath = null;
        _loadingSignature = null;
      }
    }
  }

  Future<void> _performLoad(
    File file, {
    required ModelRuntimeConfig config,
    void Function(double? fraction)? onProgress,
  }) async {
    await dispose();

    _status.value = const LlamaEngineStatus(
      state: LlamaEngineState.loading,
      backendLabel: '加载中',
    );

    void handleProgress(double? fraction) {
      _status.value = LlamaEngineStatus(
        state: LlamaEngineState.loading,
        backendLabel: '加载中',
        loadProgress: fraction,
      );
      onProgress?.call(fraction);
    }

    String backendLabel = 'CPU';
    String? fallbackNote;

    try {
      if (config.experimentalVulkanGpu) {
        try {
          _engine = await LlamaEngine.load(
            LlamaModel(ModelSource.path(file.path)),
            params: _buildParams(config, tryGpu: true),
            onProgress: (progress) => handleProgress(progress.fraction),
          );
          backendLabel = 'Vulkan GPU';
        } catch (gpuError) {
          await _engine?.dispose();
          _engine = null;
          final rawMsg = '$gpuError'.trim();
          final shortMsg = rawMsg.length > 80
              ? '${rawMsg.substring(0, 80)}…'
              : rawMsg;
          fallbackNote = 'Vulkan GPU 不可用（$shortMsg），已自动回退 CPU';
          _engine = await LlamaEngine.load(
            LlamaModel(ModelSource.path(file.path)),
            params: _buildParams(config, tryGpu: false),
            onProgress: (progress) => handleProgress(progress.fraction),
          );
          backendLabel = 'CPU (Vulkan 回退)';
        }
      } else {
        _engine = await LlamaEngine.load(
          LlamaModel(ModelSource.path(file.path)),
          params: _buildParams(config, tryGpu: false),
          onProgress: (progress) => handleProgress(progress.fraction),
        );
      }

      _loadedPath = file.path;
      _loadedConfig = config;
      _status.value = LlamaEngineStatus(
        state: LlamaEngineState.loaded,
        backendLabel: backendLabel,
        fallbackNote: fallbackNote,
      );
    } catch (error) {
      _engine = null;
      _loadedPath = null;
      _loadedConfig = null;
      _status.value = LlamaEngineStatus(
        state: LlamaEngineState.error,
        backendLabel: '加载失败',
        errorMessage: '$error',
      );
      rethrow;
    }
  }

  Future<LlamaInferenceResult> generate({
    required List<LlamaChatMessage> messages,
    double temp = 0,
    int maxTokens = 1024,
    double topP = 0.6,
    int topK = 20,
    double penalty = 1.05,
    List<String> stopSequences = const <String>['<｜hy_place▁holder▁no▁2｜>'],
  }) async {
    final engine = _engine;
    if (engine == null) {
      throw StateError('Llama engine is not loaded.');
    }
    final effectiveMaxTokens = _loadedConfig == null
        ? maxTokens
        : math.min(maxTokens, math.max(128, _loadedConfig!.contextSize - 256));
    _lastSamplingParams = (
      temp: temp,
      topP: topP,
      topK: topK,
      penalty: penalty,
      maxTokens: effectiveMaxTokens,
    );
    final sw = Stopwatch()..start();
    final completion = await engine
        .create(
          messages,
          params: GenerationParams(
            temp: temp,
            maxTokens: effectiveMaxTokens,
            topP: topP,
            topK: topK,
            penalty: penalty,
            stopSequences: stopSequences,
          ),
        )
        .collect();
    sw.stop();
    final result = LlamaInferenceResult(
      text: completion.text.trim(),
      usage: completion.usage,
      elapsed: sw.elapsed,
    );
    _lastInferenceResult = result;
    return result;
  }

  Future<String> translate({
    required String user,
    double temp = 0.0,
  }) async {
    final res = await generate(
      messages: <LlamaChatMessage>[
        LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user),
      ],
      temp: temp,
    );
    return res.text;
  }

  /// Profile-aware translation helper supporting single-turn `user`-only models
  /// (Hy-MT3) as well as `system` + `user` chat models (Qwen/Gemma/Sakura).
  Future<String> translateWithProfile({
    required String user,
    String system = '',
    required ModelProfile profile,
    double? tempOverride,
  }) async {
    final effectiveTemp = tempOverride ?? profile.defaultTemp;
    if (system.trim().isEmpty && profile.family == ModelFamily.hyMt) {
      return translate(user: user, temp: effectiveTemp);
    }
    final res = await generate(
      messages: <LlamaChatMessage>[
        if (system.trim().isNotEmpty)
          LlamaChatMessage.fromText(
            role: LlamaChatRole.system,
            text: system.trim(),
          ),
        LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user),
      ],
      temp: effectiveTemp,
      topP: profile.topP,
      topK: profile.topK,
      penalty: profile.penalty,
      stopSequences: profile.stopSequences,
    );
    return res.text;
  }

  /// 停止当前生成；底层引擎会把未完成的流标记为取消。
  void cancelGeneration() {
    _engine?.cancelGeneration();
  }

  Future<void> dispose() async {
    final engine = _engine;
    _engine = null;
    _loadedPath = null;
    _loadedConfig = null;
    _status.value = const LlamaEngineStatus(state: LlamaEngineState.unloaded);
    await engine?.dispose();
  }

  Future<void> shutdown() async {
    await dispose();
    _status.dispose();
  }
}
