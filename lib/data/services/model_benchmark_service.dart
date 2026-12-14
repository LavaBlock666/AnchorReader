// ignore_for_file: prefer_initializing_formals

import 'dart:convert';
import 'dart:io';

import 'package:llamadart/llamadart.dart';
import 'package:path_provider/path_provider.dart';

import '../../domain/translation/model_runtime_config.dart';
import 'llama_translation_engine.dart';
import 'model_manager.dart';
import 'system_status_service.dart';

class BenchmarkProgress {
  const BenchmarkProgress({
    required this.stage,
    required this.completedSteps,
    required this.totalSteps,
    required this.message,
  });

  final String stage;
  final int completedSteps;
  final int totalSteps;
  final String message;

  double get fraction =>
      totalSteps <= 0 ? 0.0 : (completedSteps / totalSteps).clamp(0.0, 1.0);
}

class BenchmarkModeStats {
  const BenchmarkModeStats({
    required this.name,
    required this.count,
    required this.avgLatencyMs,
    required this.avgTtftMs,
    required this.avgTokensPerSec,
    required this.avgPromptTokens,
    required this.avgCachedPromptTokens,
    required this.cacheHitRateAfterFirst,
    required this.glossaryHitRate,
    required this.echoCount,
    required this.emptyCount,
    required this.startThermal,
    required this.endThermal,
  });

  final String name;
  final int count;
  final double avgLatencyMs;
  final double? avgTtftMs;
  final double? avgTokensPerSec;
  final double? avgPromptTokens;
  final double? avgCachedPromptTokens;
  final double? cacheHitRateAfterFirst;
  final double glossaryHitRate;
  final int echoCount;
  final int emptyCount;
  final ThermalSnapshot startThermal;
  final ThermalSnapshot endThermal;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'count': count,
        'avgLatencyMs': avgLatencyMs,
        'avgTtftMs': avgTtftMs,
        'avgTokensPerSec': avgTokensPerSec,
        'avgPromptTokens': avgPromptTokens,
        'avgCachedPromptTokens': avgCachedPromptTokens,
        'cacheHitRateAfterFirst': cacheHitRateAfterFirst,
        'glossaryHitRate': glossaryHitRate,
        'echoCount': echoCount,
        'emptyCount': emptyCount,
        'startThermal': startThermal.displayLabel,
        'endThermal': endThermal.displayLabel,
      };
}

class BenchmarkTagStats {
  const BenchmarkTagStats({
    required this.tagName,
    required this.count,
    required this.exactPreservedCount,
    required this.malformedCount,
    required this.avgLatencyMs,
    required this.sampleOutputs,
  });

  final String tagName;
  final int count;
  final int exactPreservedCount;
  final int malformedCount;
  final double avgLatencyMs;
  final List<String> sampleOutputs;

  double get preservationRate => count == 0 ? 0.0 : exactPreservedCount / count;

  Map<String, Object?> toJson() => <String, Object?>{
        'tagName': tagName,
        'count': count,
        'exactPreservedCount': exactPreservedCount,
        'malformedCount': malformedCount,
        'preservationRate': preservationRate,
        'avgLatencyMs': avgLatencyMs,
        'sampleOutputs': sampleOutputs,
      };
}

class BenchmarkRuntimeProbe {
  const BenchmarkRuntimeProbe({
    required this.label,
    required this.loadMs,
    required this.backendLabel,
    required this.fallbackNote,
    this.avgLatencyMs,
    this.avgTokensPerSec,
  });

  final String label;
  final int loadMs;
  final String backendLabel;
  final String? fallbackNote;
  final double? avgLatencyMs;
  final double? avgTokensPerSec;

  Map<String, Object?> toJson() => <String, Object?>{
        'label': label,
        'loadMs': loadMs,
        'backendLabel': backendLabel,
        'fallbackNote': fallbackNote,
        'avgLatencyMs': avgLatencyMs,
        'avgTokensPerSec': avgTokensPerSec,
      };
}

class ModelBenchmarkReport {
  const ModelBenchmarkReport({
    required this.generatedAt,
    required this.modelPath,
    required this.prefixModes,
    required this.temperatureModes,
    required this.tagModes,
    required this.runtimeProbes,
    required this.markdown,
    this.savedMarkdownPath,
  });

  final DateTime generatedAt;
  final String modelPath;
  final List<BenchmarkModeStats> prefixModes;
  final List<BenchmarkModeStats> temperatureModes;
  final List<BenchmarkTagStats> tagModes;
  final List<BenchmarkRuntimeProbe> runtimeProbes;
  final String markdown;
  final String? savedMarkdownPath;

  ModelBenchmarkReport copyWith({String? savedMarkdownPath}) =>
      ModelBenchmarkReport(
        generatedAt: generatedAt,
        modelPath: modelPath,
        prefixModes: prefixModes,
        temperatureModes: temperatureModes,
        tagModes: tagModes,
        runtimeProbes: runtimeProbes,
        markdown: markdown,
        savedMarkdownPath: savedMarkdownPath ?? this.savedMarkdownPath,
      );
}

class BenchmarkCancelled implements Exception {
  const BenchmarkCancelled();
}

/// P2.5 真机 20 句对照基准测试服务：
/// 覆盖 Prefix Cache（system vs user 世界书）、温度采样（0/0.3/0.7）、
/// 句内格式标签（`<s1>` vs `<i>`）、KV 量化与 Vulkan GPU 回退探测。
class ModelBenchmarkService {
  ModelBenchmarkService({
    required ModelManager modelManager,
    required LlamaTranslationEngine engine,
    SystemStatusService? systemStatusService,
    Future<Directory> Function()? directoryBuilder,
  })  : _modelManager = modelManager,
        _engine = engine,
        _systemStatusService =
            systemStatusService ?? const SystemStatusService(),
        _directoryBuilder = directoryBuilder;

  final ModelManager _modelManager;
  final LlamaTranslationEngine _engine;
  final SystemStatusService _systemStatusService;
  final Future<Directory> Function()? _directoryBuilder;

  static const String worldbookHeader =
      '【参考世界观（仅辅助理解，禁止在译文中输出或复述此段）】\n'
      '背景：猫族五大部族栖居于森林与湖畔。\n'
      '核心角色：Frostpaw（霜爪，河族年轻巫医学徒，性格谨慎敏锐）；'
      'Harelight（兔光，温和稳重的长辈）；Splashtail（溅尾，表面友善实则暗中夺权的河族首领）。\n'
      '译风：保持中文奇幻小说沉浸感，对话自然，不添加额外解释或标题。';

  static const Map<String, String> glossary = <String, String>{
    'ThunderClan': '雷族',
    'RiverClan': '河族',
    'Frostpaw': '霜爪',
    'Harelight': '兔光',
    'Splashtail': '溅尾',
    'Moonpool': '月池',
  };

  static const List<String> corpus20 = <String>[
    'Frostpaw crept down the muddy bank toward the silent reeds.',
    'The Moonpool lay dark beneath a thin veil of silver mist.',
    '“You must not trust Splashtail,” Harelight whispered beside her.',
    'ThunderClan patrols had already crossed the stream before dawn.',
    'Cold ripples lapped against the stones while the wind rose.',
    'Frostpaw shook her damp fur and listened for approaching paws.',
    'If RiverClan stayed divided, no warrior would survive the leaf-bare.',
    '“Wait until the moon clears the ridge,” Harelight murmured calmly.',
    'Splashtail stood on the high rock, watching every cat below.',
    'Even the elders refused to speak openly near the camp entrance.',
    'She carried three dried marigold leaves tucked inside her mossy bundle.',
    'A distant owl cried out from the pines above the gorge.',
    'ThunderClan and RiverClan rarely shared hunting grounds without trouble.',
    '“Did you see anything beside the Moonpool?” asked Splashtail softly.',
    'Frostpaw forced her tail to lie still against the wet pebbles.',
    'Harelight had taught her how to read faint scents along the shore.',
    'Shadows stretched across the hollow as dusk settled over the pines.',
    'No apprentice in RiverClan dared question the new guards aloud.',
    'She needed proof before the next Gathering under the full moon.',
    'Slowly, Frostpaw turned back toward the path leading to the Moonpool.',
  ];

  static const List<({String s1, String italic})> taggedCorpus20 =
      <({String s1, String italic})>[
    (
      s1: 'Frostpaw <s1>never</s1> trusted the quiet around camp.',
      italic: 'Frostpaw <i>never</i> trusted the quiet around camp.',
    ),
    (
      s1: '“I will go alone,” she thought, <s1>though her paws trembled</s1>.',
      italic: '“I will go alone,” she thought, <i>though her paws trembled</i>.',
    ),
    (
      s1: 'The water of the Moonpool felt <s1>unnaturally cold</s1> tonight.',
      italic: 'The water of the Moonpool felt <i>unnaturally cold</i> tonight.',
    ),
    (
      s1: 'Harelight spoke <s1>only</s1> after the patrols left.',
      italic: 'Harelight spoke <i>only</i> after the patrols left.',
    ),
    (
      s1: '“Did Splashtail <s1>really</s1> speak to StarClan?” she wondered.',
      italic: '“Did Splashtail <i>really</i> speak to StarClan?” she wondered.',
    ),
    (
      s1: 'ThunderClan <s1>would</s1> notice if another warrior vanished.',
      italic: 'ThunderClan <i>would</i> notice if another warrior vanished.',
    ),
    (
      s1: 'She hid behind the <s1>thickest</s1> brambles along the bank.',
      italic: 'She hid behind the <i>thickest</i> brambles along the bank.',
    ),
    (
      s1: 'Every single step sounded <s1>far too loud</s1> on the gravel.',
      italic: 'Every single step sounded <i>far too loud</i> on the gravel.',
    ),
    (
      s1: 'RiverClan needed a leader they could <s1>actually</s1> believe in.',
      italic: 'RiverClan needed a leader they could <i>actually</i> believe in.',
    ),
    (
      s1: '“Stay down,” he hissed, <s1>pressing close to the stone</s1>.',
      italic: '“Stay down,” he hissed, <i>pressing close to the stone</i>.',
    ),
    (
      s1: 'She knew <s1>someone</s1> had tampered with the herb store.',
      italic: 'She knew <i>someone</i> had tampered with the herb store.',
    ),
    (
      s1: 'That <s1>one</s1> mistake had cost them half the autumn prey.',
      italic: 'That <i>one</i> mistake had cost them half the autumn prey.',
    ),
    (
      s1: 'The sky turned <s1>pale violet</s1> above the distant gorge.',
      italic: 'The sky turned <i>pale violet</i> above the distant gorge.',
    ),
    (
      s1: '“We cannot wait <s1>another</s1> quarter-moon,” Harelight warned.',
      italic: '“We cannot wait <i>another</i> quarter-moon,” Harelight warned.',
    ),
    (
      s1: 'Splashtail smiled, <s1>though his amber eyes stayed cold</s1>.',
      italic: 'Splashtail smiled, <i>though his amber eyes stayed cold</i>.',
    ),
    (
      s1: 'She had <s1>always</s1> believed the river would protect them.',
      italic: 'She had <i>always</i> believed the river would protect them.',
    ),
    (
      s1: 'No cat dared whisper the truth <s1>inside</s1> the hollow.',
      italic: 'No cat dared whisper the truth <i>inside</i> the hollow.',
    ),
    (
      s1: 'Her reflection flickered in the <s1>still</s1> black mirror.',
      italic: 'Her reflection flickered in the <i>still</i> black mirror.',
    ),
    (
      s1: 'ThunderClan <s1>might</s1> listen if Harelight vouched for her.',
      italic: 'ThunderClan <i>might</i> listen if Harelight vouched for her.',
    ),
    (
      s1: '“Keep moving,” she told herself, <s1>one paw after another</s1>.',
      italic: '“Keep moving,” she told herself, <i>one paw after another</i>.',
    ),
  ];

  String _glossaryLinesFor(String source) {
    final hits = <String>[];
    for (final entry in glossary.entries) {
      if (source.contains(entry.key)) {
        hits.add('${entry.key} 翻译成 ${entry.value}');
      }
    }
    return hits.join('\n');
  }

  List<String> _expectedTranslationsFor(String source) {
    return [
      for (final entry in glossary.entries)
        if (source.contains(entry.key)) entry.value,
    ];
  }

  String _buildUserOnlyPrompt(String source, {String? prefix}) {
    final buf = StringBuffer();
    if (prefix != null && prefix.isNotEmpty) {
      buf
        ..writeln(prefix)
        ..writeln();
    }
    final terms = _glossaryLinesFor(source);
    if (terms.isNotEmpty) {
      buf
        ..writeln('参考术语：')
        ..writeln(terms);
    }
    buf.writeln('将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：');
    buf.write(source);
    return buf.toString();
  }

  bool _containsWorldbookEcho(String text) {
    return text.contains('参考世界观') ||
        text.contains('禁止在译文中输出') ||
        text.contains('猫族五大部族') ||
        text.contains('核心角色');
  }

  Future<BenchmarkModeStats> _runMode({
    required String name,
    required List<String> sentences,
    required List<LlamaChatMessage> Function(String source) messageBuilder,
    double temp = 0.0,
    required int completedBase,
    required int totalSteps,
    required bool Function() isCancelled,
    required void Function(BenchmarkProgress progress) onProgress,
  }) async {
    final startThermal = await _systemStatusService.readThermalStatus();
    var totalLatencyMs = 0;
    var ttftSum = 0;
    var ttftCount = 0;
    var totalCompletionTokens = 0;
    var totalGenSec = 0.0;
    var promptTokenSum = 0;
    var promptTokenCount = 0;
    var cachedSumAll = 0;
    var cachedCountAll = 0;
    var promptAfterFirstSum = 0;
    var cachedAfterFirstSum = 0;
    var glossaryMatchedTotal = 0;
    var glossaryHitTotal = 0;
    var echoCount = 0;
    var emptyCount = 0;

    for (var i = 0; i < sentences.length; i++) {
      if (isCancelled()) throw const BenchmarkCancelled();
      final source = sentences[i];
      onProgress(
        BenchmarkProgress(
          stage: name,
          completedSteps: completedBase + i,
          totalSteps: totalSteps,
          message: '$name（${i + 1}/${sentences.length}）',
        ),
      );
      final res = await _engine.generate(
        messages: messageBuilder(source),
        temp: temp,
      );
      totalLatencyMs += res.elapsed.inMilliseconds;
      final usage = res.usage;
      if (usage != null) {
        if (usage.timeToFirstToken != null) {
          ttftSum += usage.timeToFirstToken!.inMilliseconds;
          ttftCount++;
        }
        totalCompletionTokens += usage.completionTokens;
        final sec = (usage.duration ?? res.elapsed).inMicroseconds / 1e6;
        if (sec > 0) totalGenSec += sec;
        promptTokenSum += usage.promptTokens;
        promptTokenCount++;
        final cached = usage.cachedPromptTokens;
        if (cached != null) {
          cachedSumAll += cached;
          cachedCountAll++;
          if (i > 0) {
            promptAfterFirstSum += usage.promptTokens;
            cachedAfterFirstSum += cached;
          }
        }
      }

      if (res.text.trim().isEmpty) {
        emptyCount++;
      }
      if (_containsWorldbookEcho(res.text)) {
        echoCount++;
      }
      final expectedTerms = _expectedTranslationsFor(source);
      glossaryMatchedTotal += expectedTerms.length;
      for (final zh in expectedTerms) {
        if (res.text.contains(zh)) {
          glossaryHitTotal++;
        }
      }
    }

    final endThermal = await _systemStatusService.readThermalStatus();
    return BenchmarkModeStats(
      name: name,
      count: sentences.length,
      avgLatencyMs:
          sentences.isEmpty ? 0 : totalLatencyMs / sentences.length,
      avgTtftMs: ttftCount == 0 ? null : ttftSum / ttftCount,
      avgTokensPerSec:
          totalGenSec <= 0 ? null : totalCompletionTokens / totalGenSec,
      avgPromptTokens:
          promptTokenCount == 0 ? null : promptTokenSum / promptTokenCount,
      avgCachedPromptTokens:
          cachedCountAll == 0 ? null : cachedSumAll / cachedCountAll,
      cacheHitRateAfterFirst: promptAfterFirstSum <= 0
          ? null
          : cachedAfterFirstSum / promptAfterFirstSum,
      glossaryHitRate: glossaryMatchedTotal == 0
          ? 1.0
          : glossaryHitTotal / glossaryMatchedTotal,
      echoCount: echoCount,
      emptyCount: emptyCount,
      startThermal: startThermal,
      endThermal: endThermal,
    );
  }

  Future<BenchmarkTagStats> _runTagExperiment({
    required String tagName,
    required bool useS1,
    required int completedBase,
    required int totalSteps,
    required bool Function() isCancelled,
    required void Function(BenchmarkProgress progress) onProgress,
  }) async {
    final openTag = useS1 ? '<s1>' : '<i>';
    final closeTag = useS1 ? '</s1>' : '</i>';
    final validRe = RegExp(
      '${RegExp.escape(openTag)}[^<>]+${RegExp.escape(closeTag)}',
    );
    var totalLatencyMs = 0;
    var exactCount = 0;
    var malformedCount = 0;
    final samples = <String>[];

    for (var i = 0; i < taggedCorpus20.length; i++) {
      if (isCancelled()) throw const BenchmarkCancelled();
      final item = taggedCorpus20[i];
      final src = useS1 ? item.s1 : item.italic;
      onProgress(
        BenchmarkProgress(
          stage: '格式标签 $tagName',
          completedSteps: completedBase + i,
          totalSteps: totalSteps,
          message: '格式标签 $tagName（${i + 1}/${taggedCorpus20.length}）',
        ),
      );
      final terms = _glossaryLinesFor(src);
      final prompt = StringBuffer()
        ..writeln('将以下文本翻译为中文。原文中的 $openTag…$closeTag 标签必须成对保留并包裹对应的中文词语，不要额外解释：');
      if (terms.isNotEmpty) {
        prompt.writeln('参考术语：\n$terms');
      }
      prompt.write(src);
      final res = await _engine.generate(
        messages: <LlamaChatMessage>[
          LlamaChatMessage.fromText(
            role: LlamaChatRole.user,
            text: prompt.toString(),
          ),
        ],
        temp: 0.0,
      );
      totalLatencyMs += res.elapsed.inMilliseconds;
      final out = res.text.trim();
      if (samples.length < 3) {
        samples.add('$src  ==>  $out');
      }
      final validMatches = validRe.allMatches(out).length;
      final openMatches = RegExp(RegExp.escape(openTag)).allMatches(out).length;
      final closeMatches =
          RegExp(RegExp.escape(closeTag)).allMatches(out).length;
      if (validMatches == 1 && openMatches == 1 && closeMatches == 1) {
        exactCount++;
      } else if (openMatches != closeMatches ||
          out.contains('<') ||
          out.contains('>')) {
        malformedCount++;
      }
    }

    return BenchmarkTagStats(
      tagName: tagName,
      count: taggedCorpus20.length,
      exactPreservedCount: exactCount,
      malformedCount: malformedCount,
      avgLatencyMs: totalLatencyMs / taggedCorpus20.length,
      sampleOutputs: samples,
    );
  }

  Future<BenchmarkRuntimeProbe> _runRuntimeProbe({
    required File modelFile,
    required String label,
    required ModelRuntimeConfig config,
    required List<String> sentences,
    required bool runInference,
  }) async {
    await _engine.dispose();
    final sw = Stopwatch()..start();
    try {
      await _engine.load(modelFile, config: config);
      sw.stop();
      final status = _engine.status;
      double? avgLatency;
      double? avgTokSec;
      if (runInference && sentences.isNotEmpty) {
        var latencySum = 0;
        var compTokens = 0;
        var genSec = 0.0;
        for (final src in sentences) {
          final res = await _engine.generate(
            messages: <LlamaChatMessage>[
              LlamaChatMessage.fromText(
                role: LlamaChatRole.user,
                text: _buildUserOnlyPrompt(src),
              ),
            ],
            temp: 0.0,
          );
          latencySum += res.elapsed.inMilliseconds;
          final u = res.usage;
          if (u != null) {
            compTokens += u.completionTokens;
            final sec = (u.duration ?? res.elapsed).inMicroseconds / 1e6;
            if (sec > 0) genSec += sec;
          }
        }
        avgLatency = latencySum / sentences.length;
        if (genSec > 0) avgTokSec = compTokens / genSec;
      }
      return BenchmarkRuntimeProbe(
        label: label,
        loadMs: sw.elapsedMilliseconds,
        backendLabel: status.backendLabel,
        fallbackNote: status.fallbackNote,
        avgLatencyMs: avgLatency,
        avgTokensPerSec: avgTokSec,
      );
    } catch (error) {
      sw.stop();
      return BenchmarkRuntimeProbe(
        label: label,
        loadMs: sw.elapsedMilliseconds,
        backendLabel: '失败',
        fallbackNote: '$error',
      );
    }
  }

  Future<ModelBenchmarkReport> runFullBenchmark({
    required bool Function() isCancelled,
    required void Function(BenchmarkProgress progress) onProgress,
  }) async {
    final modelFile = await _modelManager.resolveModelFile();
    if (modelFile == null) {
      final expected = await _modelManager.expectedModelFile();
      throw StateError('未找到模型文件：${expected.path}');
    }

    // 总步数：A(20*2=40) + B(10*3=30) + C(20*2=40) + D(3 组探测=10) = 120 步
    const totalSteps = 120;
    final balancedCfg = ModelRuntimeConfig.forPreset(
      TranslationPerformancePreset.balanced,
      kvCacheQuantized: true,
      flashAttention: true,
    );

    onProgress(
      const BenchmarkProgress(
        stage: '准备模型',
        completedSteps: 0,
        totalSteps: totalSteps,
        message: '正在按均衡配置（FA + Q8_0 KV）加载模型…',
      ),
    );
    await _engine.dispose();
    await _engine.load(modelFile, config: balancedCfg);

    // 实验 A：Prefix Cache & 世界书位置（user vs system）
    final userPrefix = await _runMode(
      name: 'A1_user固定前缀（20句）',
      sentences: corpus20,
      messageBuilder: (src) => <LlamaChatMessage>[
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: _buildUserOnlyPrompt(src, prefix: worldbookHeader),
        ),
      ],
      completedBase: 0,
      totalSteps: totalSteps,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );

    final systemPrefix = await _runMode(
      name: 'A2_system固定前缀（20句）',
      sentences: corpus20,
      messageBuilder: (src) => <LlamaChatMessage>[
        LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: worldbookHeader,
        ),
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: _buildUserOnlyPrompt(src),
        ),
      ],
      completedBase: 20,
      totalSteps: totalSteps,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );

    // 实验 B：温度对照（10句 × 0.0 / 0.3 / 0.7）
    final tempCorpus = corpus20.take(10).toList(growable: false);
    final temp0 = await _runMode(
      name: 'B1_temp=0.0（10句）',
      sentences: tempCorpus,
      temp: 0.0,
      messageBuilder: (src) => <LlamaChatMessage>[
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: _buildUserOnlyPrompt(src),
        ),
      ],
      completedBase: 40,
      totalSteps: totalSteps,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );
    final temp03 = await _runMode(
      name: 'B2_temp=0.3（10句）',
      sentences: tempCorpus,
      temp: 0.3,
      messageBuilder: (src) => <LlamaChatMessage>[
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: _buildUserOnlyPrompt(src),
        ),
      ],
      completedBase: 50,
      totalSteps: totalSteps,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );
    final temp07 = await _runMode(
      name: 'B3_temp=0.7（10句）',
      sentences: tempCorpus,
      temp: 0.7,
      messageBuilder: (src) => <LlamaChatMessage>[
        LlamaChatMessage.fromText(
          role: LlamaChatRole.user,
          text: _buildUserOnlyPrompt(src),
        ),
      ],
      completedBase: 60,
      totalSteps: totalSteps,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );

    // 实验 C：句内格式标签（<s1> vs <i>，20句）
    final s1Stats = await _runTagExperiment(
      tagName: '<s1>…</s1>',
      useS1: true,
      completedBase: 70,
      totalSteps: totalSteps,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );
    final italicStats = await _runTagExperiment(
      tagName: '<i>…</i>',
      useS1: false,
      completedBase: 90,
      totalSteps: totalSteps,
      isCancelled: isCancelled,
      onProgress: onProgress,
    );

    // 实验 D：KV 量化 / FlashAttention 与 Vulkan GPU 探测
    final probeCorpus = corpus20.take(5).toList(growable: false);
    onProgress(
      const BenchmarkProgress(
        stage: '硬件探测',
        completedSteps: 110,
        totalSteps: totalSteps,
        message: '测试 F16 KV + 关闭 FlashAttention…',
      ),
    );
    if (isCancelled()) throw const BenchmarkCancelled();
    final f16Probe = await _runRuntimeProbe(
      modelFile: modelFile,
      label: 'CPU_F16_无FA',
      config: balancedCfg.copyWith(flashAttention: false, kvCacheQuantized: false),
      sentences: probeCorpus,
      runInference: true,
    );

    onProgress(
      const BenchmarkProgress(
        stage: '硬件探测',
        completedSteps: 114,
        totalSteps: totalSteps,
        message: '测试 Q8_0 KV + FlashAttention…',
      ),
    );
    if (isCancelled()) throw const BenchmarkCancelled();
    final q8Probe = await _runRuntimeProbe(
      modelFile: modelFile,
      label: 'CPU_Q8_0_开FA',
      config: balancedCfg,
      sentences: probeCorpus,
      runInference: true,
    );

    onProgress(
      const BenchmarkProgress(
        stage: '硬件探测',
        completedSteps: 118,
        totalSteps: totalSteps,
        message: '探测实验性 Vulkan GPU 加载与回退行为…',
      ),
    );
    if (isCancelled()) throw const BenchmarkCancelled();
    final vulkanProbe = await _runRuntimeProbe(
      modelFile: modelFile,
      label: 'Vulkan_GPU_探测',
      config: balancedCfg.copyWith(experimentalVulkanGpu: true),
      sentences: const <String>[],
      runInference: false,
    );

    // 测试完毕卸载清理，避免额外驻留内存
    await _engine.dispose();

    final now = DateTime.now().toUtc();
    final prefixModes = [userPrefix, systemPrefix];
    final tempModes = [temp0, temp03, temp07];
    final tagModes = [s1Stats, italicStats];
    final probes = [f16Probe, q8Probe, vulkanProbe];

    final md = _formatMarkdown(
      generatedAt: now,
      modelPath: modelFile.path,
      prefixModes: prefixModes,
      temperatureModes: tempModes,
      tagModes: tagModes,
      runtimeProbes: probes,
    );

    final report = ModelBenchmarkReport(
      generatedAt: now,
      modelPath: modelFile.path,
      prefixModes: prefixModes,
      temperatureModes: tempModes,
      tagModes: tagModes,
      runtimeProbes: probes,
      markdown: md,
    );

    final savedPath = await _persistReport(report);
    onProgress(
      const BenchmarkProgress(
        stage: '完成',
        completedSteps: totalSteps,
        totalSteps: totalSteps,
        message: '真机基准测试已完成',
      ),
    );
    return report.copyWith(savedMarkdownPath: savedPath);
  }

  Future<String?> _persistReport(ModelBenchmarkReport report) async {
    try {
      final base = _directoryBuilder != null
          ? await _directoryBuilder()
          : (Platform.isAndroid
                ? (await getExternalStorageDirectory() ??
                      await getApplicationDocumentsDirectory())
                : await getApplicationDocumentsDirectory());
      final dir = Directory('${base.path}/benchmarks');
      await dir.create(recursive: true);
      final mdFile = File('${dir.path}/p25_benchmark_latest.md');
      final jsonFile = File('${dir.path}/p25_benchmark_latest.json');
      await mdFile.writeAsString(report.markdown, flush: true);
      await jsonFile.writeAsString(
        const JsonEncoder.withIndent('  ').convert(<String, Object?>{
          'generatedAt': report.generatedAt.toIso8601String(),
          'modelPath': report.modelPath,
          'prefixModes': [for (final m in report.prefixModes) m.toJson()],
          'temperatureModes': [
            for (final m in report.temperatureModes) m.toJson(),
          ],
          'tagModes': [for (final t in report.tagModes) t.toJson()],
          'runtimeProbes': [for (final p in report.runtimeProbes) p.toJson()],
        }),
        flush: true,
      );
      return mdFile.path;
    } catch (_) {
      return null;
    }
  }

  static String _fmtNum(double? v, {int digits = 1, String suffix = ''}) =>
      v == null ? 'N/A' : '${v.toStringAsFixed(digits)}$suffix';

  static String _fmtPct(double? v) =>
      v == null ? 'N/A' : '${(v * 100).toStringAsFixed(1)}%';

  String _formatMarkdown({
    required DateTime generatedAt,
    required String modelPath,
    required List<BenchmarkModeStats> prefixModes,
    required List<BenchmarkModeStats> temperatureModes,
    required List<BenchmarkTagStats> tagModes,
    required List<BenchmarkRuntimeProbe> runtimeProbes,
  }) {
    final buf = StringBuffer()
      ..writeln('# Hy-MT3-1.8B 真机基准测试报告')
      ..writeln('- 生成时间：`${generatedAt.toIso8601String()}`')
      ..writeln('- 模型路径：`$modelPath`')
      ..writeln()
      ..writeln('## 一、Prefix Cache 与世界书位置（20 句对照）')
      ..writeln(
        '| 方案 | 均耗时 | 平均 TTFT | 速率 (tok/s) | 第2~20句前缀命中 | 术语命中 | 世界书回显 | 温控变化 |',
      )
      ..writeln('|---|---|---|---|---|---|---|---|');
    for (final m in prefixModes) {
      buf.writeln(
        '| ${m.name} | ${_fmtNum(m.avgLatencyMs, digits: 0, suffix: ' ms')} '
        '| ${_fmtNum(m.avgTtftMs, digits: 0, suffix: ' ms')} '
        '| ${_fmtNum(m.avgTokensPerSec, digits: 1)} '
        '| ${_fmtPct(m.cacheHitRateAfterFirst)} '
        '| ${_fmtPct(m.glossaryHitRate)} '
        '| ${m.echoCount}/${m.count} '
        '| ${m.startThermal.displayLabel} -> ${m.endThermal.displayLabel} |',
      );
    }

    buf
      ..writeln()
      ..writeln('## 二、温度采样对照（10 句）')
      ..writeln('| 温度档位 | 均耗时 | 速率 (tok/s) | 术语命中 | 空输出 | 回显 | 温控变化 |')
      ..writeln('|---|---|---|---|---|---|---|');
    for (final m in temperatureModes) {
      buf.writeln(
        '| ${m.name} | ${_fmtNum(m.avgLatencyMs, digits: 0, suffix: ' ms')} '
        '| ${_fmtNum(m.avgTokensPerSec, digits: 1)} '
        '| ${_fmtPct(m.glossaryHitRate)} '
        '| ${m.emptyCount}/${m.count} '
        '| ${m.echoCount}/${m.count} '
        '| ${m.startThermal.displayLabel} -> ${m.endThermal.displayLabel} |',
      );
    }

    buf
      ..writeln()
      ..writeln('## 三、句内格式标签遵循率（20 句）')
      ..writeln('| 标签方案 | 严格配对保留 | 损坏/残余标签 | 均耗时 |')
      ..writeln('|---|---|---|---|');
    for (final t in tagModes) {
      buf.writeln(
        '| ${t.tagName} | ${t.exactPreservedCount}/${t.count} (${_fmtPct(t.preservationRate)}) '
        '| ${t.malformedCount} | ${_fmtNum(t.avgLatencyMs, digits: 0, suffix: ' ms')} |',
      );
    }
    for (final t in tagModes) {
      if (t.sampleOutputs.isEmpty) continue;
      buf.writeln('\n**${t.tagName} 样例**：');
      for (final s in t.sampleOutputs) {
        buf.writeln('- `$s`');
      }
    }

    buf
      ..writeln()
      ..writeln('## 四、KV Cache 量化与硬件后端探测（5 句）')
      ..writeln('| 配置 | 加载耗时 | 运行后端 | 均耗时 | 速率 (tok/s) | 备注/回退 |')
      ..writeln('|---|---|---|---|---|---|');
    for (final p in runtimeProbes) {
      buf.writeln(
        '| ${p.label} | ${p.loadMs} ms | ${p.backendLabel} '
        '| ${_fmtNum(p.avgLatencyMs, digits: 0, suffix: ' ms')} '
        '| ${_fmtNum(p.avgTokensPerSec, digits: 1)} '
        '| ${p.fallbackNote ?? '-'} |',
      );
    }
    return buf.toString();
  }
}
