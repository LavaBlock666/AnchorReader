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
      '秃叶季是猫咪们最艰难的冬季，猎物稀少、边界摩擦频发。棘星是雷族现任族长，松鼠飞任副族长，赤杨心与松鸦羽共同担任巫医。';

  // Use strong, directly measurable preference constraints so adherence difference is crystal clear:
  // 1. Replace second-person pronoun "you" with casual colloquial "咱/大伙" or natural spoken phrasing without stiff "的/了" clutter.
  // 2. Render first-person pronoun "I" as "我（使用咱作为雷族口头自称）" or render interjection/idiom idiomatically;
  // Let's test realistic novel preferences:
  // - 将第二人称统称为“你”且语气口语简短；
  // - 对话中保留原文的语气停顿和口语感，使用“家伙/小子”替代生硬称谓；
  // - 所有拟声词改用地道中文象声词并用顿号或波折号自然衔接。
  const prefs = <String>[
    '人物对话必须非常口语化，多用“干嘛、咋了、快着点”这类日常口语，禁止出现“为何、究竟、怎么会这样”等书面语',
    '遇到“you”统一结合语境自然省略或译作“伙计”，句子尽量短促有力',
    '禁止在对话中使用“的说、呢啊”之类的翻译腔语气词',
  ];

  final terms = <GlossaryTerm>[
    _fixedTerm('1', 'Frostpaw', '霜爪'),
    _fixedTerm('2', 'Alderheart', '赤杨心'),
    _fixedTerm('3', 'ThunderClan', '雷族'),
    _fixedTerm('4', 'Bramblestar', '棘星'),
  ];

  const sents = <String>[
    '“Why are you standing there?” Frostpaw snapped at Alderheart, her tail twitching.',
    '“You <i>never</i> listen when Bramblestar warns us about ThunderClan,” she muttered.',
    '“If you want to survive out here, you had better move fast,” Alderheart replied.',
  ];
  const prevTargets = <String>[
    '“站那儿干嘛？”霜爪冲赤杨心低喝道，尾巴一甩一甩的。',
    '“棘星提醒咱提防雷族的时候，伙计<i>从来</i>不听，”她嘟囔着。',
  ];

  final matcher = TermMatcher();
  final builder = PromptBuilder();

  final oldTopPrefsPrompts = <String>[];
  final newPostSourcePrompts = <String>[];

  for (var i = 0; i < sents.length; i++) {
    final ctx = <ContextSentenceEntry>[
      for (var j = 0; j < i; j++)
        ContextSentenceEntry(source: sents[j], target: prevTargets[j]),
    ];
    final matches = matcher.match(sents[i], terms);
    final res = builder.build(
      sourceText: sents[i],
      matches: matches,
      style: TranslationStyle.colloquial,
      hasItalicTags: i == 1,
      worldbookText: worldbook,
      contextEntries: ctx,
      preferences: prefs,
    );
    newPostSourcePrompts.add(res.user);

    final glLines = [
      for (final m in matches) '${m.matchedText} 翻译成 ${m.term.target}',
    ];
    final ctxLines = [
      for (final c in ctx) '${c.source} —— ${c.target}',
    ];
    oldTopPrefsPrompts.add([
      '【背景信息】\n$worldbook',
      '【翻译要求】\n1、注意翻译的风格要严格符合【自然口语】\n2、${prefs[0]}\n3、${prefs[1]}\n4、${prefs[2]}',
      if (ctxLines.isNotEmpty) '前文参考：\n${ctxLines.join('\n')}',
      if (glLines.isNotEmpty) '参考下面的翻译：\n${glLines.join('\n')}',
      if (i == 1)
        '【格式要求】\n原文中的<i></i>标签为格式分隔符，你必须在译文中保留等量的该标签包裹对应中文译词，绝对不可遗漏、转义或翻译该符号，并注意分隔符的位置。',
      '请将【待翻译文本】翻译为中文，注意只需要输出翻译后的结果，不要额外解释。\n\n【待翻译文本】\n${sents[i]}',
    ].join('\n\n'));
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
      label: 'Wave 5 Top 【翻译要求】 (far from source)',
      engine: engine,
      prompts: oldTopPrefsPrompts,
    );
    await _runSequence(
      label: 'P2.13 Official Post-Source 【翻译任务】 (top 【背景信息】 KV prefix + task after source)',
      engine: engine,
      prompts: newPostSourcePrompts,
    );
  } finally {
    await engine?.dispose();
  }
}
