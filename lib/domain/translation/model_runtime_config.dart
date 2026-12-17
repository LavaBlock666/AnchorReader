import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// 本地模型推理性能与温控档位。
enum TranslationPerformancePreset {
  powerSaver('power_saver', '低温省电'),
  balanced('balanced', '均衡'),
  performance('performance', '性能优先'),
  custom('custom', '自定义');

  const TranslationPerformancePreset(this.id, this.label);

  final String id;
  final String label;

  static TranslationPerformancePreset fromId(String? raw) {
    return TranslationPerformancePreset.values.firstWhere(
      (e) => e.id == raw,
      orElse: () => TranslationPerformancePreset.balanced,
    );
  }
}

/// 本地模型加载时机策略。
enum ModelLoadPolicy {
  onDemand('on_demand', '首次翻译按需'),
  onReaderEnter('on_reader_enter', '进入阅读页预加载'),
  manual('manual', '仅手动加载');

  const ModelLoadPolicy(this.id, this.label);

  final String id;
  final String label;

  static ModelLoadPolicy fromId(String? raw) {
    return ModelLoadPolicy.values.firstWhere(
      (e) => e.id == raw,
      orElse: () => ModelLoadPolicy.onDemand,
    );
  }
}

/// 退出阅读器后的模型内存回收策略。
enum ModelUnloadPolicy {
  idle3Min('idle_3min', '空闲 3 分钟卸载'),
  immediateOnExit('immediate_on_exit', '立即卸载'),
  keepResident('keep_resident', '常驻内存');

  const ModelUnloadPolicy(this.id, this.label);

  final String id;
  final String label;

  static ModelUnloadPolicy fromId(String? raw) {
    return ModelUnloadPolicy.values.firstWhere(
      (e) => e.id == raw,
      orElse: () => ModelUnloadPolicy.idle3Min,
    );
  }
}

/// `Hy-MT3-1.8B` 推理引擎、温控节流与生命周期运行时配置。
@immutable
class ModelRuntimeConfig {
  const ModelRuntimeConfig({
    this.preset = TranslationPerformancePreset.balanced,
    this.threads = 3,
    this.contextSize = 2048,
    this.batchSize = 192,
    this.cooldownMs = 180,
    this.flashAttention = true,
    this.kvCacheQuantized = true,
    this.experimentalVulkanGpu = false,
    this.thermalProtection = true,
    this.loadPolicy = ModelLoadPolicy.onDemand,
    this.unloadPolicy = ModelUnloadPolicy.idle3Min,
  });

  static const defaults = ModelRuntimeConfig();

  static const minThreads = 2;
  static const maxThreads = 8;
  static const contextChoices = <int>[1024, 2048, 3072, 4096];
  static const batchChoices = <int>[64, 128, 192, 256, 512];
  static const minCooldownMs = 0;
  static const maxCooldownMs = 1000;

  final TranslationPerformancePreset preset;
  final int threads;
  final int contextSize;
  final int batchSize;
  final int cooldownMs;
  final bool flashAttention;
  final bool kvCacheQuantized;
  final bool experimentalVulkanGpu;
  final bool thermalProtection;
  final ModelLoadPolicy loadPolicy;
  final ModelUnloadPolicy unloadPolicy;

  /// 开启 Q8_0 KV 量化时，llama.cpp 强制要求开启 FlashAttention。
  bool get effectiveFlashAttention => flashAttention || kvCacheQuantized;

  /// Prefill / prompt batch evaluation threads, giving prompt evaluation
  /// higher parallelism while preserving CPU headroom for Flutter UI threads.
  int get effectiveBatchThreads => switch (preset) {
        TranslationPerformancePreset.powerSaver => threads,
        TranslationPerformancePreset.balanced => math.min(threads + 1, 4),
        TranslationPerformancePreset.performance => math.min(threads + 2, 6),
        TranslationPerformancePreset.custom => math.min(threads + 1, 6),
      };

  /// Micro-batch ceiling for physical decode chunks so prefill yields cleanly
  /// and avoids spiking mobile scheduler latency.
  int get effectiveMicroBatchSize => math.min(batchSize, 128);

  /// 影响底层模型与上下文重新创建的参数签名（不含纯队列策略如 cooldownMs）。
  String get engineSignature =>
      '$threads|$effectiveBatchThreads|$contextSize|$batchSize|$effectiveMicroBatchSize|'
      '${effectiveFlashAttention ? 1 : 0}|'
      '${kvCacheQuantized ? 1 : 0}|${experimentalVulkanGpu ? 1 : 0}';

  int get recommendedQueueSize => switch (preset) {
        TranslationPerformancePreset.powerSaver => 2,
        TranslationPerformancePreset.balanced => 4,
        TranslationPerformancePreset.performance => 6,
        TranslationPerformancePreset.custom => 4,
      };

  factory ModelRuntimeConfig.forPreset(
    TranslationPerformancePreset preset, {
    bool flashAttention = true,
    bool kvCacheQuantized = true,
    bool experimentalVulkanGpu = false,
    bool thermalProtection = true,
    ModelLoadPolicy loadPolicy = ModelLoadPolicy.onDemand,
    ModelUnloadPolicy unloadPolicy = ModelUnloadPolicy.idle3Min,
  }) {
    final effectiveFa = flashAttention || kvCacheQuantized;
    return switch (preset) {
      TranslationPerformancePreset.powerSaver => ModelRuntimeConfig(
          preset: preset,
          threads: 2,
          contextSize: 2048,
          batchSize: 128,
          cooldownMs: 400,
          flashAttention: effectiveFa,
          kvCacheQuantized: kvCacheQuantized,
          experimentalVulkanGpu: experimentalVulkanGpu,
          thermalProtection: thermalProtection,
          loadPolicy: loadPolicy,
          unloadPolicy: unloadPolicy,
        ),
      TranslationPerformancePreset.balanced => ModelRuntimeConfig(
          preset: preset,
          threads: 3,
          contextSize: 2048,
          batchSize: 192,
          cooldownMs: 180,
          flashAttention: effectiveFa,
          kvCacheQuantized: kvCacheQuantized,
          experimentalVulkanGpu: experimentalVulkanGpu,
          thermalProtection: thermalProtection,
          loadPolicy: loadPolicy,
          unloadPolicy: unloadPolicy,
        ),
      TranslationPerformancePreset.performance => ModelRuntimeConfig(
          preset: preset,
          threads: 4,
          contextSize: 4096,
          batchSize: 256,
          cooldownMs: 0,
          flashAttention: effectiveFa,
          kvCacheQuantized: kvCacheQuantized,
          experimentalVulkanGpu: experimentalVulkanGpu,
          thermalProtection: thermalProtection,
          loadPolicy: loadPolicy,
          unloadPolicy: unloadPolicy,
        ),
      TranslationPerformancePreset.custom => ModelRuntimeConfig(
          preset: preset,
          threads: 3,
          contextSize: 2048,
          batchSize: 192,
          cooldownMs: 180,
          flashAttention: effectiveFa,
          kvCacheQuantized: kvCacheQuantized,
          experimentalVulkanGpu: experimentalVulkanGpu,
          thermalProtection: thermalProtection,
          loadPolicy: loadPolicy,
          unloadPolicy: unloadPolicy,
        ),
    };
  }

  /// 基于当前开关/生命周期，仅将性能参数重置为指定 [target] 档位默认值。
  ModelRuntimeConfig applyPreset(TranslationPerformancePreset target) {
    if (target == TranslationPerformancePreset.custom) {
      return copyWith(preset: TranslationPerformancePreset.custom);
    }
    return ModelRuntimeConfig.forPreset(
      target,
      flashAttention: flashAttention,
      kvCacheQuantized: kvCacheQuantized,
      experimentalVulkanGpu: experimentalVulkanGpu,
      thermalProtection: thermalProtection,
      loadPolicy: loadPolicy,
      unloadPolicy: unloadPolicy,
    );
  }

  ModelRuntimeConfig copyWith({
    TranslationPerformancePreset? preset,
    int? threads,
    int? contextSize,
    int? batchSize,
    int? cooldownMs,
    bool? flashAttention,
    bool? kvCacheQuantized,
    bool? experimentalVulkanGpu,
    bool? thermalProtection,
    ModelLoadPolicy? loadPolicy,
    ModelUnloadPolicy? unloadPolicy,
  }) {
    final nextKv = kvCacheQuantized ?? this.kvCacheQuantized;
    final nextFa = nextKv ? true : (flashAttention ?? this.flashAttention);
    return ModelRuntimeConfig(
      preset: preset ?? this.preset,
      threads: (threads ?? this.threads).clamp(minThreads, maxThreads),
      contextSize: (contextSize ?? this.contextSize).clamp(1024, 8192),
      batchSize: (batchSize ?? this.batchSize).clamp(32, 512),
      cooldownMs:
          (cooldownMs ?? this.cooldownMs).clamp(minCooldownMs, maxCooldownMs),
      flashAttention: nextFa,
      kvCacheQuantized: nextKv,
      experimentalVulkanGpu:
          experimentalVulkanGpu ?? this.experimentalVulkanGpu,
      thermalProtection: thermalProtection ?? this.thermalProtection,
      loadPolicy: loadPolicy ?? this.loadPolicy,
      unloadPolicy: unloadPolicy ?? this.unloadPolicy,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'preset': preset.id,
        'threads': threads,
        'contextSize': contextSize,
        'batchSize': batchSize,
        'cooldownMs': cooldownMs,
        'flashAttention': flashAttention,
        'kvCacheQuantized': kvCacheQuantized,
        'experimentalVulkanGpu': experimentalVulkanGpu,
        'thermalProtection': thermalProtection,
        'loadPolicy': loadPolicy.id,
        'unloadPolicy': unloadPolicy.id,
      };

  String encode() => jsonEncode(toJson());

  static ModelRuntimeConfig parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return defaults;
      final preset = TranslationPerformancePreset.fromId(
        map['preset'] as String?,
      );
      final kv = map['kvCacheQuantized'] as bool? ?? true;
      final fa = kv ? true : (map['flashAttention'] as bool? ?? true);
      return ModelRuntimeConfig(
        preset: preset,
        threads: ((map['threads'] as num?)?.toInt() ?? 3)
            .clamp(minThreads, maxThreads),
        contextSize: ((map['contextSize'] as num?)?.toInt() ?? 2048)
            .clamp(1024, 8192),
        batchSize: ((map['batchSize'] as num?)?.toInt() ?? 192).clamp(32, 512),
        cooldownMs: ((map['cooldownMs'] as num?)?.toInt() ?? 180)
            .clamp(minCooldownMs, maxCooldownMs),
        flashAttention: fa,
        kvCacheQuantized: kv,
        experimentalVulkanGpu: map['experimentalVulkanGpu'] as bool? ?? false,
        thermalProtection: map['thermalProtection'] as bool? ?? true,
        loadPolicy: ModelLoadPolicy.fromId(map['loadPolicy'] as String?),
        unloadPolicy: ModelUnloadPolicy.fromId(map['unloadPolicy'] as String?),
      );
    } catch (_) {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ModelRuntimeConfig &&
        other.preset == preset &&
        other.threads == threads &&
        other.contextSize == contextSize &&
        other.batchSize == batchSize &&
        other.cooldownMs == cooldownMs &&
        other.flashAttention == flashAttention &&
        other.kvCacheQuantized == kvCacheQuantized &&
        other.experimentalVulkanGpu == experimentalVulkanGpu &&
        other.thermalProtection == thermalProtection &&
        other.loadPolicy == loadPolicy &&
        other.unloadPolicy == unloadPolicy;
  }

  @override
  int get hashCode => Object.hash(
        preset,
        threads,
        contextSize,
        batchSize,
        cooldownMs,
        flashAttention,
        kvCacheQuantized,
        experimentalVulkanGpu,
        thermalProtection,
        loadPolicy,
        unloadPolicy,
      );
}
