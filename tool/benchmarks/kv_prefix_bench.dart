import 'dart:io';

import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:llamadart/llamadart.dart';

GlossaryTerm _fixedTerm(String id, String src, String tgt) {
  final now = DateTime(2026, 12, 17);
  return GlossaryTerm(
    id: id,
    bookId: 'bench',
    collectionId: null,
    source: src,
    target: tgt,
    typeKey: 'character',
    typeLabel: '角色',
    note: '',
    priority: 10,
    active: true,
    caseSensitive: false,
    attributes: const <String, String>{},
    createdAt: now,
    updatedAt: now,
  );
}

GlossaryTerm _guidanceTerm(String id, String src, String tgt) {
  final now = DateTime(2026, 12, 17);
  return GlossaryTerm(
    id: id,
    bookId: 'bench',
    collectionId: null,
    source: src,
    target: tgt,
    typeKey: 'term',
    typeLabel: '专名',
    mode: GlossaryTermMode.guidance,
    note: '',
    priority: 5,
    active: true,
    caseSensitive: false,
    attributes: const <String, String>{},
    createdAt: now,
    updatedAt: now,
  );
}

Future<void> _runSequence({
  required String label,
  required LlamaEngine engine,
  required List<String> prompts,
}) async {
  stdout.writeln('\n=== $label ===');
  for (var i = 0; i < prompts.length; i++) {
    final sw = Stopwatch()..start();
    final completion = await engine
        .create(
          <LlamaChatMessage>[
            LlamaChatMessage.fromText(
              role: LlamaChatRole.user,
              text: prompts[i],
            ),
          ],
          params: const GenerationParams(
            temp: 0.0,
            topP: 0.6,
            topK: 20,
            penalty: 1.05,
            maxTokens: 256,
            stopSequences: <String>['<｜hy_place▁holder▁no▁2｜>'],
          ),
        )
        .collect();
    sw.stop();
    final usage = completion.usage;
    stdout.writeln(
      'S${i + 1}: promptChars=${prompts[i].length} ms=${sw.elapsedMilliseconds} '
      'promptTokens=${usage?.promptTokens} '
      'cachedPromptTokens=${usage?.cachedPromptTokens} '
      'outputTokens=${usage?.completionTokens} '
      'out="${completion.text.trim().replaceAll('\n', ' ')}"',
    );
  }
}

Future<void> main() async {
  const modelPath = 'models/Hy-MT3-1.8B-Q8_0.gguf';
  final file = File(modelPath);
  if (!file.existsSync()) {
    stderr.writeln('Model not found: ${file.absolute.path}');
    exitCode = 2;
    return;
  }

  const worldbook =
      '《猫武士》世界观：森林湖畔生活着雷族、影族等猫族部落，每只猫有师徒制名（如-爪为学徒，-星为族长）。'
      '雷族营地坐落在石头山谷内，入口穿过厚密的荆棘通道，族长站在高岩上向全族宣布事务。'
      '秃叶季是猫咪们最艰难的冬季，猎物稀少、边界摩擦频发。棘星是雷族现任族长，松鼠飞任副族长，赤杨心与松鸦羽共同担任巫医。'
      '影族长期觊觎湖畔领地，各方关系紧绷。注意体现猫科动物用尾巴、耳朵和胡须表达情绪的细腻动作，避免人类职场用语。'
      '同时保留自然季节称谓：新叶季、绿叶季、落叶季、秃叶季；常用草药有金盏草叶与水青冈叶。';
  const prefs = <String>[
    '人物对话自然口语化，避免生硬书面腔',
    '英文习语和固定搭配尽量意译，不逐字硬译',
    '动作与神态描写简洁流畅，保留原文节奏感',
    '严格保持原文的人称视角与叙述口吻',
    '长定语适当拆分为符合中文语序的短句',
    '避免翻译腔的“的/了/着”堆砌',
  ];

  final terms = <GlossaryTerm>[
    _fixedTerm('1', 'Frostpaw', '霜爪'),
    _fixedTerm('2', 'Alderheart', '赤杨心'),
    _fixedTerm('3', 'ThunderClan', '雷族'),
    _fixedTerm('4', 'Bramblestar', '棘星'),
    _fixedTerm('5', 'Highledge', '高岩'),
    _fixedTerm('6', 'Jayfeather', '松鸦羽'),
    _fixedTerm('7', 'leaf-bare', '秃叶季'),
    _guidanceTerm('g1', 'padded', '多指猫轻步走过，结合语境译作轻步走过或踱步'),
    _guidanceTerm('g2', 'beckoned', '指猫用尾巴或点头示意过去'),
  ];

  const sents = <String>[
    'Frostpaw padded beside Alderheart through the thorn barrier into the ThunderClan camp.',
    '<i>How did it come to this?</i> she wondered as Bramblestar beckoned from Highledge.',
    'Jayfeather emerged from the medicine den before leaf-bare tightened its grip.',
  ];
  const prevTargets = <String>[
    '霜爪轻步跟在赤杨心身旁，穿过荆棘屏障走进了雷族营地。',
    '<i>怎么会走到这一步？</i>她暗自疑惑，此时棘星从高岩上示意过去。',
  ];

  final matcher = TermMatcher();
  final builder = PromptBuilder();

  // Build new KV-prefix-friendly prompts via PromptBuilder
  final newPrompts = <String>[];
  for (var i = 0; i < sents.length; i++) {
    final ctx = <ContextSentenceEntry>[
      for (var j = 0; j < i; j++)
        ContextSentenceEntry(source: sents[j], target: prevTargets[j]),
    ];
    final res = builder.build(
      sourceText: sents[i],
      matches: matcher.match(sents[i], terms),
      style: TranslationStyle.literary,
      hasItalicTags: i == 1,
      worldbookText: worldbook,
      contextEntries: ctx,
      preferences: prefs,
    );
    newPrompts.add(res.user);
  }

  // Build legacy interleaved prompts (dynamic context/glossary BEFORE static task block)
  final legacyPrompts = <String>[];
  for (var i = 0; i < sents.length; i++) {
    final ctxLines = <String>[
      for (var j = 0; j < i; j++) '${sents[j]} —— ${prevTargets[j]}',
    ];
    final glLines = [
      for (final m in matcher.match(sents[i], terms))
        if (!m.term.isGuidance) '${m.matchedText} 翻译成 ${m.term.target}',
    ];
    final parts = <String>[
      '【背景信息】\n$worldbook${ctxLines.isEmpty ? '' : '\n\n前文参考：\n${ctxLines.join('\n')}'}',
      if (glLines.isNotEmpty) '参考下面的翻译：\n${glLines.join('\n')}',
      '【翻译任务】\n1、注意翻译的风格要严格符合【${TranslationStyle.literary.label}】，${TranslationStyle.literary.instruction}\n${[for (var k = 0; k < prefs.length; k++) '${k + 2}、${prefs[k]}'].join('\n')}${i == 1 ? '\n8、原文中的<i></i>标签为格式分隔符，你必须在译文中保留等量的该标签包裹对应中文译词。' : ''}\n${i == 1 ? '9' : '8'}、将【待翻译文本】翻译为中文，注意只需要输出翻译后的结果，不要额外解释。',
      '【待翻译文本】\n${sents[i]}',
    ];
    legacyPrompts.add(parts.join('\n\n'));
  }

  LlamaEngine? engine;
  try {
    engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(file.absolute.path)),
      params: const ModelParams(
        contextSize: 2048,
        device: ComputeDevice.cpu,
        numberOfThreads: 4,
        numberOfThreadsBatch: 5,
        batchSize: 256,
        microBatchSize: 128,
        useMmap: true,
        flashAttention: FlashAttention.enabled,
        cacheTypeK: KvCacheType.q8_0,
        cacheTypeV: KvCacheType.q8_0,
      ),
    );
    await _runSequence(
      label: 'Legacy Interleaved Prompt (worldbook -> context -> glossary -> style/prefs -> src)',
      engine: engine,
      prompts: legacyPrompts,
    );
    await _runSequence(
      label: 'Wave 5 Static-Prefix-First (worldbook + style + prefs -> context + glossary + guidance + tags + src)',
      engine: engine,
      prompts: newPrompts,
    );
  } finally {
    await engine?.dispose();
  }
}
