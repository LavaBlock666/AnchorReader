import 'dart:io';

import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:llamadart/llamadart.dart';

GlossaryTerm _fixedTerm(
  String id,
  String source,
  String target, {
  String note = '',
  Map<String, String> attrs = const <String, String>{},
}) {
  final now = DateTime(2026, 12, 17);
  return GlossaryTerm(
    id: id,
    bookId: 'stress',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'character',
    typeLabel: '角色',
    note: note,
    priority: 10,
    active: true,
    caseSensitive: false,
    attributes: attrs,
    createdAt: now,
    updatedAt: now,
  );
}

class _StressScenario {
  const _StressScenario({
    required this.name,
    required this.contextSize,
    required this.sourceText,
    required this.terms,
    required this.guidanceLines,
    required this.preferences,
    required this.worldbookText,
    required this.contextEntries,
    this.extraPaddingText = '',
  });

  final String name;
  final int contextSize;
  final String sourceText;
  final List<GlossaryTerm> terms;
  final List<String> guidanceLines;
  final List<String> preferences;
  final String worldbookText;
  final List<ContextSentenceEntry> contextEntries;
  final String extraPaddingText;
}

Future<void> main(List<String> args) async {
  const modelPath = 'models/Hy-MT3-1.8B-Q8_0.gguf';
  final file = File(modelPath);
  if (!file.existsSync()) {
    stderr.writeln('Model not found: ${file.absolute.path}');
    exitCode = 2;
    return;
  }

  const warriorSrcBase =
      'Frostpaw padded beside Alderheart through the bramble tunnel into the ThunderClan camp. '
      '<i>How did it come to this?</i> she wondered as Bramblestar beckoned from Highledge. '
      'Berrynose flicked his stumpy tail near the fresh-kill pile while Jayfeather emerged from the medicine den with marigold leaves.';

  const warriorSrcLong =
      '$warriorSrcBase '
      '“Wait,” Squirrelflight called out across the clearing, her amber eyes narrowing at the ShadowClan patrol near the Moonpool border. '
      '<i>We cannot afford another battle before leaf-bare,</i> Alderheart thought, glancing back at Twigbranch and Violetshine as the cold wind rattled the birch branches above the hollow.';

  final allFixedTerms = <GlossaryTerm>[
    _fixedTerm('1', 'Frostpaw', '霜爪', note: '年轻医徒', attrs: {'gender': '母猫'}),
    _fixedTerm('2', 'Alderheart', '赤杨心', note: '雷族巫医', attrs: {'gender': '公猫'}),
    _fixedTerm('3', 'ThunderClan', '雷族', note: '四大族群之一'),
    _fixedTerm('4', 'Bramblestar', '棘星', note: '雷族族长'),
    _fixedTerm('5', 'Highledge', '高岩', note: '族长宣告平台'),
    _fixedTerm('6', 'Berrynose', '浆果鼻'),
    _fixedTerm('7', 'fresh-kill pile', '新鲜猎物堆'),
    _fixedTerm('8', 'Jayfeather', '松鸦羽', note: '盲眼巫医'),
    _fixedTerm('9', 'medicine den', '巫医巢穴'),
    _fixedTerm('10', 'Squirrelflight', '松鼠飞', note: '副族长'),
    _fixedTerm('11', 'ShadowClan', '影族'),
    _fixedTerm('12', 'Moonpool', '月池'),
    _fixedTerm('13', 'leaf-bare', '秃叶季'),
    _fixedTerm('14', 'Twigbranch', '枝桠'),
    _fixedTerm('15', 'Violetshine', '紫罗兰光'),
  ];

  final allGuidance = <String>[
    'padded：多指猫悄悄或轻步走过，可按语境译作“轻步走过/踱步”',
    'bramble tunnel：荆棘通道，指营地入口的棘刺隧道',
    'beckoned：此处是猫用尾巴或点头示意，可译作“示意过去/招爪示意”',
    'stumpy tail：残尾或短短的尾巴，体现外貌特征',
    'marigold leaves：金盏草叶，巫医常用止血抗炎草药',
    'amber eyes：琥珀色眼眸，保留猫瞳质感',
    'cannot afford：可意译为“经不起/再也承受不起”',
    'hollow：山谷凹地，指雷族石头山谷营地',
  ];

  final allPrefs = <String>[
    '人物对话自然口语化，避免生硬书面腔',
    '英文习语和固定搭配尽量意译，不逐字硬译',
    '动作与神态描写简洁流畅，保留原文节奏感',
    '猫族称呼保持奇幻动物小说语感，不要译成人类职场用语',
    '景物描写注意营造寒冷萧瑟的氛围',
    '严格保持原文的人称视角与叙述口吻',
    '长定语适当拆分为符合中文语序的短句',
    '避免翻译腔的“的/了/着”堆砌',
  ];

  const worldbook250 =
      '《猫武士》世界观：森林湖畔生活着雷族、影族等猫族部落，每只猫有师徒制名（如-爪为学徒，-星为族长）。巫医在月池与星族沟通，常用金盏草等草药疗伤。';
  const worldbook600 =
      '$worldbook250 雷族营地坐落在四周被高耸岩壁环绕的石头山谷内，入口穿过厚密的荆棘通道，族长站在高岩上向全族宣布事务。'
      '严寒将至的秃叶季是猫咪们最艰难的时期，猎物稀少、边界摩擦频发。棘星是雷族现任族长，松鼠飞任副族长，赤杨心与松鸦羽共同担任巫医。'
      '影族长期觊觎湖畔领地，各方关系紧绷。注意体现猫科动物用尾巴、耳朵和胡须表达情绪的细腻动作，避免过度拟人化的手脚词汇。';
  final worldbook1000 =
      '$worldbook600 紫罗兰光原为天族猫，曾长期留在影族成长，与妹妹枝桠之间有着深厚的羁绊。'
      '近期风族与河族边境也不甚安宁，各族巡逻队频繁在沼泽与松林边界对峙。'
      '翻译时需确保族群制度名（族长、副族长、巫医、武士、学徒、长老、育儿室、新鲜猎物堆）前后完全一致，不可随意混用人类社会头衔。'
      '同时保留自然季节称谓：新叶季（春）、绿叶季（夏）、落叶季（秋）、秃叶季（冬）。'
      '营地内长满黑莓与蕨类植物，清晨常有薄雾与寒霜笼罩湖畔岩石。';

  const ctx200 = <ContextSentenceEntry>[
    ContextSentenceEntry(
      source: 'The dawn mist clung to the fern fronds.',
      target: '清晨的薄雾攀附在蕨类叶片上。',
    ),
    ContextSentenceEntry(
      source: 'No cat spoke until they reached the stone hollow.',
      target: '直到抵达石头山谷前，没有一只猫开口。',
    ),
  ];
  const ctx400 = <ContextSentenceEntry>[
    ContextSentenceEntry(
      source: 'The dawn mist clung tightly to the damp fern fronds along the ridge.',
      target: '清晨的薄雾紧紧攀附在山脊旁湿润的蕨类叶片上，寒意透骨。',
    ),
    ContextSentenceEntry(
      source: 'Frostpaw shivered beneath her gray pelt, wondering why ThunderClan had summoned an emergency patrol.',
      target: '霜爪在灰色毛皮下微微发抖，不明白雷族为何会紧急召集巡逻队。',
    ),
    ContextSentenceEntry(
      source: 'No cat dared speak aloud until they slipped through the thorn barrier into the clearing.',
      target: '直到穿过荆棘屏障进入空地前，没有一只猫敢大声说话。',
    ),
  ];

  final scenarios = <_StressScenario>[
    const _StressScenario(
      name: 'T1_minimal_ctx2048',
      contextSize: 2048,
      sourceText: warriorSrcBase,
      terms: <GlossaryTerm>[],
      guidanceLines: <String>[],
      preferences: <String>[],
      worldbookText: '',
      contextEntries: <ContextSentenceEntry>[],
    ),
    _StressScenario(
      name: 'T2_normal_ctx2048',
      contextSize: 2048,
      sourceText: warriorSrcBase,
      terms: allFixedTerms.take(5).toList(),
      guidanceLines: allGuidance.take(2).toList(),
      preferences: allPrefs.take(2).toList(),
      worldbookText: worldbook250,
      contextEntries: ctx200,
    ),
    _StressScenario(
      name: 'T3_heavy_ctx2048',
      contextSize: 2048,
      sourceText: warriorSrcBase,
      terms: allFixedTerms.take(12).toList(),
      guidanceLines: allGuidance.take(6).toList(),
      preferences: allPrefs.take(6).toList(),
      worldbookText: worldbook600,
      contextEntries: ctx400,
    ),
    _StressScenario(
      name: 'T4_extreme_ctx2048',
      contextSize: 2048,
      sourceText: warriorSrcLong,
      terms: allFixedTerms.take(15).toList(),
      guidanceLines: allGuidance.take(8).toList(),
      preferences: allPrefs.take(8).toList(),
      worldbookText: worldbook1000,
      contextEntries: ctx400,
    ),
    _StressScenario(
      name: 'T5_overflow_ctx2048',
      contextSize: 2048,
      sourceText: warriorSrcLong,
      terms: allFixedTerms.take(15).toList(),
      guidanceLines: allGuidance.take(8).toList(),
      preferences: allPrefs.take(8).toList(),
      worldbookText: worldbook1000,
      contextEntries: ctx400,
      extraPaddingText: List.filled(
        18,
        '补充背景段落：各族在湖畔边界维持脆弱和平，星族预兆隐约指向即将到来的风暴与信任危机，年轻学徒必须学会分辨虚实与忠诚。',
      ).join('\n'),
    ),
    _StressScenario(
      name: 'T3_heavy_ctx4096',
      contextSize: 4096,
      sourceText: warriorSrcBase,
      terms: allFixedTerms.take(12).toList(),
      guidanceLines: allGuidance.take(6).toList(),
      preferences: allPrefs.take(6).toList(),
      worldbookText: worldbook600,
      contextEntries: ctx400,
    ),
    _StressScenario(
      name: 'T4_extreme_ctx4096',
      contextSize: 4096,
      sourceText: warriorSrcLong,
      terms: allFixedTerms.take(15).toList(),
      guidanceLines: allGuidance.take(8).toList(),
      preferences: allPrefs.take(8).toList(),
      worldbookText: worldbook1000,
      contextEntries: ctx400,
    ),
  ];

  final builder = PromptBuilder();
  final matcher = TermMatcher();
  final byCtx = <int, List<_StressScenario>>{};
  for (final s in scenarios) {
    byCtx.putIfAbsent(s.contextSize, () => <_StressScenario>[]).add(s);
  }

  for (final entry in byCtx.entries) {
    final ctx = entry.key;
    stdout.writeln('=== Loading model with ctx=$ctx ===');
    LlamaEngine? engine;
    try {
      engine = await LlamaEngine.load(
        LlamaModel(ModelSource.path(file.absolute.path)),
        params: ModelParams(
          contextSize: ctx,
          device: ComputeDevice.cpu,
          numberOfThreads: 6,
          batchSize: 256,
          microBatchSize: 128,
          useMmap: true,
          flashAttention: FlashAttention.enabled,
          cacheTypeK: KvCacheType.q8_0,
          cacheTypeV: KvCacheType.q8_0,
        ),
      );

      for (final s in entry.value) {
        final matched = matcher.match(s.sourceText, s.terms);
        final wb = s.extraPaddingText.isEmpty
            ? s.worldbookText
            : '${s.worldbookText}\n${s.extraPaddingText}';
        final result = builder.build(
          sourceText: s.sourceText,
          matches: matched,
          style: TranslationStyle.literary,
          maxTerms: 20,
          injectTermAttributes: true,
          injectTermNotes: true,
          hasItalicTags: true,
          worldbookText: wb,
          worldbookMaxChars: 4000,
          contextEntries: s.contextEntries,
          contextMaxChars: 800,
          preferences: s.preferences,
        );
        var promptUser = result.user;
        if (s.guidanceLines.isNotEmpty) {
          final guidanceText =
              '译法建议（仅供参考，请结合语境灵活判断，不必生硬套用）：\n${s.guidanceLines.join('\n')}';
          promptUser = promptUser.replaceFirst(
            '【翻译任务】',
            '$guidanceText\n\n【翻译任务】',
          );
        }

        stdout.writeln('\n--- ${s.name} ---');
        stdout.writeln(
          'promptChars=${promptUser.length} matchedFixed=${result.matches.length} '
          'guidance=${s.guidanceLines.length} prefs=${s.preferences.length}',
        );
        final sw = Stopwatch()..start();
        try {
          final completion = await engine
              .create(
                <LlamaChatMessage>[
                  LlamaChatMessage.fromText(
                    role: LlamaChatRole.user,
                    text: promptUser,
                  ),
                ],
                params: const GenerationParams(
                  temp: 0.7,
                  topP: 0.6,
                  topK: 20,
                  penalty: 1.05,
                  maxTokens: 1024,
                  stopSequences: <String>['<｜hy_place▁holder▁no▁2｜>'],
                ),
              )
              .collect();
          sw.stop();
          final out = completion.text.trim();
          final openI = '<i>'.allMatches(out).length;
          final closeI = '</i>'.allMatches(out).length;
          final missingTerms = <String>[
            for (final m in result.matches)
              if (!out.contains(m.term.target)) '${m.term.source}->${m.term.target}',
          ];
          final foreignCount = countUnexpectedForeignChars(s.sourceText, out);
          final usage = completion.usage;
          stdout.writeln(
            'status=OK finish=${completion.finishReason} ms=${sw.elapsedMilliseconds} '
            'promptTokens=${usage?.promptTokens} outputTokens=${usage?.completionTokens} '
            'ratioCharsPerToken=${usage != null && usage.promptTokens > 0 ? (promptUser.length / usage.promptTokens).toStringAsFixed(2) : "n/a"}',
          );
          stdout.writeln(
            'checks: <i>=$openI/$closeI missingTerms=$missingTerms foreignChars=$foreignCount',
          );
          stdout.writeln('output: $out');
        } catch (err) {
          sw.stop();
          stdout.writeln('status=ERROR ms=${sw.elapsedMilliseconds} err=$err');
        }
      }
    } finally {
      await engine?.dispose();
    }
  }
}
