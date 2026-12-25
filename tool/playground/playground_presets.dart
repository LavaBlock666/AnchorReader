import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';

import 'playground_core.dart';

const List<String> availablePresetIds = <String>[
  'p36c_pronouns',
  'p36c_polysemy',
  'p36c_context',
  'p36c_all',
];

String presetLabel(String id) => switch (id) {
  'p36c_pronouns' => 'P3.6-C #3/#11/#13 代词与非人属性矩阵',
  'p36c_polysemy' => 'P3.6-C #20/#26 多义词（moon / Clan）',
  'p36c_context' => 'P3.6-C #17 长距离上下文窗口（2/3/6 句）',
  'p36c_all' => 'P3.6-C 全部合成实验',
  _ => id,
};

PlaygroundSessionConfig buildPreset(String id) => switch (id) {
  'p36c_pronouns' => _buildPronounsPreset(),
  'p36c_polysemy' => _buildPolysemyPreset(),
  'p36c_context' => _buildContextPreset(),
  'p36c_all' => _buildAllPreset(),
  _ => throw ArgumentError('未知预设: $id'),
};

PlaygroundSessionConfig _buildPronounsPreset() {
  const srcSingle =
      'Linden glanced at the two rivals and wondered whether each would trust the other. '
      'She warned them that if they broke the oath, no one would shelter them.';
  const srcTwo =
      'Birch crouched behind the bramble while Willow watched the hollow log. '
      'He signaled her to wait, knowing the other patrol would hear them if they moved too soon.';

  const pref1 = '故事角色为动物，复数第三人称代词优先用“它们”，避免使用“人们/别人/众人”等人类称呼';
  const pref2 = '角色均为猫，第三人称复数用“它们”，单个角色按性别用“他/她”，避免出现“人”字称呼';

  List<PlaygroundGlossaryEntry> makeGlossary({
    Map<String, String> lindenAttrs = const <String, String>{},
    Map<String, String> birchAttrs = const <String, String>{},
    Map<String, String> willowAttrs = const <String, String>{},
  }) => [
    PlaygroundGlossaryEntry(
      id: 'g_linden',
      source: 'Linden',
      target: '林登',
      attributes: lindenAttrs,
    ),
    PlaygroundGlossaryEntry(
      id: 'g_birch',
      source: 'Birch',
      target: '白桦',
      attributes: birchAttrs,
    ),
    PlaygroundGlossaryEntry(
      id: 'g_willow',
      source: 'Willow',
      target: '柳叶',
      attributes: willowAttrs,
    ),
  ];

  final matrix = <({
    String key,
    String label,
    Map<String, String> linden,
    Map<String, String> birch,
    Map<String, String> willow,
    List<String> prefs,
  })>[
    (
      key: 'baseline',
      label: '基线（无属性/无偏好）',
      linden: const {},
      birch: const {},
      willow: const {},
      prefs: const [],
    ),
    (
      key: 'attr_cat_gender',
      label: 'Attr A：性别：母猫/公猫',
      linden: const {'gender': '母猫'},
      birch: const {'gender': '公猫'},
      willow: const {'gender': '母猫'},
      prefs: const [],
    ),
    (
      key: 'attr_human_gender',
      label: 'Attr B：性别：女/男（对照）',
      linden: const {'gender': '女'},
      birch: const {'gender': '男'},
      willow: const {'gender': '女'},
      prefs: const [],
    ),
    (
      key: 'attr_pronoun',
      label: 'Attr C：代词：她/他',
      linden: const {'代词': '她'},
      birch: const {'代词': '他'},
      willow: const {'代词': '她'},
      prefs: const [],
    ),
    (
      key: 'attr_species_gender',
      label: 'Attr D：物种：猫；性别：母猫/公猫',
      linden: const {'species': '猫', 'gender': '母猫'},
      birch: const {'species': '猫', 'gender': '公猫'},
      willow: const {'species': '猫', 'gender': '母猫'},
      prefs: const [],
    ),
    (
      key: 'pref1_only',
      label: 'Pref 1（动物视角通用）',
      linden: const {},
      birch: const {},
      willow: const {},
      prefs: const [pref1],
    ),
    (
      key: 'pref2_only',
      label: 'Pref 2（猫视角明确“它们/他她”）',
      linden: const {},
      birch: const {},
      willow: const {},
      prefs: const [pref2],
    ),
    (
      key: 'attrA_pref1',
      label: 'Attr A + Pref 1',
      linden: const {'gender': '母猫'},
      birch: const {'gender': '公猫'},
      willow: const {'gender': '母猫'},
      prefs: const [pref1],
    ),
    (
      key: 'attrA_pref2',
      label: 'Attr A + Pref 2',
      linden: const {'gender': '母猫'},
      birch: const {'gender': '公猫'},
      willow: const {'gender': '母猫'},
      prefs: const [pref2],
    ),
    (
      key: 'attrC_pref2',
      label: 'Attr C + Pref 2',
      linden: const {'代词': '她'},
      birch: const {'代词': '他'},
      willow: const {'代词': '她'},
      prefs: const [pref2],
    ),
  ];

  final cases = <PlaygroundCase>[];
  for (final m in matrix) {
    final gloss = makeGlossary(
      lindenAttrs: m.linden,
      birchAttrs: m.birch,
      willowAttrs: m.willow,
    );
    cases.add(
      PlaygroundCase(
        id: 'pron_single_${m.key}',
        group: 'p36c_pronouns',
        label: '单角·${m.label}',
        source: srcSingle,
        glossaryOverride: gloss,
        preferencesOverride: m.prefs,
        injectTermAttributesOverride: true,
        meta: {'suite': 'pronouns', 'variant': m.key, 'sentence': 'single'},
      ),
    );
    cases.add(
      PlaygroundCase(
        id: 'pron_two_${m.key}',
        group: 'p36c_pronouns',
        label: '双角·${m.label}',
        source: srcTwo,
        glossaryOverride: gloss,
        preferencesOverride: m.prefs,
        injectTermAttributesOverride: true,
        meta: {'suite': 'pronouns', 'variant': m.key, 'sentence': 'two'},
      ),
    );
  }

  return PlaygroundSessionConfig(
    runtimeConfig: ModelRuntimeConfig.defaults.copyWith(
      threads: 4,
      contextSize: 2048,
      batchSize: 256,
    ),
    translationOptions: TranslationOptionsConfig.defaults.copyWith(
      injectTermAttributes: true,
      slidingContextMode: SlidingContextMode.off,
      translationStyleId: 'literary',
    ),
    glossary: makeGlossary(
      lindenAttrs: const {'gender': '母猫'},
      birchAttrs: const {'gender': '公猫'},
      willowAttrs: const {'gender': '母猫'},
    ),
    cases: cases,
  );
}

PlaygroundSessionConfig _buildPolysemyPreset() {
  const moonTimeSrc =
      'Three moons had passed since the winter frost first settled on the hills.';
  const moonSkySrc =
      'The bright silver moon hung peacefully above the silent pine forest.';
  const clanGroup1 =
      'Every cat in the Clan gathered nervously near the center rock.';
  const clanGroup2 =
      'The whole Clan cheered as the young apprentice returned safely.';
  const clanOrg1 =
      'The rival Clan crossed the border without permission before sunrise.';
  const clanOrg2 =
      'She swore loyalty to her Clan and promised to defend its territory.';

  const moonFixed = PlaygroundGlossaryEntry(
    id: 'm_fixed',
    source: 'moon',
    target: '个月',
    mode: GlossaryTermMode.fixed,
    typeKey: 'term',
    typeLabel: '专名',
  );
  const moonGuideVerbose = PlaygroundGlossaryEntry(
    id: 'm_guide_v',
    source: 'moon',
    target: '表示时间周期时译作“个月/月”，指天上月体时译作“月亮”',
    mode: GlossaryTermMode.guidance,
    typeKey: 'term',
    typeLabel: '专名',
  );
  const moonGuideShort = PlaygroundGlossaryEntry(
    id: 'm_guide_s',
    source: 'moon',
    target: '作时间译“个月/月”，作天体译“月亮”',
    mode: GlossaryTermMode.guidance,
    typeKey: 'term',
    typeLabel: '专名',
  );

  const clanFixed = PlaygroundGlossaryEntry(
    id: 'c_fixed',
    source: 'Clan',
    target: '部族',
    mode: GlossaryTermMode.fixed,
    typeKey: 'organization',
    typeLabel: '组织',
  );
  const clanGuideVerbose = PlaygroundGlossaryEntry(
    id: 'c_guide_v',
    source: 'Clan',
    target: '指全体成员群体时可译“全族/族猫”，指政体组织时译“族群/部族”',
    mode: GlossaryTermMode.guidance,
    typeKey: 'organization',
    typeLabel: '组织',
  );
  const clanGuideShort = PlaygroundGlossaryEntry(
    id: 'c_guide_s',
    source: 'Clan',
    target: '按语境：作群体译“全族”，作组织译“部族”，不要译“氏族”',
    mode: GlossaryTermMode.guidance,
    typeKey: 'organization',
    typeLabel: '组织',
  );
  const clanGuideUltra = PlaygroundGlossaryEntry(
    id: 'c_guide_u',
    source: 'Clan',
    target: '作群体译“全族”，作组织译“部族”，勿译“氏族”',
    mode: GlossaryTermMode.guidance,
    typeKey: 'organization',
    typeLabel: '组织',
  );

  const conciseHeaderA = '参考译法（按语境灵活选择）：';
  const conciseHeaderB = '译法参考：';

  final cases = <PlaygroundCase>[
    // moon matrix
    for (final s in [
      (id: 'moon_time', label: 'moon时间', text: moonTimeSrc),
      (id: 'moon_sky', label: 'moon天体', text: moonSkySrc),
    ]) ...[
      PlaygroundCase(
        id: '${s.id}_none',
        group: 'p36c_polysemy',
        label: '${s.label}·无术语',
        source: s.text,
        glossaryOverride: const [],
        meta: {'suite': 'polysemy', 'word': 'moon', 'variant': 'none'},
      ),
      PlaygroundCase(
        id: '${s.id}_fixed',
        group: 'p36c_polysemy',
        label: '${s.label}·固定(个月)',
        source: s.text,
        glossaryOverride: const [moonFixed],
        meta: {'suite': 'polysemy', 'word': 'moon', 'variant': 'fixed'},
      ),
      PlaygroundCase(
        id: '${s.id}_guide_verbose',
        group: 'p36c_polysemy',
        label: '${s.label}·现头+长建议',
        source: s.text,
        glossaryOverride: const [moonGuideVerbose],
        meta: {'suite': 'polysemy', 'word': 'moon', 'variant': 'app_verbose'},
      ),
      PlaygroundCase(
        id: '${s.id}_guide_short_concise',
        group: 'p36c_polysemy',
        label: '${s.label}·短头+短建议',
        source: s.text,
        glossaryOverride: const [moonGuideShort],
        guidanceHeaderOverride: conciseHeaderB,
        meta: {'suite': 'polysemy', 'word': 'moon', 'variant': 'short_headerB'},
      ),
    ],
    // Clan matrix
    for (final s in [
      (id: 'clan_g1', label: 'Clan群体1', text: clanGroup1),
      (id: 'clan_g2', label: 'Clan群体2', text: clanGroup2),
      (id: 'clan_o1', label: 'Clan组织1', text: clanOrg1),
      (id: 'clan_o2', label: 'Clan组织2', text: clanOrg2),
    ]) ...[
      PlaygroundCase(
        id: '${s.id}_none',
        group: 'p36c_polysemy',
        label: '${s.label}·无术语',
        source: s.text,
        glossaryOverride: const [],
        meta: {'suite': 'polysemy', 'word': 'Clan', 'variant': 'none'},
      ),
      PlaygroundCase(
        id: '${s.id}_fixed',
        group: 'p36c_polysemy',
        label: '${s.label}·固定(部族)',
        source: s.text,
        glossaryOverride: const [clanFixed],
        meta: {'suite': 'polysemy', 'word': 'Clan', 'variant': 'fixed'},
      ),
      PlaygroundCase(
        id: '${s.id}_app_verbose',
        group: 'p36c_polysemy',
        label: '${s.label}·现头+长建议',
        source: s.text,
        glossaryOverride: const [clanGuideVerbose],
        meta: {'suite': 'polysemy', 'word': 'Clan', 'variant': 'app_verbose'},
      ),
      PlaygroundCase(
        id: '${s.id}_app_short',
        group: 'p36c_polysemy',
        label: '${s.label}·现头+短建议(禁氏族)',
        source: s.text,
        glossaryOverride: const [clanGuideShort],
        meta: {'suite': 'polysemy', 'word': 'Clan', 'variant': 'app_short'},
      ),
      PlaygroundCase(
        id: '${s.id}_hdrA_ultra',
        group: 'p36c_polysemy',
        label: '${s.label}·精简头A+超短建议',
        source: s.text,
        glossaryOverride: const [clanGuideUltra],
        guidanceHeaderOverride: conciseHeaderA,
        meta: {'suite': 'polysemy', 'word': 'Clan', 'variant': 'hdrA_ultra'},
      ),
      PlaygroundCase(
        id: '${s.id}_hdrB_ultra',
        group: 'p36c_polysemy',
        label: '${s.label}·精简头B+超短建议',
        source: s.text,
        glossaryOverride: const [clanGuideUltra],
        guidanceHeaderOverride: conciseHeaderB,
        meta: {'suite': 'polysemy', 'word': 'Clan', 'variant': 'hdrB_ultra'},
      ),
    ],
  ];

  return PlaygroundSessionConfig(
    runtimeConfig: ModelRuntimeConfig.defaults.copyWith(
      threads: 4,
      contextSize: 2048,
      batchSize: 256,
    ),
    translationOptions: TranslationOptionsConfig.defaults.copyWith(
      slidingContextMode: SlidingContextMode.off,
      translationStyleId: 'literary',
    ),
    glossary: const [moonGuideShort, clanGuideUltra],
    cases: cases,
  );
}

PlaygroundSessionConfig _buildContextPreset() {
  const preceding = <String>[
    'Rowan, a young tortoiseshell she-cat, hid the silver herb beneath the mossy root before the rain began.',
    'Thunder rolled slowly across the northern ridge, shaking pine needles onto the narrow trail.',
    'Cold mist curled between the boulders until the distant creek vanished from sight.',
    'Branches rattled sharply overhead as sudden gusts swept through the empty clearing.',
    'By dusk the hollow smelled strongly of wet bark, bruised ferns, and iron-cold stone.',
    'A pair of crows circled once above the canopy, then dropped noiselessly into the gloom.',
  ];
  const targetSrc =
      'Still trembling, she crept back to check whether it had survived the storm, hoping they would not notice.';

  final glossary = const [
    PlaygroundGlossaryEntry(
      id: 'g_rowan',
      source: 'Rowan',
      target: '花楸',
      attributes: {'gender': '母猫'},
    ),
  ];

  final cases = <PlaygroundCase>[];
  for (final ctxSize in [2048, 4096]) {
    for (final win in [0, 2, 3, 6]) {
      final entries = win == 0
          ? const <ContextSentenceEntry>[]
          : [
              for (final s in preceding.skip(preceding.length - win))
                ContextSentenceEntry(source: s),
            ];
      cases.add(
        PlaygroundCase(
          id: 'ctx${ctxSize}_win$win',
          group: 'p36c_context',
          label: 'ctx=$ctxSize · 前文 $win 句',
          source: targetSrc,
          contextEntries: entries,
          slidingContextModeOverride: win == 0
              ? SlidingContextMode.off
              : SlidingContextMode.sourceOnly,
          contextMaxCharsOverride: win >= 6 ? 800 : 400,
          contextSizeOverride: ctxSize,
          glossaryOverride: glossary,
          meta: {'suite': 'context', 'ctx': ctxSize, 'window': win},
        ),
      );
    }
  }

  return PlaygroundSessionConfig(
    runtimeConfig: ModelRuntimeConfig.defaults.copyWith(
      threads: 4,
      contextSize: 2048,
      batchSize: 256,
    ),
    translationOptions: TranslationOptionsConfig.defaults.copyWith(
      slidingContextMode: SlidingContextMode.sourceOnly,
      translationStyleId: 'literary',
      injectTermAttributes: true,
    ),
    contextMaxChars: 800,
    contextEntries: [for (final s in preceding) ContextSentenceEntry(source: s)],
    glossary: glossary,
    cases: cases,
  );
}

PlaygroundSessionConfig _buildAllPreset() {
  final pronouns = _buildPronounsPreset();
  final polysemy = _buildPolysemyPreset();
  final context = _buildContextPreset();
  return PlaygroundSessionConfig(
    runtimeConfig: pronouns.runtimeConfig,
    translationOptions: pronouns.translationOptions,
    contextMaxChars: 800,
    cases: [
      ...pronouns.cases,
      ...polysemy.cases,
      ...context.cases,
    ],
  );
}
