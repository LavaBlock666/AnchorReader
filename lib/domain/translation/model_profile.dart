/// Supported local GGUF model families for adaptive prompt & sampling defaults.
enum ModelFamily {
  hyMt(
    'hy_mt',
    'Hy-MT3 / 混元翻译',
    '专职翻译模型（单 user 指令，无 system 提示词）',
  ),
  generalChat(
    'general_chat',
    '通用指令模型 (Qwen / Gemma / Llama)',
    '标准 system + user 对话结构，兼容推理标签剥离',
  ),
  sakura(
    'sakura',
    'Sakura 轻小说翻译',
    'Sakura 专用 system + user 对话模板',
  );

  const ModelFamily(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  static ModelFamily? tryFromId(String? raw) {
    final clean = (raw ?? '').trim().toLowerCase();
    if (clean.isEmpty) return null;
    for (final f in values) {
      if (f.id == clean || f.name.toLowerCase() == clean) return f;
    }
    return null;
  }

  static ModelFamily fromId(String? raw) => tryFromId(raw) ?? ModelFamily.hyMt;
}

/// Pure-Dart per-family inference profile shared between the App and the PC
/// Inference Playground so stronger/different GGUF models work out of the box.
class ModelProfile {
  const ModelProfile({
    required this.family,
    required this.supportsSystemPrompt,
    required this.defaultSystemPrompt,
    required this.defaultTemp,
    required this.topP,
    required this.topK,
    required this.penalty,
    required this.stopSequences,
    required this.stripThinkingTags,
  });

  final ModelFamily family;
  final bool supportsSystemPrompt;
  final String defaultSystemPrompt;
  final double defaultTemp;
  final double topP;
  final int topK;
  final double penalty;
  final List<String> stopSequences;
  final bool stripThinkingTags;

  static const ModelProfile hyMt = ModelProfile(
    family: ModelFamily.hyMt,
    supportsSystemPrompt: false,
    defaultSystemPrompt: '',
    defaultTemp: 0.0,
    topP: 0.6,
    topK: 20,
    penalty: 1.05,
    stopSequences: <String>['<｜hy_place▁holder▁no▁2｜>'],
    stripThinkingTags: false,
  );

  static const ModelProfile generalChat = ModelProfile(
    family: ModelFamily.generalChat,
    supportsSystemPrompt: true,
    defaultSystemPrompt:
        '你是一名专业的英文小说中译译者。忠实流畅地将英文小说翻译为自然简体中文，'
        '严格遵循给定的背景信息、术语对照与格式分隔符要求，仅输出最终中文译文，'
        '不输出任何解释或思考过程。',
    defaultTemp: 0.1,
    topP: 0.85,
    topK: 40,
    penalty: 1.05,
    stopSequences: <String>[],
    stripThinkingTags: true,
  );

  static const ModelProfile sakura = ModelProfile(
    family: ModelFamily.sakura,
    supportsSystemPrompt: true,
    defaultSystemPrompt:
        '你是一个轻小说翻译模型，可以流畅通顺地以中文小说风格翻译英文原文，'
        '严格遵守给定的术语表与格式要求，只输出译文。',
    defaultTemp: 0.1,
    topP: 0.85,
    topK: 40,
    penalty: 1.05,
    stopSequences: <String>[],
    stripThinkingTags: true,
  );

  static ModelProfile forFamily(ModelFamily family) => switch (family) {
    ModelFamily.hyMt => hyMt,
    ModelFamily.generalChat => generalChat,
    ModelFamily.sakura => sakura,
  };

  static ModelFamily detectFamilyFromModelKey(String modelKey) {
    final lower = modelKey.trim().toLowerCase();
    if (lower.isEmpty) return ModelFamily.hyMt;
    if (lower.contains('sakura')) return ModelFamily.sakura;
    if (lower.contains('hy-mt') ||
        lower.contains('hymt') ||
        lower.contains('hunyuan-mt') ||
        lower.contains('hunyuan_mt') ||
        lower.contains('hunyuan')) {
      return ModelFamily.hyMt;
    }
    const chatMarkers = <String>[
      'qwen',
      'gemma',
      'llama',
      'mistral',
      'deepseek',
      'internlm',
      'chatglm',
      'glm',
      'phi-',
      'phi_',
      'yi-',
      'yi_',
      'instruct',
      'chat',
      '-it',
      '_it',
    ];
    for (final marker in chatMarkers) {
      if (lower.contains(marker)) return ModelFamily.generalChat;
    }
    // Preserve backward compatibility for generic/unrecognized local names
    // (such as renamed default weights or test stubs); users can override
    // explicitly in Advanced Mode.
    return ModelFamily.hyMt;
  }

  static ModelProfile resolve({
    required String modelKey,
    ModelFamily? familyOverride,
  }) => forFamily(familyOverride ?? detectFamilyFromModelKey(modelKey));
}

final RegExp _closedThinkBlockRegex = RegExp(
  r'<think>[\s\S]*?</think>\s*',
  caseSensitive: false,
);
final RegExp _unclosedThinkTailRegex = RegExp(
  r'<think>[\s\S]*$',
  caseSensitive: false,
);

/// Strips reasoning model `<think>...</think>` blocks (and any unclosed
/// `<think>` tail when [stripUnclosed] is true).
String stripThinkingBlocks(String raw, {bool stripUnclosed = true}) {
  if (raw.isEmpty || !raw.toLowerCase().contains('<think>')) return raw;
  var out = raw.replaceAll(_closedThinkBlockRegex, '');
  if (stripUnclosed && out.toLowerCase().contains('<think>')) {
    out = out.replaceAll(_unclosedThinkTailRegex, '');
  }
  return out.trim();
}
